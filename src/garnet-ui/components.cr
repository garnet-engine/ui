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

  struct Box < Garnet::Component
    getter rect : Layout::Rect

    def initialize(@rect)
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

  class Label
    getter text : String, family : Text::FontFamily, size : Float32, color : Garnet::Color
    @cache = {} of Float32 => Text::Paragraph
    @drawings = {} of Tuple(Float32, Garnet::Color) => Graphics::Drawing

    # *size* is in layout units and takes any number.
    def initialize(@text : String, @family : Text::FontFamily, size : Number = 18, @color : Garnet::Color = Garnet::Color::WHITE)
      @size = size.to_f32
      raise ArgumentError.new("Invalid font size") unless @size.finite? && @size > 0 && @size <= 4096
    end

    def paragraph(width : Float32) : Text::Paragraph
      width = {width, 0.001_f32}.max
      if @cache.size >= 8 && !@cache.has_key?(width)
        @cache.clear
        @drawings.clear
      end
      @cache[width] ||= Text::Paragraph.layout(text, family, Text::ParagraphStyle.new(size, width))
    end

    def drawing(width : Float32, paint : Garnet::Color = color) : Graphics::Drawing
      width = {width, 0.001_f32}.max
      paragraph = paragraph(width)
      key = {width, paint}
      @drawings.clear if @drawings.size >= 8 && !@drawings.has_key?(key)
      @drawings[key] ||= paragraph.drawing(paint)
    end

    def measure(constraints : Layout::Constraints) : Layout::Size
      paragraph = paragraph(constraints.width || 1_000_000_f32)
      width = constraints.width_exact ? constraints.width.not_nil! : {paragraph.width, constraints.width || Float32::MAX}.min
      height = constraints.height_exact ? constraints.height.not_nil! : {paragraph.height, constraints.height || Float32::MAX}.min
      Layout::Size.new(width, height)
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

    # Bind a formatted string to the caption for the lifetime of the owning scope.
    def self.label(scope : Scope, text : Signals::Readable(String), family : Text::FontFamily,
                   size : Number = 18, color : Garnet::Color = Garnet::Color::WHITE,
                   style : Style = Style.new(clip: true)) : Entity
      entity = panel(style)
      entity << Semantics.new(:text)
      scope.bind(text) { |value| entity << Caption.new(Label.new(value, family, size, color)) }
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
