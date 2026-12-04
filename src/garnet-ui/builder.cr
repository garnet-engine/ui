module Garnet::UI
  # Spawns UI entities as Crystal code runs: each call creates an entity
  # with its components at once and attaches it under the element being
  # built, and a block builds that entity's children. Nothing is deferred
  # and there is no tree to diff; what the builder returns are the entities
  # themselves, ready for `<<`, `Bind`, handlers and specs.
  #
  # ```
  # UI.build(root, family) do |gui|
  #   gui.row(gap: 8, padding: 12) do
  #     gui.label("Volume")
  #     gui.slider(bind: UI.field(player, Settings, volume))
  #     gui.button("Reset") { |event| event.defer { player << Settings.new } }
  #   end
  #   gui.list_of(-> { bag.items }, key: ->(item : Item) { item.id }, revision: -> { bag.revision }) do |item, gui|
  #     inventory_row(gui, item)
  #   end
  # end
  # ```
  #
  # Templates are plain methods that take the builder:
  #
  # ```
  # def inventory_row(gui : UI::Builder, item : UI::ListItem(Item)) : Entity
  #   gui.row(gap: 4) do
  #     gui.label { item.value.name }
  #     gui.label(color: MUTED) { item.value.count.to_s }
  #   end
  # end
  # ```
  #
  # Every element method takes the same options, applied to the entity it
  # makes:
  #
  # * layout keywords (`width`, `height`, `grow`, `gap`, `padding`,
  #   `direction`, `align`, …) build a `Layout::Style` that replaces the
  #   element's default layout, keeping the rest of its `Style`;
  # * `style:` replaces the whole `Style`;
  # * `box:` (`BoxStyle`), `foreground:` (a color or theme token), `name:`
  #   (a `Garnet::Name`, the element's id for stylesheets and `Attention`),
  #   `test_id:` and `bind:` (a `Bind`, added beside any the widget has);
  # * any further components, passed positionally (`ui.button("Delete",
  #   Danger.new)`), are added as they are.
  #
  # Text helpers use the builder's *family*, `text_size` and `text_color`
  # unless a call gives `size:` or `color:`.
  class Builder
    # The element children attach to now, or nil at the top of a detached
    # build (see `#roots`).
    getter parent : Entity?
    # The entities built at the top level, in order.
    getter roots = [] of Entity
    getter family : Text::FontFamily?
    property text_size : Float32 = 14_f32
    property text_color : Garnet::Color = Garnet::Color::WHITE

    def initialize(@parent : Entity? = nil, @family : Text::FontFamily? = nil, text_size : Number = 14,
                   @text_color : Garnet::Color = Garnet::Color::WHITE)
      @text_size = text_size.to_f32
    end

    # The font family text helpers use. Raises `ArgumentError` when the
    # builder has none.
    def family! : Text::FontFamily
      @family || raise ArgumentError.new("This UI builder has no font family; pass one to UI.build")
    end

    # Attaches *entity* (any widget, such as one from `Widgets`) under the
    # current element and applies the options (see `Builder`).
    def add(entity : Entity, *components, style : Style? = nil, box : BoxStyle? = nil,
            foreground : (Garnet::Color | Symbol)? = nil, name : String? = nil, test_id : String? = nil,
            bind : Bind? = nil, **layout) : Entity
      configure(entity, components, style, box, foreground, name, test_id, bind, layout)
      attach(entity)
    end

    # Applies the options to *entity* (see `Builder`) without attaching it,
    # as for the element a build starts from.
    def apply(entity : Entity, *components, style : Style? = nil, box : BoxStyle? = nil,
              foreground : (Garnet::Color | Symbol)? = nil, name : String? = nil, test_id : String? = nil,
              bind : Bind? = nil, **layout) : Entity
      configure(entity, components, style, box, foreground, name, test_id, bind, layout)
      entity
    end

    # Like `#add`, then builds *entity*'s children in the block.
    def add(entity : Entity, *components, style : Style? = nil, box : BoxStyle? = nil,
            foreground : (Garnet::Color | Symbol)? = nil, name : String? = nil, test_id : String? = nil,
            bind : Bind? = nil, **layout, &) : Entity
      add(entity, *components, **layout, style: style, box: box, foreground: foreground, name: name, test_id: test_id,
        bind: bind)
      within(entity) { yield self }
    end

    # Builds the block's elements under *entity*, which is already attached.
    def within(entity : Entity, &) : Entity
      previous = @parent
      @parent = entity
      begin
        yield self
      ensure
        @parent = previous
      end
      entity
    end

    # A plain container (`Widgets.panel`); a column unless `direction:` says otherwise.
    def panel(*components, **options) : Entity
      add(Widgets.panel, *components, **options)
    end

    def panel(*components, **options, &) : Entity
      add(Widgets.panel, *components, **options) { yield self }
    end

    # A container laying its children out left to right.
    def row(*components, **options) : Entity
      add(Widgets.panel, *components, **options, direction: Layout::Direction::Row)
    end

    def row(*components, **options, &) : Entity
      add(Widgets.panel, *components, **options, direction: Layout::Direction::Row) { yield self }
    end

    # A container laying its children out top to bottom.
    def column(*components, **options) : Entity
      add(Widgets.panel, *components, **options, direction: Layout::Direction::Column)
    end

    def column(*components, **options, &) : Entity
      add(Widgets.panel, *components, **options, direction: Layout::Direction::Column) { yield self }
    end

    # A vertically scrolling container (`Widgets.scroll_view`).
    def scroll(*components, **options, &) : Entity
      add(Widgets.scroll_view, *components, **options) { yield self }
    end

    # An empty element that takes the free space along its parent's direction.
    def spacer(*components, grow : Number = 1, **options) : Entity
      add(Widgets.panel, *components, **options, grow: grow)
    end

    # A label showing *text*.
    def label(text : String, *components, size : Number? = nil, color : Garnet::Color? = nil, **options) : Entity
      add(Widgets.label(text_label(text, size, color)), *components, **options)
    end

    # A label showing the block's string, recomputed each layout or, with
    # *revision*, only when that number changes (a `Bind` on its `LabelText`).
    def label(*components, size : Number? = nil, color : Garnet::Color? = nil, revision : Proc(UInt64)? = nil,
              **options, &text : -> String) : Entity
      entity = Widgets.label(family!, size || @text_size, color || @text_color, revision: revision, &text)
      add(entity, *components, **options)
    end

    # A button with *text* (or none); the block, when given, handles its clicks.
    def button(text : String? = nil, *components, size : Number? = nil, color : Garnet::Color? = nil, **options) : Entity
      add(Widgets.button(text.try { |value| text_label(value, size, color) }), *components, **options)
    end

    def button(text : String? = nil, *components, size : Number? = nil, color : Garnet::Color? = nil, **options,
               &on_click : Event -> Nil) : Entity
      entity = button(text, *components, **options, size: size, color: color)
      on(entity, :click, &on_click)
      entity
    end

    # A checkbox; its `Checked` follows *bind* (both ways) when given.
    def checkbox(text : String? = nil, *components, checked : Bool = false, bind : Target(Bool)? = nil,
                 size : Number? = nil, color : Garnet::Color? = nil, **options) : Entity
      entity = Widgets.checkbox(text.try { |value| text_label(value, size, color) }, checked: checked)
      add(entity, *components, **options, bind: bind.try { |target| Bind.value(Checked, target) })
    end

    # A switch; its `Checked` follows *bind* (both ways) when given.
    def switch(text : String? = nil, *components, checked : Bool = false, bind : Target(Bool)? = nil,
               size : Number? = nil, color : Garnet::Color? = nil, **options) : Entity
      entity = Widgets.switch(text.try { |value| text_label(value, size, color) }, checked: checked)
      add(entity, *components, **options, bind: bind.try { |target| Bind.value(Checked, target) })
    end

    # A slider; its `Amount` follows *bind* (both ways) when given.
    def slider(value : Number = 0, *components, minimum : Number = 0, maximum : Number = 1, step : Number = 0,
               bind : Target(Float32)? = nil, **options) : Entity
      entity = Widgets.slider(value.to_f32, minimum: minimum.to_f32, maximum: maximum.to_f32, step: step.to_f32)
      add(entity, *components, **options, bind: bind.try { |target| Bind.value(Amount, target) })
    end

    # A single-line text field showing *text*.
    def text_field(text : String = "", *components, size : Number? = nil, **options) : Entity
      add(Widgets.text_field(TextField.new(text, family!, (size || @text_size).to_f32)), *components, **options)
    end

    # An element whose children follow a collection by key (see `ListOf`).
    # The block builds one item's element with the builder it receives
    # (a template method can take it) and may build only that one element.
    def list_of(items : Proc(Array(T)), *components, key : Proc(T, K), revision : Proc(UInt64)? = nil,
                **options, &template : ListItem(T), Builder, Scope -> Nil) : Entity forall T, K
      list_of(ComputedTarget(Array(T)).new(revision, &items), *components, **options, key: key, &template)
    end

    def list_of(items : Target(Array(T)), *components, key : Proc(T, K), **options,
                &template : ListItem(T), Builder, Scope -> Nil) : Entity forall T, K
      family, size, color = @family, @text_size, @text_color
      list = ListOf.new(items, key: key) do |item, scope|
        Builder.template(family, size, color) { |builder| template.call(item, builder, scope) }
      end
      add(Widgets.panel, list, *components, **options)
    end

    # A scrolling list of *count*'s result rows, each *row_height* high,
    # that keeps only the visible rows' slots (see
    # `Widgets.virtual_list(count, row_height)`). The block builds one
    # slot's element with the builder it receives; bind it to the slot's
    # `RowIndex`. By default the list fills its container.
    def virtual_list(count : Proc(Int32), row_height : Number, *components, initial : Int32 = 16, **options,
                     &template : Entity, Builder -> Nil) : Entity
      family, size, color = @family, @text_size, @text_color
      list = Widgets.virtual_list(count, row_height.to_f32, initial: initial) do |slot|
        Builder.template(family, size, color) { |builder| template.call(slot, builder) }
      end
      add(list, *components, **options)
    end

    # An element that holds the block's subtree while *condition* is true
    # and despawns it when it turns false (see `Show`). The block builds
    # one element with the builder it receives.
    def show(condition : Proc(Bool), *components, revision : Proc(UInt64)? = nil, **options,
             &template : Builder, Scope -> Nil) : Entity
      show(ComputedTarget(Bool).new(revision, &condition), *components, **options, &template)
    end

    def show(condition : Target(Bool), *components, **options, &template : Builder, Scope -> Nil) : Entity
      family, size, color = @family, @text_size, @text_color
      shown = Show.new(condition) do |scope|
        Builder.template(family, size, color) { |builder| template.call(builder, scope) }
      end
      add(Widgets.panel, shown, *components, **options)
    end

    # Listens for *kind* events on *entity* (which needs `Interactive`, as
    # buttons and controls have). Pointer events from buttons other than
    # the primary one need *button* (nil for every button).
    def on(entity : Entity, kind : EventKind, capture = false, *,
           button : Garnet::Input::MouseButton? = Garnet::Input::MouseButton::Left, &block : Event -> Nil) : Subscription
      interactive = entity[Interactive]? || Interactive.new.tap { |component| entity << component }
      interactive.state.on(kind, capture, button: button, &block)
    end

    # Builds a detached template's single element, for `ListOf` and `Show`.
    protected def self.template(family : Text::FontFamily?, size : Float32, color : Garnet::Color, &) : Entity
      builder = new(nil, family, size, color)
      yield builder
      unless builder.roots.size == 1
        raise ArgumentError.new("A UI template builds exactly one element, not #{builder.roots.size}")
      end
      builder.roots.first
    end

    # A `Layout::Style` from builder layout keywords. `direction`, `align`
    # and `justify` also take a symbol or string naming the member
    # (`align: :center`).
    def self.layout(options : T) : Layout::Style forall T
      {% begin %}
        Layout::Style.new(
          {% for key in T.keys %}
            {% if key.stringify == "direction" %}
              direction: member(Layout::Direction, options[:direction]),
            {% elsif key.stringify == "align" %}
              align: member(Layout::Align, options[:align]),
            {% elsif key.stringify == "justify" %}
              justify: member(Layout::Justify, options[:justify]),
            {% else %}
              {{ key.id }}: options[{{ key.symbolize }}],
            {% end %}
          {% end %}
        )
      {% end %}
    end

    private def self.member(type : E.class, value : E) : E forall E
      value
    end

    private def self.member(type : E.class, value : Symbol | String) : E forall E
      E.parse(value.to_s)
    end

    private def text_label(text : String, size : Number?, color : Garnet::Color?) : Label
      Label.new(text, family!, size || @text_size, color || @text_color)
    end

    private def attach(entity : Entity) : Entity
      if parent = @parent
        parent << entity
      else
        @roots << entity
      end
      entity
    end

    private def configure(entity, components, style, box, foreground, name, test_id, bind, layout) : Nil
      entity << style if style
      unless layout.empty?
        current = entity[Style]? || Style.new
        entity << current.with_layout(Builder.layout(layout))
      end
      entity << box if box
      foreground.try { |color| entity << Foreground.new(color) }
      name.try { |id| entity << Garnet::Name.new(id) }
      if id = test_id
        semantics = entity[Semantics]?
        entity << Semantics.new(semantics.try(&.role) || Role::Text, semantics.try(&.label), test_id: id)
      end
      bind.try { |value| UI.bind(entity, value) }
      components.each { |component| entity << component }
    end
  end

  # Builds the block's elements under *parent*, as they run, and returns
  # *parent*. *family* is the font text helpers use.
  #
  # ```
  # UI.build(panel, family) do |gui|
  #   gui.label("Settings", size: 18)
  #   gui.checkbox("Music", bind: UI.field(player, Settings, music?))
  # end
  # ```
  def self.build(parent : Entity, family : Text::FontFamily? = nil, *, text_size : Number = 14,
                 text_color : Garnet::Color = Garnet::Color::WHITE, &) : Entity
    builder = Builder.new(parent, family, text_size, text_color)
    yield builder
    parent
  end

  # Builds one detached element with the block and returns it, for a
  # template that something else attaches (`Widgets.split_pane` sides,
  # dock panels, `Root.new`).
  #
  # ```
  # root = UI.build(family) { |gui| gui.column(padding: 12) { gui.label("Hello") } }
  # view = UI::Root.new(root)
  # ```
  def self.build(family : Text::FontFamily? = nil, *, text_size : Number = 14,
                 text_color : Garnet::Color = Garnet::Color::WHITE, &) : Entity
    Builder.template(family, text_size.to_f32, text_color) { |builder| yield builder }
  end
end
