module Garnet::UI
  enum Role
    Button
    Text
    TextField
    ScrollView
    Checkbox
    Switch
    Slider
    Radio
    Tab
    Dialog
    AlertDialog
    Menu
    MenuItem
    Tooltip
    Status
    ProgressBar
    ComboBox
    SpinButton
    Tree
    TreeItem
    Table
    ColumnHeader
    Row
    Cell
    Toolbar
    Separator
    Navigation
    Image
  end

  # Sort this subtree relative to its siblings in the accessibility snapshot.
  # Never changes paint order, hit testing, layout or keyboard traversal.
  struct ReadingOrder < Garnet::Component
    getter value : Int32

    def initialize(@value)
    end
  end

  struct Semantics < Garnet::Component
    getter role : Role, label : String?
    getter test_id : String?

    def initialize(@role, @label = nil, *, @test_id = nil)
    end
  end

  struct Style < Garnet::Component
    getter layout : Layout::Style
    getter background : Garnet::Color?
    getter? clip : Bool, visible : Bool, enabled : Bool
    getter? rounded_clip : Bool

    # Set *rounded_clip* to false to clip content to the rectangular bounds
    # while retaining the decoration's corner radii.
    def initialize(@layout = Layout::Style.new, @background = nil, @clip = false, @visible = true, @enabled = true,
                   *, @rounded_clip = true)
    end

    def with_display(enabled : Bool) : self
      with_layout(layout.with_display(enabled))
    end

    def with_enabled(enabled : Bool) : self
      self.class.new(layout, background, clip?, visible?, enabled, rounded_clip: rounded_clip?)
    end

    def with_layout(layout : Layout::Style) : self
      self.class.new(layout, background, clip?, visible?, enabled?, rounded_clip: rounded_clip?)
    end
  end

  # Content origin and available space for painting and pointer geometry.
  record ContentInsets, left : Float32, top : Float32, right : Float32, bottom : Float32 do
    ZERO = new(0_f32, 0_f32, 0_f32, 0_f32)

    def self.resolve(layout : Layout::Style, direction : Layout::WritingDirection) : self
      left, right = direction.rtl? ? {layout.padding_end, layout.padding_start} : {layout.padding_start, layout.padding_end}
      new((left || layout.padding_left || layout.padding) + layout.border,
        (layout.padding_top || layout.padding) + layout.border,
        (right || layout.padding_right || layout.padding) + layout.border,
        (layout.padding_bottom || layout.padding) + layout.border)
    end

    def horizontal : Float32
      left + right
    end

    def vertical : Float32
      top + bottom
    end
  end

  struct Box < Garnet::Component
    getter rect : Layout::Rect
    getter insets : ContentInsets
    getter writing_direction : Layout::WritingDirection

    def initialize(@rect, @insets = ContentInsets::ZERO, @writing_direction = Layout::WritingDirection::LTR)
    end
  end

  class ScrollPosition
    getter offset = 0_f32

    def offset=(value : Float32)
      raise ArgumentError.new("Scroll offset must be finite") unless value.finite?
      @offset = {value, 0_f32}.max
    end
  end

  struct Scroll < Garnet::Component
    getter position : ScrollPosition

    def initialize(@position = ScrollPosition.new)
    end
  end

  # Custom 2D wheel-scroll receiver (e.g. virtualized code editors and canvases).
  # Receives `(x, y, delta_x, delta_y)` in layout units and returns `{consumed_x, consumed_y}`.
  # `WheelHandler.event` receives a `Wheel` instead, which also carries the
  # held modifiers.
  struct WheelHandler < Garnet::Component
    getter receiver : Proc(Wheel, Tuple(Float32, Float32))

    def initialize(&handler : Float32, Float32, Float32, Float32 -> Tuple(Float32, Float32))
      @receiver = ->(wheel : Wheel) { handler.call(wheel.x, wheel.y, wheel.delta_x, wheel.delta_y) }
    end

    protected def initialize(@receiver : Proc(Wheel, Tuple(Float32, Float32)))
    end

    # A handler that receives each `Wheel`, modifiers included:
    #
    # ```
    # canvas << UI::WheelHandler.event { |wheel| wheel.primary? ? zoom(wheel) : pan(wheel) }
    # ```
    def self.event(&receiver : Wheel -> Tuple(Float32, Float32)) : WheelHandler
      new(receiver)
    end

    # Calls the handler with *wheel* and returns `{consumed_x, consumed_y}`.
    def call(wheel : Wheel) : Tuple(Float32, Float32)
      @receiver.call(wheel)
    end
  end

  # Lazily creates and shares one `Text::MsdfAtlas` per `Text::Font` across UI
  # labels and rich-text spans so multi-font / fallback families render via GPU
  # MSDF quads without manual per-font atlas wiring.
  class MsdfAtlasCache
    getter atlases = {} of Text::Font => Text::MsdfAtlas

    def initialize(@glyph_size : Int32 = 32, @px_range : Float32 = 4_f32,
                   @atlas_width : Int32 = 512, @atlas_height : Int32 = 512)
    end

    def [](font : Text::Font) : Text::MsdfAtlas
      @atlases[font] ||= Text::MsdfAtlas.new(
        font,
        glyph_size: @glyph_size,
        px_range: @px_range,
        atlas_width: @atlas_width,
        atlas_height: @atlas_height
      )
    end

    def glyph_count : Int32
      @atlases.values.sum(&.glyph_count)
    end
  end

  alias MsdfAtlasSource = Text::MsdfAtlas | MsdfAtlasCache

  class Label
    getter text : String, family : Text::FontFamily, size : Float32, color : Garnet::Color
    getter shadow : Paint?
    property msdf_atlas : MsdfAtlasSource?
    @cache = {} of Float32 => Text::Paragraph
    @drawings = {} of Tuple(Float32, Garnet::Color, Garnet::Color?, UInt64) => Graphics::Drawing
    @min_word_width : Float32? = nil

    # *size* is in layout units and takes any number.
    def initialize(@text : String, @family : Text::FontFamily, size : Number = 18,
                   @color : Garnet::Color = Garnet::Color::WHITE,
                   @msdf_atlas : MsdfAtlasSource? = nil,
                   @shadow : Paint? = nil, *, @typography = Typography.new)
      @size = size.to_f32
      raise ArgumentError.new("Invalid font size") unless @size.finite? && @size > 0 && @size <= 4096
    end

    def with_text(value : String) : self
      self.class.new(value, family, size, color, @msdf_atlas, @shadow, typography: @typography)
    end

    def truncated?(width : Float32) : Bool
      !!@typography.max_lines && paragraph(width).text != text
    end

    private def shape(value, width)
      words = Text::Paragraph.layout(value, family, @typography.style(size, width))
      return words unless @typography.break_words? && words.width > width
      Text::Paragraph.layout(value, family, @typography.style(size, width, Text::WrapMode::Grapheme))
    end

    def paragraph(width : Float32) : Text::Paragraph
      width = {width, 0.001_f32}.max
      if @cache.size >= 8 && !@cache.has_key?(width)
        @cache.clear
        @drawings.clear
      end
      @cache[width] ||= begin
        full = shape(text, width)
        if @typography.limited?(full)
          @typography.fit(text) do |bytes, marker|
            shape(marker ? text.byte_slice(0, bytes).rstrip(' ') + "…" : "", width)
          end
        else
          full
        end
      end
    end

    def drawing(width : Float32, paint : Garnet::Color = color, *,
                msdf_atlas : MsdfAtlasSource? = nil,
                shadow : Garnet::Color? = nil) : Graphics::Drawing
      width = {width, 0.001_f32}.max
      paragraph = paragraph(width)
      source = msdf_atlas || @msdf_atlas
      atlas_id = source ? source.object_id : 0_u64
      resolved_shadow = shadow || (@shadow.is_a?(Garnet::Color) ? @shadow.as(Garnet::Color) : nil)
      key = {width, paint, resolved_shadow, atlas_id}
      @drawings.clear if @drawings.size >= 8 && !@drawings.has_key?(key)
      @drawings[key] ||= if sh = resolved_shadow
                           Graphics::Drawing.record do |canvas|
                             canvas.save do
                               canvas.translate(0.5_f32, 1.0_f32)
                               if source
                                 canvas.draw(msdf_paragraph_drawing(paragraph, sh, source))
                               else
                                 canvas.draw(paragraph.drawing(sh))
                               end
                             end
                             if source
                               canvas.draw(msdf_paragraph_drawing(paragraph, paint, source))
                             else
                               canvas.draw(paragraph.drawing(paint))
                             end
                           end
                         elsif source
                           msdf_paragraph_drawing(paragraph, paint, source)
                         else
                           paragraph.drawing(paint)
                         end
    end

    private def msdf_paragraph_drawing(paragraph : Text::Paragraph, paint : Garnet::Color,
                                       source : Text::MsdfAtlas | MsdfAtlasCache) : Graphics::Drawing
      Graphics::Drawing.record do |canvas|
        lines = paragraph.lines
        lines.each do |line|
          line.runs.each do |positioned|
            atlas = resolve_atlas(source, positioned.run.font)
            canvas.save do
              canvas.translate(positioned.x, positioned.baseline)
              if atlas
                canvas.draw(positioned.run.msdf_drawing(atlas, paint))
              else
                canvas.draw(positioned.run.primitive(paint))
              end
            end
          end
        end
      end
    end

    private def resolve_atlas(source : Text::MsdfAtlas | MsdfAtlasCache, font : Text::Font) : Text::MsdfAtlas?
      case source
      when MsdfAtlasCache
        source[font]
      when Text::MsdfAtlas
        source.font.same?(font) ? source : nil
      end
    end

    def measure(constraints : Layout::Constraints) : Layout::Size
      paragraph = paragraph(constraints.width || 1_000_000_f32)
      width = constraints.width_exact ? constraints.width.not_nil! : {paragraph.width, constraints.width || Float32::MAX}.min
      height = constraints.height_exact ? constraints.height.not_nil! : {paragraph.height, constraints.height || Float32::MAX}.min
      Layout::Size.new(width, height)
    end

    # Minimum horizontal width needed without breaking inside any word
    # (CSS `min-content` width for wrappable text). Cached per label.
    def min_word_width : Float32
      @min_word_width ||= begin
        if @text.empty? || @typography.max_lines
          0_f32
        elsif @typography.break_words?
          paragraph(1_f32).width
        elsif !@text.each_char.any?(&.whitespace?)
          paragraph(1_000_000_f32).width
        else
          max_w = 0_f32
          @text.split do |word|
            next if word.empty?
            w = Text::Paragraph.layout(word, @family, @typography.style(@size, 1_000_000_f32)).width
            max_w = w if w > max_w
          end
          max_w
        end
      end
    end
  end

  struct Caption < Garnet::Component
    getter label : Label

    def initialize(@label)
    end
  end

  struct Interactive < Garnet::Component
    getter state : Interaction

    def initialize(@state = Interaction.new)
    end
  end

  # An inline drawing in the content rectangle, published with normal UI clipping.
  struct ContentPaint < Garnet::Component
    getter draw : Proc(Graphics::Recorder, Float32, Float32, Nil)

    def initialize(&@draw : Graphics::Recorder, Float32, Float32 -> Nil)
    end
  end

  # A drawing shown in a node's content rectangle (inside padding and border),
  # above its background and below its caption, with normal UI clipping.
  # Replace the component to change it, for example every frame:
  #
  # ```
  # radar << UI::Picture.new(minimap.drawing)
  # ```
  #
  # Layout owns the scene `Graphics::Components::Picture` of every UI node
  # (it holds the node's whole paint), so use this component, not that one,
  # to draw on a UI node. `ContentPaint` draws with a callback instead.
  struct Picture < Garnet::Component
    # The drawing, in content coordinates; `nil` draws nothing.
    getter drawing : Graphics::Drawing?

    def initialize(@drawing : Graphics::Drawing? = nil)
    end
  end

  # :nodoc:
  # The scene outputs layout last wrote on a node, so it can tell a value the
  # game set apart from its own.
  struct Published < Garnet::Component
    getter placement : Scene::Components::Placement, visible : Bool, drawing : Graphics::Drawing

    def initialize(@placement, @visible, @drawing)
    end
  end

  module Widgets
    # A node that shows *drawing* in its content rectangle; see `UI::Picture`.
    # Size it with *style* (a drawing has no intrinsic size).
    def self.picture(drawing : Graphics::Drawing? = nil, style : Style = Style.new) : Entity
      entity = panel(style)
      entity << Picture.new(drawing)
      entity
    end

    def self.text_field(field : TextField, style : Style = Style.new(layout: Layout::Style.new(height: Layout::Length.points(40), padding: 8_f32))) : Entity
      entity = panel(style)
      entity << Editable.new(field)
      entity << Interactive.new
      entity << CursorHint.new(:text)
      entity << Semantics.new(:text_field)
      entity
    end

    def self.scroll_view(layout : Layout::Style = Layout::Style.new) : Entity
      entity = panel(Style.new(layout: layout, clip: true))
      entity << Scroll.new
      entity << Semantics.new(:scroll_view)
      entity
    end

    def self.panel(style : Style = Style.new) : Entity
      entity = Entity.new
      entity << style
      entity
    end

    def self.label(label : Label, style : Style = Style.new(clip: true)) : Entity
      entity = panel(style)
      entity << Caption.new(label)
      entity << Semantics.new(:text)
      entity
    end

    # A label showing the block's string, recomputed each layout (or only
    # when *revision* changes) through a `Bind` on its `LabelText`.
    def self.label(family : Text::FontFamily, size : Number = 18, color : Garnet::Color = Garnet::Color::WHITE,
                   style : Style = Style.new(clip: true), revision : Proc(UInt64)? = nil, &text : -> String) : Entity
      entity = label(Label.new(text.call, family, size, color), style)
      entity << Bind.text(revision, &text)
      entity
    end

    def self.button(label : Label? = nil, style : Style = Style.new) : Entity
      entity = panel(style)
      entity << Caption.new(label) if label
      entity << Interactive.new
      entity << Semantics.new(:button)
      entity
    end
  end
end
