module Garnet::UI
  # States the UI systems keep on elements, for stylesheets to match with
  # `:hovered`, `:pressed`, `:focused`, `:disabled`, `:current`, `:changed`,
  # `:badged` and `:drag_over` (see `Droppable`). `ui.states` sets the first four from interaction,
  # widgets set `Current` (an active tab), and `ui.attention` sets
  # `Changed` and `Badged`.
  struct Hovered < Garnet::Component
  end

  # :ditto:
  struct Pressed < Garnet::Component
  end

  # :ditto:
  struct Focused < Garnet::Component
  end

  # :ditto:
  struct Disabled < Garnet::Component
  end

  # :ditto:
  struct Current < Garnet::Component
  end

  # :ditto:
  struct Changed < Garnet::Component
  end

  # :ditto:
  struct Badged < Garnet::Component
  end

  # Padding, gap and size a stylesheet gives an element, over the values in
  # its `Style` layout (which keeps the structure: direction, grow,
  # alignment). Nil fields leave the layout's value.
  struct Spacing < Garnet::Component
    getter padding : Float32?, padding_left : Float32?, padding_top : Float32?, padding_right : Float32?, padding_bottom : Float32?
    getter gap : Float32?, width : Float32?, height : Float32?

    def initialize(padding : Number? = nil, padding_left : Number? = nil, padding_top : Number? = nil,
                   padding_right : Number? = nil, padding_bottom : Number? = nil,
                   gap : Number? = nil, width : Number? = nil, height : Number? = nil)
      @padding = padding.try(&.to_f32)
      @padding_left = padding_left.try(&.to_f32)
      @padding_top = padding_top.try(&.to_f32)
      @padding_right = padding_right.try(&.to_f32)
      @padding_bottom = padding_bottom.try(&.to_f32)
      @gap = gap.try(&.to_f32)
      @width, @height = width.try(&.to_f32), height.try(&.to_f32)
      if {@padding, @padding_left, @padding_top, @padding_right, @padding_bottom, @gap, @width, @height}.any? { |value| value && !(value.finite? && value >= 0) }
        raise ArgumentError.new("Spacing must be finite and nonnegative")
      end
    end

    # *layout* with these values in place of its own.
    def apply(layout : Layout::Style) : Layout::Style
      layout.with_spacing(
        padding: @padding,
        padding_left: @padding_left,
        padding_top: @padding_top,
        padding_right: @padding_right,
        padding_bottom: @padding_bottom,
        gap: @gap,
        width: @width,
        height: @height
      )
    end
  end

  # A highlight drawn over an element: an outline of *width* in *color*
  # and a fill of *color* at *tint* opacity, with *radius* corners. With
  # *fades_with* (a component type name), it fades out as that component's
  # `Garnet::Expiry` runs, as attention glows do with `Changed`.
  struct Glow < Garnet::Component
    getter color : Garnet::Color, width : Float32, tint : Float32, radius : Float32, fades_with : String?

    def initialize(@color : Garnet::Color, width : Number = 2, tint : Number = 0.22, radius : Number = 4, @fades_with : String? = nil)
      @width, @tint, @radius = width.to_f32, tint.to_f32, radius.to_f32
    end
  end

  # A dot drawn at an element's top-right corner, such as a tab's
  # "changed while you were away" badge.
  struct Dot < Garnet::Component
    getter color : Garnet::Color, radius : Float32, inset : Float32

    def initialize(@color : Garnet::Color, radius : Number = 3.5, inset : Number = 3)
      @radius, @inset = radius.to_f32, inset.to_f32
    end
  end

  # One component a stylesheet rule puts on matching elements, with how to
  # read and remove that component type.
  record StyleValue, type : String, value : Garnet::Component, get : Proc(Garnet::Entity, Garnet::Component?),
    remove : Proc(Garnet::Entity, Nil)

  # Collects the components a rule gives its elements. Each call adds one
  # component; `#add` takes any.
  class StyleBuilder
    getter values = [] of StyleValue

    # Puts *component* on matching elements.
    def add(component : T) : self forall T
      {% unless T < Garnet::Component %}
        {% raise "Stylesheet rules add Garnet::Components, not #{T}" %}
      {% end %}
      @values.reject! { |value| value.type == T.name }
      @values << StyleValue.new(T.name, component,
        ->(entity : Garnet::Entity) { entity[T]?.as(Garnet::Component?) },
        ->(entity : Garnet::Entity) { entity.delete(T); nil })
      self
    end

    # A `BoxStyle`: fill, radius, borders, outline, shadow, opacity.
    def box(**options) : self
      add(BoxStyle.new(**options))
    end

    # A `Foreground` text and icon color.
    def foreground(color : Garnet::Color | Symbol) : self
      add(Foreground.new(color))
    end

    # A `Spacing`: padding, gap, width, height.
    def spacing(**options) : self
      add(Spacing.new(**options))
    end

    # A `Glow` highlight.
    def glow(color : Garnet::Color, **options) : self
      add(Glow.new(color, **options))
    end

    # A `Dot` badge.
    def dot(color : Garnet::Color, **options) : self
      add(Dot.new(color, **options))
    end
  end

  # Rules that give elements components by what they are and their state,
  # like CSS. Put one on an entity with `Styles` and the `ui.styles` system
  # keeps its subtree styled. Build it with `UI.stylesheet`, which takes
  # CSS-style selector strings, or with `#rule`:
  #
  # ```
  # sheet = UI.stylesheet do
  #   rule ".Button" { |style| style.box(fill: SURFACE, radius: 4).spacing(padding: 4) }
  #   rule(".Button:hovered", &.box(fill: ACCENT, radius: 4))
  #   rule(".Button.Danger", &.foreground(RED))
  # end
  # ```
  class StyleSheet
    record Rule, selector : Garnet::Selector, values : Array(StyleValue), order : Int32

    getter rules = [] of Rule

    # Adds a rule giving elements matched by *selector* the components the
    # block adds to its builder. Later rules win over earlier ones of the
    # same specificity.
    def rule(selector : Garnet::Selector, & : StyleBuilder ->) : self
      builder = StyleBuilder.new
      yield builder
      @rules << Rule.new(selector, builder.values, @rules.size)
      self
    end

    # A copy with *other*'s rules after this sheet's, so they win ties.
    def +(other : StyleSheet) : StyleSheet
      sheet = StyleSheet.new
      (rules + other.rules).each_with_index { |item, index| sheet.rules << item.copy_with(order: index) }
      sheet
    end
  end

  # Applies *sheet* to this entity and its descendants. Sheets nest: below
  # an inner `Styles`, both apply and the inner one wins. An *isolated*
  # sheet ignores the sheets above it.
  struct Styles < Garnet::Component
    getter sheet : StyleSheet
    getter? isolated : Bool

    def initialize(@sheet : StyleSheet, *, @isolated : Bool = false)
    end
  end

  # The components a stylesheet put on an entity, so it can replace or
  # remove them later without touching components set any other way.
  struct Styled < Garnet::Component
    getter applied : Hash(String, StyleValue)

    def initialize(@applied = {} of String => StyleValue)
    end
  end

  # A `Garnet::Selector` from a CSS-style string (see `Garnet.selector`),
  # with the UI's states: `:hovered`, `:pressed`, `:focused`, `:disabled`,
  # `:current`, `:changed`, `:badged` and `:drag_over`.
  #
  # ```
  # UI.selector("#save.Button.Danger:hovered")
  # ```
  macro selector(text)
    ::Garnet.selector({{ text }}, ::Garnet::UI)
  end

  # Builds a `StyleSheet`. Inside the block, `rule "selector" { |style| ... }`
  # takes a CSS-style selector string (see `UI.selector`) and
  # `rule selector { |style| ... }` a `Garnet::Selector`; other code runs
  # as written.
  macro stylesheet(&block)
    %sheet = ::Garnet::UI::StyleSheet.new
    {% nodes = block.body.is_a?(Expressions) ? block.body.expressions : [block.body] %}
    {% for node in nodes %}
      {% if node.is_a?(Call) && node.name == "rule" && node.receiver.is_a?(Nop) && node.args.size == 1 && node.block %}
        {% if node.args[0].is_a?(StringLiteral) %}
          %sheet.rule(::Garnet::UI.selector({{ node.args[0] }})) {{ node.block }}
        {% else %}
          %sheet.rule({{ node.args[0] }}) {{ node.block }}
        {% end %}
      {% else %}
        {{ node }}
      {% end %}
    {% end %}
    %sheet
  end
end
