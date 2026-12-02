module Garnet::UI
  # States the UI systems keep on elements, for stylesheets to match with
  # `:hover`, `:active`, `:focus`, `:disabled`, `:current` (also
  # `:selected` and `:checked`), `:changed` and `:badged`. `ui.states` sets
  # the first four from interaction, widgets set `Current` (an active tab),
  # and `ui.attention` sets `Changed` and `Badged`.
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
    getter padding : Float32?, gap : Float32?, width : Float32?, height : Float32?

    def initialize(padding : Number? = nil, gap : Number? = nil, width : Number? = nil, height : Number? = nil)
      @padding, @gap = padding.try(&.to_f32), gap.try(&.to_f32)
      @width, @height = width.try(&.to_f32), height.try(&.to_f32)
      if {@padding, @gap, @width, @height}.any? { |value| value && !(value.finite? && value >= 0) }
        raise ArgumentError.new("Spacing must be finite and nonnegative")
      end
    end

    # *layout* with these values in place of its own.
    def apply(layout : Layout::Style) : Layout::Style
      layout.with_spacing(padding: @padding, gap: @gap, width: @width, height: @height)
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

  # Which elements a stylesheet rule applies to: an `ElementId`, component
  # types the element must have (marker components such as `Button` and
  # `Danger`) and states (such as `Hovered`), each optional. Write one with
  # `UI.selector("#save.Button.Danger:hover")`, or directly:
  #
  # ```
  # UI::Selector.new(id: "save", components: {Button, Danger}, states: {Hovered})
  # ```
  struct Selector
    # One required component type, with a test for it.
    record Requirement, type : String, present : Proc(Garnet::Entity, Bool)

    getter id : String?
    getter requirements : Array(Requirement)

    def self.new(*, id : String? = nil, components : C = Tuple.new, states : S = Tuple.new) : self forall C, S
      requirements = [] of Requirement
      {% for type in C.type_vars + S.type_vars %}
        requirements << Requirement.new({{ type.instance }}.name, ->(entity : Garnet::Entity) { !entity[{{ type.instance }}]?.nil? })
      {% end %}
      new(id, requirements)
    end

    def initialize(@id : String?, @requirements : Array(Requirement))
    end

    # Ids count most, then each component or state, as in CSS.
    def specificity : Int32
      (@id ? 100 : 0) + @requirements.size * 10
    end

    def matches?(entity : Garnet::Entity) : Bool
      if id = @id
        return false unless entity[ElementId]?.try(&.id) == id
      end
      @requirements.all?(&.present.call(entity))
    end

    def to_s(io : IO) : Nil
      @id.try { |value| io << '#' << value }
      @requirements.each { |requirement| io << '.' << requirement.type.split("::").last }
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
  #   rule(".Button:hover", &.box(fill: ACCENT, radius: 4))
  #   rule(".Button.Danger", &.foreground(RED))
  # end
  # ```
  class StyleSheet
    record Rule, selector : Selector, values : Array(StyleValue), order : Int32

    getter rules = [] of Rule

    # Adds a rule giving elements matched by *selector* the components the
    # block adds to its builder. Later rules win over earlier ones of the
    # same specificity.
    def rule(selector : Selector, & : StyleBuilder ->) : self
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

  # A `Selector` from a CSS-style string: `#id` an `ElementId`, `.Name` a
  # component type (resolved where the macro is used, so `.Button` is
  # `Button` in scope, and a typo is a compile error), and `:state` one of
  # `hover`, `active`/`pressed`, `focus`, `disabled`, `current`/`selected`/`checked`,
  # `changed` and `badged`.
  #
  # ```
  # UI.selector("#save.Button.Danger:hover")
  # ```
  macro selector(text)
    {% parts = text.gsub(/(?<!:)([#.]|:(?!:))/, " \\1").split(" ").reject(&.empty?) %}
    {% id = nil %}
    {% components = [] of String %}
    {% states = [] of String %}
    {% state_types = {"hover" => "Hovered", "active" => "Pressed", "pressed" => "Pressed", "focus" => "Focused",
                      "disabled" => "Disabled", "current" => "Current", "selected" => "Current", "checked" => "Current",
                      "changed" => "Changed", "badged" => "Badged"} %}
    {% for part in parts %}
      {% if part.starts_with?("#") %}
        {% id = part[1..-1] %}
      {% elsif part.starts_with?(".") %}
        {% components << part[1..-1] %}
      {% elsif part.starts_with?(":") %}
        {% state = state_types[part[1..-1]] %}
        {% raise "Unknown state #{part} in selector #{text}; use :hover, :active, :focus, :disabled, :current, :changed or :badged" unless state %}
        {% states << "::Garnet::UI::#{state.id}" %}
      {% else %}
        {% raise "Expected #id, .Component or :state in selector #{text}, got #{part}" %}
      {% end %}
    {% end %}
    ::Garnet::UI::Selector.new(id: {{ id }},
      components: {% if components.empty? %}Tuple.new{% else %}{ {{ components.join(", ").id }}, }{% end %},
      states: {% if states.empty? %}Tuple.new{% else %}{ {{ states.join(", ").id }}, }{% end %})
  end

  # Builds a `StyleSheet`. Inside the block, `rule "selector" { |style| ... }`
  # takes a CSS-style selector string (see `UI.selector`) and
  # `rule selector { |style| ... }` a `Selector`; other code runs as written.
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
