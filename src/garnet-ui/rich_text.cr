module Garnet::UI
  # Attributed multi-span label with caching, measurement, and link hit-testing.
  class RichLabel
    getter spans : Array(Text::RichSpan)
    getter fonts : Text::RichFontSet
    getter size : Float32
    getter color : Garnet::Color
    getter align : Text::TextAlign
    property msdf_atlas : MsdfAtlasSource?
    @cache = {} of Float32 => Text::RichParagraph
    @drawings = {} of Tuple(Float32, Garnet::Color, UInt64) => Graphics::Drawing
    @min_word_width : Float32? = nil

    def initialize(spans : Indexable(Text::RichSpan), fonts : Text::RichFontSet | Text::FontFamily,
                   size : Number = 18, @color : Garnet::Color = Garnet::Color::WHITE,
                   align : Text::TextAlign = Text::TextAlign::Start,
                   @msdf_atlas : MsdfAtlasSource? = nil, *, @wrap_long_words = false,
                   @typography = Typography.new(align))
      @align = @typography.align
      @spans = spans.to_a
      @fonts = fonts.is_a?(Text::RichFontSet) ? fonts : Text::RichFontSet.new(fonts)
      @size = size.to_f32
      raise ArgumentError.new("Invalid font size") unless @size.finite? && @size > 0 && @size <= 4096
    end

    def self.markup(text : String, fonts : Text::RichFontSet | Text::FontFamily,
                    size : Number = 18, color : Garnet::Color = Garnet::Color::WHITE,
                    align : Text::TextAlign = Text::TextAlign::Start,
                    msdf_atlas : MsdfAtlasSource? = nil, *, typography = Typography.new(align)) : self
      font_set = fonts.is_a?(Text::RichFontSet) ? fonts : Text::RichFontSet.new(fonts)
      new(Text::RichText.parse_markup(text, font_set.icons), font_set, size, color, align, msdf_atlas, typography: typography)
    end

    def plain_text : String
      @spans.map(&.text).join
    end

    # Keep the original label's layout policy and caches untouched.
    def with_word_breaks : self
      return self if @wrap_long_words
      self.class.new(@spans, @fonts, @size, @color, @align, @msdf_atlas, wrap_long_words: true, typography: @typography)
    end

    def paragraph(width : Float32) : Text::RichParagraph
      width = {width, 0.001_f32}.max
      if @cache.size >= 8 && !@cache.has_key?(width)
        @cache.clear
        @drawings.clear
      end
      @cache[width] ||= begin
        full = shape(@spans, width)
        if @typography.limited?(full)
          source = @spans.join { |span| span.icon? ? "\uFFFC" : span.text }
          @typography.fit(source) { |bytes, marker| shape(prefix(bytes, marker), width) }
        else
          full
        end
      end
    end

    def truncated?(width : Float32) : Bool
      !!@typography.max_lines && paragraph(width).spans != @spans
    end

    private def shape(spans, width)
      words = Text::RichParagraph.layout(spans, @fonts, @typography.style(@size, width))
      if (@typography.break_words? || (@wrap_long_words && width >= @size)) && words.width > width
        Text::RichParagraph.layout(spans, @fonts, @typography.style(@size, width, Text::WrapMode::Grapheme))
      else
        words
      end
    end

    private def prefix(bytes, marker)
      result = [] of Text::RichSpan
      @spans.each do |span|
        break if bytes <= 0
        size = span.icon? ? 3 : span.text.bytesize
        if bytes < size
          result << Text::RichSpan.new(span.text.byte_slice(0, bytes), span.style)
          break
        end
        result << span
        bytes -= size
      end
      result << Text::RichSpan.new("…") if marker
      result
    end

    def drawing(width : Float32, paint : Garnet::Color = @color,
                link_color : Garnet::Color = Garnet::Color.new(0.25_f32, 0.55_f32, 0.95_f32, 1_f32),
                *, msdf_atlas : MsdfAtlasSource? = nil) : Graphics::Drawing
      width = {width, 0.001_f32}.max
      source = msdf_atlas || @msdf_atlas
      atlas_id = source ? source.object_id : 0_u64
      key = {width, paint, atlas_id}
      @drawings.clear if @drawings.size >= 8 && !@drawings.has_key?(key)
      @drawings[key] ||= if source
                           msdf_rich_drawing(paragraph(width), paint, link_color, source)
                         else
                           paragraph(width).drawing(paint, link_color)
                         end
    end

    private def msdf_rich_drawing(para : Text::RichParagraph, default_color : Garnet::Color,
                                  link_color : Garnet::Color,
                                  source : Text::MsdfAtlas | MsdfAtlasCache) : Graphics::Drawing
      Graphics::Drawing.record do |canvas|
        lines = para.lines
        lines.each do |line|
          line.runs.each do |positioned|
            draw_msdf_run(canvas, positioned, default_color, link_color, source)
          end
        end
      end
    end

    private def draw_msdf_run(canvas : Graphics::Recorder, positioned : Text::RichPositionedRun,
                              default_color : Garnet::Color, link_color : Garnet::Color,
                              source : Text::MsdfAtlas | MsdfAtlasCache) : Nil
      span = positioned.span
      color = span.style.color || (span.style.link ? link_color : default_color)
      if icon = span.icon
        draw_rich_icon(canvas, positioned, icon, span.icon_color || color)
      elsif run = positioned.run
        draw_msdf_glyphs(canvas, positioned, run, color, source)
      end
      draw_rich_decorations(canvas, positioned, color)
    end

    private def draw_rich_icon(canvas : Graphics::Recorder, positioned : Text::RichPositionedRun,
                               path : Vector::Path, color : Garnet::Color) : Nil
      bounds = path.bounds || return
      bx, by, br, bb = bounds.map(&.to_f32)
      bw, bh = br - bx, bb - by
      return unless bw > 0 && bh > 0
      target = positioned.width
      scale = {target / bw, target / bh}.min
      icon_y = positioned.baseline - target * 0.85_f32
      canvas.save do
        canvas.translate(positioned.x + (target - bw * scale) * 0.5_f32, icon_y + (target - bh * scale) * 0.5_f32)
        canvas.scale(scale, scale)
        canvas.translate(-bx, -by)
        canvas.fill(path, color)
      end
    end

    private def draw_msdf_glyphs(canvas : Graphics::Recorder, positioned : Text::RichPositionedRun,
                                 run : Text::GlyphRun, color : Garnet::Color,
                                 source : Text::MsdfAtlas | MsdfAtlasCache) : Nil
      atlas = case source
              when MsdfAtlasCache  then source[run.font]
              when Text::MsdfAtlas then source.font.same?(run.font) ? source : nil
              end
      canvas.save do
        canvas.translate(positioned.x, positioned.baseline)
        if positioned.synthetic_italic?
          canvas.transform(Garnet::Math::Mat4.new(StaticArray[
            1_f32, 0_f32, 0_f32, 0_f32,
            -0.22_f32, 1_f32, 0_f32, 0_f32,
            0_f32, 0_f32, 1_f32, 0_f32,
            0_f32, 0_f32, 0_f32, 1_f32,
          ]))
        end
        if atlas
          msdf = run.msdf_drawing(atlas, color)
          canvas.draw(msdf)
          if positioned.synthetic_bold?
            canvas.translate(positioned.size * 0.045_f32, 0_f32)
            canvas.draw(msdf)
          end
        else
          prim = run.primitive(color)
          canvas.draw(prim)
          if positioned.synthetic_bold?
            canvas.translate(positioned.size * 0.045_f32, 0_f32)
            canvas.draw(prim)
          end
        end
      end
    end

    private def draw_rich_decorations(canvas : Graphics::Recorder, positioned : Text::RichPositionedRun,
                                      color : Garnet::Color) : Nil
      return if positioned.width <= 0
      thickness = {positioned.size * 0.07_f32, 1_f32}.max
      if positioned.span.style.underline?
        y = positioned.baseline + thickness * 1.3_f32
        canvas.fill(Vector::Path.build { |pen| pen.rect(positioned.x, y, positioned.width, thickness) }, color)
      end
      if positioned.span.style.strikethrough?
        y = positioned.baseline - positioned.ascent * 0.35_f32
        canvas.fill(Vector::Path.build { |pen| pen.rect(positioned.x, y, positioned.width, thickness) }, color)
      end
    end

    def link_at(local_x : Float32, local_y : Float32, width : Float32) : String?
      paragraph(width).link_at(local_x, local_y)
    end

    def measure(constraints : Layout::Constraints) : Layout::Size
      para = paragraph(constraints.width || 1_000_000_f32)
      w = constraints.width_exact ? (constraints.width || para.width) : {para.width, constraints.width || Float32::MAX}.min
      h = constraints.height_exact ? (constraints.height || para.height) : {para.height, constraints.height || Float32::MAX}.min
      Layout::Size.new(w, h)
    end

    # Minimum horizontal width needed without breaking inside any word. Cached per label.
    def min_word_width : Float32
      return 0_f32 if @typography.max_lines
      @min_word_width ||= paragraph(1_f32).width
    end
  end

  # Attributed rich-text caption component on a UI node.
  struct RichCaption < Garnet::Component
    getter label : RichLabel
    getter on_link : Proc(String, Nil)?

    def initialize(@label : RichLabel, @on_link : Proc(String, Nil)? = nil)
    end

    # Hit-test the caption currently displayed, including after rebinding
    # a sorted or virtual row. Router coordinates already account for scroll.
    def follow_link(event : Event) : Bool
      action = @on_link || return false
      position = event.local_position || return false
      insets = event.target[Box]?.try(&.insets) || return false
      width = {event.target_width - insets.horizontal, 1_f32}.max
      return false if position[0] < insets.left || position[0] >= insets.left + width || position[1] < insets.top
      target = @label.link_at(position[0] - insets.left, position[1] - insets.top, width) || return false
      event.defer { action.call(target) }
      true
    end
  end

  class Frame
    # Resolve a semantic link against the shaped, possibly ellipsized caption.
    # The same target can span several lines, faces, directions or inline icons.
    def rich_link_point(entity : Entity, target : String) : Tuple(Float32, Float32)?
      region = region_for(entity) || return
      return unless valid?(region)
      caption = entity[RichCaption]? || return
      return unless caption.on_link
      insets = entity[Box].insets
      width = {region.width - insets.horizontal, 1_f32}.max
      paragraph = caption.label.paragraph(width)
      clip = local_link_clip(region) || return
      paragraph.link_regions.each do |key, x, y, run_width, line_height|
        next unless key == target
        left = {clip.x - insets.left, x, 0_f32}.max
        right = {clip.x + clip.width - insets.left, x + run_width, width}.min
        top = {clip.y - insets.top, y, 0_f32}.max
        bottom = {clip.y + clip.height - insets.top, y + line_height}.min
        next if left >= right || top >= bottom
        # Verify the hit against the actual clip shapes, overlays and modal.
        {0.5_f32, 0.1_f32, 0.9_f32}.each do |along|
          px = left + (right - left) * along
          py = (top + bottom) / 2
          next unless paragraph.link_at(px, py) == target
          point = region.matrix.transform(insets.left + px, insets.top + py)
          return point if pointer_target(*point).same?(entity)
        end
      end
      nil
    end

    private def local_link_clip(region)
      box = visible_bounds(region) || return
      points = { {box.x, box.y}, {box.x + box.width, box.y},
                {box.x, box.y + box.height}, {box.x + box.width, box.y + box.height} }
      local = points.map { |point| region.local(*point) || return }
      left, right = local.minmax_of(&.[0])
      top, bottom = local.minmax_of(&.[1])
      Layout::Rect.new(left, top, right - left, bottom - top)
    end
  end

  module Widgets
    def self.rich_text(label : RichLabel, style : Style = Style.new(clip: true)) : Entity
      entity = panel(style)
      entity << RichCaption.new(label)
      entity << Semantics.new(:text)
      entity
    end

    def self.rich_text(label : RichLabel, style : Style = Style.new(clip: true), &on_link : String -> Nil) : Entity
      entity = panel(style)
      entity << RichCaption.new(label, on_link)
      entity << Semantics.new(:text)
      enable_rich_links(entity, on_link)
      entity
    end

    private def self.enable_rich_links(entity : Entity, on_link : Proc(String, Nil)?) : Nil
      return unless on_link
      interactive = Interactive.new
      interactive.state.on(:click) { |event| entity[RichCaption].follow_link(event) }
      entity << interactive
    end
  end
end
