module Garnet::UI
  struct NumericInput < Garnet::Component
    def initialize(@value : Signals::State(Float32), @buffer : TextBuffer,
                   @minimum : Float32, @maximum : Float32, @step : Float32)
    end

    def commit : Nil
      input = @buffer.text.to_f32?
      store(input && input.finite? ? input : @value.get)
    end

    def adjust(direction : Int32) : Nil
      store(@value.get + direction * @step)
    end

    private def store(value : Float32) : Nil
      bounded = value.nan? ? @minimum : value.clamp(@minimum, @maximum)
      @value.set(bounded)
      @buffer.replace_all(bounded.to_s)
    end
  end

  record MenuAction, label : Label, run : Proc(Nil), enabled : Bool = true

  module Widgets
    def self.number_input(value : Signals::State(Float32), family : Text::FontFamily,
                          *, minimum = -Float32::MAX, maximum = Float32::MAX, step = 1_f32,
                          style : Style = control_style) : Entity
      unless {value.get, minimum, maximum, step}.all?(&.finite?) && minimum <= maximum && step > 0
        raise ArgumentError.new("Expected a finite number and ordered numeric bounds")
      end
      field = TextField.new(value.get.to_s, family)
      control = NumericInput.new(value, field.buffer, minimum, maximum, step)
      control.commit
      entity = text_field(field, style)
      entity << control
      entity << Semantics.new(:spin_button)
      interaction = entity[Interactive].state
      interaction.on(:blur) { |event| event.defer { control.commit } }
      interaction.on(:click) { |event| event.defer { control.commit } unless event.local_position }
      scope = Scope.new
      entity << Retained.new(scope)
      scope.bind(value) { |number| field.buffer.replace_all(number.to_s) unless interaction.focused.get }
      entity
    end

    def self.menu(root : Entity, anchor : Entity, shown : Signals::State(Bool), actions : Indexable(MenuAction),
                  *, width = 160_f32) : Entity
      popup = popover(root, anchor, shown, width, {actions.size, 1}.max * 28_f32, modal: true)
      popup << BoxStyle.new(fill: :popover, radius: 6_f32, border: Border.new(1_f32, :border))
      popup << Semantics.new(:menu)
      actions.each do |entry|
        item = button(entry.label, control_style.with_enabled(entry.enabled))
        item << Foreground.new(:foreground)
        item << Semantics.new(:menu_item)
        item[Interactive].state.on(:click) do |event|
          event.defer do
            shown.set(false)
            entry.run.call
          end
        end
        popup << item
      end
      popup
    end

    def self.dropdown_menu(root : Entity, anchor : Entity, actions : Indexable(MenuAction), *, width = 160_f32) : Entity
      shown = Signals::State(Bool).new(false)
      anchor[Interactive].state.on(:click) { |event| event.defer { shown.set(!shown.get); nil } }
      menu(root, anchor, shown, actions, width: width)
    end

    def self.context_menu(root : Entity, anchor : Entity, actions : Indexable(MenuAction), *, width = 160_f32) : Entity
      shown = Signals::State(Bool).new(false)
      anchor[Interactive].state.on(:context_menu) do |event|
        event.prevent_default
        event.defer { shown.set(true); nil }
      end
      menu(root, anchor, shown, actions, width: width)
    end

    def self.select(root : Entity, values : Indexable(T), labels : Indexable(Label), selected : Signals::State(T),
                    *, width = 160_f32, style : Style = control_style) : Entity forall T
      unless values.size == labels.size && values.size > 0 && values.to_a.uniq.size == values.size
        raise ArgumentError.new("Select requires distinct values and one label per value")
      end
      trigger = button(labels[(values.index(selected.get) || 0)], style)
      trigger << Foreground.new(:foreground)
      trigger << Semantics.new(:combo_box)
      scope = Scope.new
      trigger << Retained.new(scope)
      scope.bind(selected) do |current|
        if index = values.index(current)
          trigger << Caption.new(labels[index])
        end
      end
      actions = values.map_with_index do |value, index|
        MenuAction.new(labels[index], -> { selected.set(value); nil })
      end
      dropdown_menu(root, trigger, actions, width: width)
      trigger
    end

    def self.tooltip(root : Entity, anchor : Entity, text : Label, *, width = 160_f32,
                     height = 28_f32, delay = 350.milliseconds) : Entity
      raise ArgumentError.new("Tooltip delay must be positive") unless delay > Time::Span.zero
      shown = Signals::State(Bool).new(false)
      tooltip = portal(root, popover(anchor, width, height), shown)
      tooltip << BoxStyle.new(fill: :popover, radius: 4_f32)
      tooltip << Semantics.new(:tooltip, text.text)
      tooltip << label(text)
      interaction = anchor[Interactive].state
      state = Signals::Computed(Bool).new { interaction.hovered.get || interaction.focused.get }
      scope = tooltip[Retained].scope
      pending = nil.as(Timer?)
      scope.bind(state) do |active|
        pending.try &.close
        if active
          pending = scope.after(delay) { shown.set(true) }
        else
          shown.set(false)
        end
      end
      tooltip
    end

    def self.toast(root : Entity, text : Label, *, duration = 3.seconds, width = 220_f32, height = 40_f32) : Entity
      shown = Signals::State(Bool).new(true)
      layout = Layout::Style.new(width: Layout::Length.points(width), height: Layout::Length.points(height), absolute: true, padding: 7_f32)
      toast = panel(Style.new(layout: layout))
      toast << NoticeOverlay.new
      toast << BoxStyle.new(fill: :surface, radius: 8_f32, border: Border.new(1_f32, :border))
      toast << Semantics.new(:status, text.text)
      toast << label(text)
      portal(root, toast, shown)
      toast[Retained].scope.after(duration) do
        shown.set(false)
        toast.kill!
        root.delete(toast)
      end
      toast
    end
  end
end
