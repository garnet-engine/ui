module Garnet::UI
  # Draws a check mark or a switch for the element's `Checked`.
  struct Selected < Garnet::Component
    getter? switch : Bool

    def initialize(@switch = false)
    end

    # Whether *entity* is checked.
    def checked?(entity : Entity) : Bool
      entity[Checked]?.try(&.value) || false
    end

    # The accessibility value of *entity*.
    def value(entity : Entity) : String
      checked?(entity) ? "On" : "Off"
    end

    # The leading edge reserved by a checkbox or switch and its label gap.
    def indicator_width(width : Float32, height : Float32) : Float32
      size = {16_f32, width, height}.min
      return 0_f32 unless size > 0
      (@switch ? {size * 1.8_f32, width}.min : size) + 6_f32
    end

    protected def draw(canvas, entity : Entity, width : Float32, height : Float32, theme : Theme) : Float32
      checked = checked?(entity)
      size = {16_f32, width, height}.min
      return 0_f32 unless size > 0
      wide = indicator_width(width, height) - 6_f32
      rtl = entity[Box].writing_direction.rtl?
      left = rtl ? width - wide : 0_f32
      y = (height - size) / 2_f32
      accent = checked ? Garnet::Color.new(0.16_f32, 0.55_f32, 0.72_f32, 1_f32) : Garnet::Color.new(0.26_f32, 0.28_f32, 0.31_f32, 1_f32)
      canvas.fill(Vector::Path.build { |path| path.round_rect(left, y, wide, size, @switch ? size/2 : 3_f32) }, accent)
      if @switch
        x = checked != rtl ? wide - size/2_f32 : size/2_f32
        canvas.fill(Vector::Path.build { |path| path.circle(left + x, y + size/2_f32, size*0.32_f32) }, Garnet::Color::WHITE)
      elsif checked
        mark = Vector::Path.build do |path|
          path.move_to(left + size*0.2_f32, y + size*0.51_f32)
          path.line_to(left + size*0.43_f32, y + size*0.72_f32)
          path.line_to(left + size*0.80_f32, y + size*0.27_f32)
        end
        canvas.stroke(mark, Garnet::Color::WHITE, Vector::Stroke.new(width: size * 0.13_f32))
      end
      wide + 6_f32
    end
  end

  # A slider's bounds; its number is the element's `Amount`.
  struct RangeControl < Garnet::Component
    getter minimum : Float32, maximum : Float32, step : Float32

    def initialize(@minimum = 0_f32, @maximum = 1_f32, @step = 0_f32)
      unless {minimum, maximum, step}.all?(&.finite?) && minimum < maximum && step >= 0
        raise ArgumentError.new("Expected finite increasing slider bounds and nonnegative step")
      end
    end

    # *entity*'s number.
    def value(entity : Entity) : Float32
      entity[Amount]?.try(&.value) || minimum
    end

    # Share the exact input axis with pointer recording, including RTL.
    protected def fraction_at(box : Box, width : Float32, x : Float32) : Float32?
      track = width - box.insets.horizontal
      return unless track > 0 && x.finite?
      fraction = (x - box.insets.left) / track
      box.writing_direction.rtl? ? 1_f32 - fraction : fraction
    end

    def set_fraction(entity : Entity, fraction : Float32) : Nil
      set(entity, (minimum.to_f64 + fraction.clamp(0_f32, 1_f32) * (maximum.to_f64 - minimum)).to_f32)
    end

    def adjust(entity : Entity, sign : Int32) : Nil
      increment = step > 0 ? step : (maximum - minimum) / 100_f32
      set(entity, value(entity) + sign * increment)
    end

    def fraction(entity : Entity) : Float32
      ((value(entity).clamp(minimum, maximum).to_f64 - minimum) / (maximum.to_f64 - minimum)).to_f32
    end

    protected def draw(canvas, entity : Entity, width : Float32, height : Float32)
      return unless width > 0 && height > 0
      fraction = fraction(entity)
      fraction = 1_f32 - fraction if entity[Box].writing_direction.rtl?
      radius = {6_f32, width/2_f32, height/2_f32}.min
      center = height / 2_f32
      rail = Vector::Path.build { |path| path.round_rect(0_f32, center - radius/3_f32, width, radius*2/3_f32, radius/3_f32) }
      knob = Vector::Path.build { |path| path.circle(radius + fraction * (width - 2*radius), center, radius) }
      canvas.fill(rail, Garnet::Color.new(0.26_f32, 0.28_f32, 0.31_f32, 1_f32))
      canvas.fill(knob, Garnet::Color.new(0.16_f32, 0.55_f32, 0.72_f32, 1_f32))
    end

    # Writes *number*, stepped and clamped, as *entity*'s `Amount`.
    def set(entity : Entity, number : Float32) : Nil
      return unless number.finite?
      number = (minimum.to_f64 + ((number.to_f64 - minimum) / step).round * step).to_f32 if step > 0 && minimum < number < maximum
      entity << Amount.new(number.clamp(minimum, maximum))
    end
  end

  class Frame
    # Logical position along the track and vertical fraction of the control.
    # Retain overshoot so releasing outside does not turn into a click.
    def slider_position(entity : Entity, x : Float32, y : Float32) : Tuple(Float32, Float32)?
      region = slider_region(entity) || return
      point = region.local(x, y) || return
      along = entity[RangeControl].fraction_at(entity[Box], region.width, point[0]) || return
      across = point[1] / region.height
      {along, across} if along.finite? && across.finite?
    end

    # Invert slider_position on the current layout. Check pointer_target
    # before pressing. Captured moves can cross other controls.
    def slider_point(entity : Entity, along : Float32, across : Float32 = 0.5_f32) : Tuple(Float32, Float32)?
      region = slider_region(entity) || return
      box = entity[Box]
      track = region.width - box.insets.horizontal
      return unless track > 0
      along = 1_f32 - along if box.writing_direction.rtl?
      x, y = region.matrix.transform(box.insets.left + along * track, region.height * across)
      {x, y} if x.finite? && y.finite?
    end

    private def slider_region(entity)
      region = region_for(entity) || return
      region if valid?(region) && region.height > 0 && entity[RangeControl]? && entity[Box]?
    end
  end

  module Widgets
    # A checkbox whose `Checked` starts as *checked*; clicking toggles it.
    def self.checkbox(label : Label? = nil, style : Style = control_style, *, checked : Bool = false) : Entity
      toggle(checked, label, style, false)
    end

    # A switch whose `Checked` starts as *checked*; clicking toggles it.
    def self.switch(label : Label? = nil, style : Style = control_style, *, checked : Bool = false) : Entity
      toggle(checked, label, style, true)
    end

    # A slider whose `Amount` starts at *value*; dragging and the arrow keys write it.
    def self.slider(value : Float32 = 0_f32, *, minimum = 0_f32, maximum = 1_f32, step = 0_f32,
                    style : Style = control_style) : Entity
      node = button(style: style)
      control = RangeControl.new(minimum, maximum, step)
      node << control
      node << Amount.new(value.clamp(minimum, maximum))
      node << Semantics.new(:slider)
      state = node[Interactive].state
      {EventKind::PointerDown, EventKind::PointerMove}.each do |kind|
        state.on(kind) do |event|
          point = event.local_position
          if state.pressed? && point && event.target_width > 0
            live = node[RangeControl]? || control
            fraction = live.fraction_at(node[Box], event.target_width, point[0]) || next
            event.defer { live.set_fraction(node, fraction) }
          end
        end
      end
      node
    end

    # A radio group whose `Choice` is the selected index (*selected* initially).
    # Each item is `Checked` while its index is chosen.
    def self.radio_group(labels : Indexable(Label), *, selected : Int32? = nil, style : Style = Style.new) : Entity
      node = panel(style)
      node << Choice.new(selected)
      labels.each_with_index do |label, index|
        item = button(label, control_style)
        item << Selected.new
        item << Semantics.new(:radio)
        item << Bind.compute(Checked) { node[Choice]?.try(&.value) == index }
        item[Interactive].state.on(:click) { |event| event.defer { node << Choice.new(index); nil } }
        node << item
      end
      node
    end

    # Tabs whose `Choice` is the shown page's index (*selected* initially).
    def self.tabs(labels : Indexable(Label), pages : Indexable(Entity), *, selected : Int32 = 0,
                  style : Style = Style.new) : Entity
      raise ArgumentError.new("Expected matching tab labels and content") unless labels.size == pages.size && !labels.empty?
      wrapper = panel(style)
      wrapper << Choice.new(selected)
      row = panel(Style.new(layout: Layout::Style.new(direction: :row, gap: 6_f32)))
      wrapper << row
      labels.each_with_index do |label, index|
        tab = button(label, Style.new(layout: Layout::Style.new(padding: 8_f32)))
        tab << Tab.new
        tab << UnderlinedTab.new
        tab << Semantics.new(:tab)
        tab << Bind.apply(-> { wrapper[Choice]?.try(&.value) == index }) do |node, active|
          StateSystem.mark(node, Current, active)
          node << Checked.new(active)
          node << BoxStyle.new(bottom: active ? Border.new(2_f32, :primary) : nil)
        end
        tab[Interactive].state.on(:click) { |event| event.defer { wrapper << Choice.new(index); nil } }
        row << tab
      end
      pages.each_with_index do |page, index|
        UI.bind(page, Bind.compute(Shown) { wrapper[Choice]?.try(&.value) == index })
        wrapper << page
      end
      wrapper
    end

    # A checkbox heading that shows *content* while checked (*open* initially).
    def self.collapsible(label : Label, content : Entity, *, open : Bool = false, style : Style = Style.new) : Entity
      wrapper = panel(style)
      toggle = checkbox(label, checked: open)
      wrapper << toggle
      UI.bind(content, Bind.compute(Shown) { toggle[Checked]?.try(&.value) || false })
      wrapper << content
      wrapper
    end

    private def self.toggle(checked, label, style, switch) : Entity
      node = button(label, style)
      node << Selected.new(switch)
      node << Checked.new(checked)
      node << Semantics.new(switch ? Role::Switch : Role::Checkbox)
      node[Interactive].state.on(:click) do |event|
        event.defer { node << Checked.new(!(node[Checked]?.try(&.value) || false)); nil }
      end
      node
    end

    private def self.control_style : Style
      Style.new(layout: Layout::Style.new(height: Layout::Length.points(28), padding: 4_f32))
    end
  end
end
