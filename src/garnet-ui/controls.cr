module Garnet::UI
  struct Selected < Garnet::Component
    getter checked : Signals::Readable(Bool)

    def initialize(@checked : Signals::Readable(Bool), @switch = false)
    end

    def value : String
      checked.get ? "On" : "Off"
    end

    protected def draw(canvas, width : Float32, height : Float32, theme : Theme) : Float32
      size = {16_f32, width, height}.min
      return 0_f32 unless size > 0
      wide = @switch ? {size * 1.8_f32, width}.min : size
      y = (height - size) / 2_f32
      accent = checked.get ? Garnet::Color.new(0.16_f32, 0.55_f32, 0.72_f32, 1_f32) : Garnet::Color.new(0.26_f32, 0.28_f32, 0.31_f32, 1_f32)
      canvas.fill(Vector::Path.build { |path| path.round_rect(0, y, wide, size, @switch ? size/2 : 3_f32) }, accent)
      if @switch
        x = checked.get ? wide - size/2_f32 : size/2_f32
        canvas.fill(Vector::Path.build { |path| path.circle(x, y + size/2_f32, size*0.32_f32) }, Garnet::Color::WHITE)
      elsif checked.get
        mark = Vector::Path.build do |path|
          path.move_to(size*0.2_f32, y + size*0.51_f32)
          path.line_to(size*0.43_f32, y + size*0.72_f32)
          path.line_to(size*0.80_f32, y + size*0.27_f32)
        end
        canvas.stroke(mark, Garnet::Color::WHITE, Vector::Stroke.new(width: size * 0.13_f32))
      end
      wide + 6_f32
    end
  end

  struct RangeControl < Garnet::Component
    getter value : Signals::State(Float32), minimum : Float32, maximum : Float32, step : Float32

    def initialize(@value, @minimum = 0_f32, @maximum = 1_f32, @step = 0_f32)
      unless {minimum, maximum, step, value.get}.all?(&.finite?) && minimum < maximum && step >= 0
        raise ArgumentError.new("Expected finite increasing slider bounds and nonnegative step")
      end
    end

    def set_fraction(fraction : Float32) : Nil
      set((minimum.to_f64 + fraction.clamp(0_f32, 1_f32) * (maximum.to_f64 - minimum)).to_f32)
    end

    def adjust(sign : Int32) : Nil
      increment = step > 0 ? step : (maximum - minimum) / 100_f32
      set(value.get + sign * increment)
    end

    def fraction : Float32
      ((value.get.clamp(minimum, maximum).to_f64 - minimum) / (maximum.to_f64 - minimum)).to_f32
    end

    protected def draw(canvas, width : Float32, height : Float32)
      return unless width > 0 && height > 0
      radius = {6_f32, width/2_f32, height/2_f32}.min
      center = height / 2_f32
      rail = Vector::Path.build { |path| path.round_rect(0_f32, center - radius/3_f32, width, radius*2/3_f32, radius/3_f32) }
      knob = Vector::Path.build { |path| path.circle(radius + fraction * (width - 2*radius), center, radius) }
      canvas.fill(rail, Garnet::Color.new(0.26_f32, 0.28_f32, 0.31_f32, 1_f32))
      canvas.fill(knob, Garnet::Color.new(0.16_f32, 0.55_f32, 0.72_f32, 1_f32))
    end

    private def set(number : Float32) : Nil
      number = (minimum.to_f64 + ((number.to_f64 - minimum) / step).round * step).to_f32 if step > 0 && minimum < number < maximum
      value.set(number.clamp(minimum, maximum))
    end
  end

  module Widgets
    def self.checkbox(state : Signals::State(Bool), label : Label? = nil, style : Style = control_style) : Entity
      toggle(state, label, style, false)
    end

    def self.switch(state : Signals::State(Bool), label : Label? = nil, style : Style = control_style) : Entity
      toggle(state, label, style, true)
    end

    def self.slider(value : Signals::State(Float32), *, minimum = 0_f32, maximum = 1_f32, step = 0_f32,
                    style : Style = control_style) : Entity
      node = button(style: style)
      control = RangeControl.new(value, minimum, maximum, step)
      node << control
      node << Semantics.new(:slider)
      state = node[Interactive].state
      {EventKind::PointerDown, EventKind::PointerMove}.each do |kind|
        state.on(kind) do |event|
          point = event.local_position
          if state.pressed.get && point && event.target_width > 0
            fraction = point[0] / event.target_width
            event.defer { control.set_fraction(fraction) }
          end
        end
      end
      node
    end

    def self.radio_group(values : Indexable(T), labels : Indexable(Label), selected : Signals::State(T),
                         *, style : Style = Style.new) : Entity forall T
      raise ArgumentError.new("Expected matching radio values and labels") unless values.size == labels.size
      node = panel(style)
      values.each_with_index do |value, index|
        item = button(labels[index], control_style)
        item << Selected.new(Signals::Computed(Bool).new { selected.get == value })
        item << Semantics.new(:radio)
        item[Interactive].state.on(:click) { |event| event.defer { selected.set(value); nil } }
        node << item
      end
      node
    end

    def self.tabs(labels : Indexable(Label), pages : Indexable(Entity), selected : Signals::State(Int32),
                  *, style : Style = Style.new) : Entity
      raise ArgumentError.new("Expected matching tab labels and content") unless labels.size == pages.size && !labels.empty?
      wrapper = panel(style)
      row = panel(Style.new(layout: Layout::Style.new(direction: :row)))
      wrapper << row
      labels.each_with_index do |label, index|
        tab = button(label, control_style)
        tab << Selected.new(Signals::Computed(Bool).new { selected.get == index })
        tab << Semantics.new(:tab)
        tab[Interactive].state.on(:click) { |event| event.defer { selected.set(index); nil } }
        row << tab
      end
      scope = Scope.new
      wrapper << Retained.new(scope)
      pages.each { |page| wrapper << page }
      scope.bind(selected) do |index|
        pages.each_with_index { |page, i| page << page[Style].with_display(i == index) }
      end
      wrapper
    end

    def self.collapsible(label : Label, content : Entity, open : Signals::State(Bool),
                         *, style : Style = Style.new) : Entity
      wrapper = panel(style)
      wrapper << checkbox(open, label)
      wrapper << content
      scope = Scope.new
      wrapper << Retained.new(scope)
      scope.bind(open) { |show| content << content[Style].with_display(show) }
      wrapper
    end

    private def self.toggle(state, label, style, switch) : Entity
      node = button(label, style)
      node << Selected.new(state, switch)
      node << Semantics.new(switch ? Role::Switch : Role::Checkbox)
      node[Interactive].state.on(:click) { |event| event.defer { state.set(!state.get); nil } }
      node
    end

    private def self.control_style : Style
      Style.new(layout: Layout::Style.new(height: Layout::Length.points(28), padding: 4_f32))
    end
  end
end
