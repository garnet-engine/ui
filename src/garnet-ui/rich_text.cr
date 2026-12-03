module Garnet::UI
  # Attributed multi-span label with caching, measurement, and link hit-testing.
  class RichLabel
    getter spans : Array(Text::RichSpan)
    getter fonts : Text::RichFontSet
    getter size : Float32
    getter color : Garnet::Color
    getter align : Text::TextAlign
    @cache = {} of Float32 => Text::RichParagraph
    @drawings = {} of Tuple(Float32, Garnet::Color) => Graphics::Drawing

    def initialize(spans : Indexable(Text::RichSpan), fonts : Text::RichFontSet | Text::FontFamily,
                   size : Number = 18, @color : Garnet::Color = Garnet::Color::WHITE,
                   @align : Text::TextAlign = Text::TextAlign::Start)
      @spans = spans.to_a
      @fonts = fonts.is_a?(Text::RichFontSet) ? fonts : Text::RichFontSet.new(fonts)
      @size = size.to_f32
      raise ArgumentError.new("Invalid font size") unless @size.finite? && @size > 0 && @size <= 4096
    end

    def self.markup(text : String, fonts : Text::RichFontSet | Text::FontFamily,
                    size : Number = 18, color : Garnet::Color = Garnet::Color::WHITE,
                    align : Text::TextAlign = Text::TextAlign::Start) : self
      font_set = fonts.is_a?(Text::RichFontSet) ? fonts : Text::RichFontSet.new(fonts)
      new(Text::RichText.parse_markup(text, font_set.icons), font_set, size, color, align)
    end

    def plain_text : String
      @spans.map(&.text).join
    end

    def paragraph(width : Float32) : Text::RichParagraph
      width = {width, 0.001_f32}.max
      if @cache.size >= 8 && !@cache.has_key?(width)
        @cache.clear
        @drawings.clear
      end
      @cache[width] ||= Text::RichParagraph.layout(@spans, @fonts, Text::ParagraphStyle.new(@size, width, align: @align))
    end

    def drawing(width : Float32, paint : Garnet::Color = @color,
                link_color : Garnet::Color = Garnet::Color.new(0.25_f32, 0.55_f32, 0.95_f32, 1_f32)) : Graphics::Drawing
      width = {width, 0.001_f32}.max
      key = {width, paint}
      @drawings.clear if @drawings.size >= 8 && !@drawings.has_key?(key)
      @drawings[key] ||= paragraph(width).drawing(paint, link_color)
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
  end

  # Attributed rich-text caption component on a UI node.
  struct RichCaption < Garnet::Component
    getter label : RichLabel
    getter on_link : Proc(String, Nil)?

    def initialize(@label : RichLabel, @on_link : Proc(String, Nil)? = nil)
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
      interactive = Interactive.new
      interactive.state.on(EventKind::Click) do |event|
        if (box = entity[Box]?.try(&.rect)) && (st = entity[Style]?)
          origin_x, origin_y = 0_f32, 0_f32
          cursor = entity.as(Entity?)
          while node = cursor
            if placement = node[Scene::Components::Placement]?
              origin_x += placement.x
              origin_y += placement.y
            end
            cursor = node.parent
          end
          inset = st.layout.padding + st.layout.border
          local_x = event.x - origin_x - inset
          local_y = event.y - origin_y - inset
          content_w = {box.width - 2_f32 * inset, 1_f32}.max
          if target = label.link_at(local_x, local_y, content_w)
            on_link.call(target)
          end
        end
      end
      entity << interactive
      entity
    end
  end
end
