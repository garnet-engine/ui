module Garnet::UI
  # A number input's bounds; its number is the element's `Amount`.
  struct NumericInput < Garnet::Component
    def initialize(@buffer : TextBuffer, @minimum : Float32, @maximum : Float32, @step : Float32)
    end

    # Parses the field and stores the number (or restores the current one).
    def commit(entity : Entity) : Nil
      input = @buffer.text.to_f32?
      store(entity, input && input.finite? ? input : value(entity))
    end

    def adjust(entity : Entity, direction : Int32) : Nil
      store(entity, value(entity) + direction * @step)
    end

    private def value(entity : Entity) : Float32
      entity[Amount]?.try(&.value) || @minimum
    end

    private def store(entity : Entity, value : Float32) : Nil
      bounded = value.nan? ? @minimum : value.clamp(@minimum, @maximum)
      entity << Amount.new(bounded)
      @buffer.replace_all(bounded.to_s)
    end
  end

  record MenuAction, label : Label, run : Proc(Nil), enabled : Bool = true

  module Widgets
    # A text field holding a number, its `Amount` (*value* initially). Typing
    # commits on blur or Enter; the arrow keys step it. A new `Amount`
    # written from outside shows unless the field is focused.
    def self.number_input(value : Float32, family : Text::FontFamily,
                          *, minimum = -Float32::MAX, maximum = Float32::MAX, step = 1_f32,
                          style : Style = control_style) : Entity
      unless {value, minimum, maximum, step}.all?(&.finite?) && minimum <= maximum && step > 0
        raise ArgumentError.new("Expected a finite number and ordered numeric bounds")
      end
      field = TextField.new(value.to_s, family)
      control = NumericInput.new(field.buffer, minimum, maximum, step)
      entity = text_field(field, style)
      entity << Amount.new(value)
      control.commit(entity)
      entity << control
      entity << Semantics.new(:spin_button)
      interaction = entity[Interactive].state
      interaction.on(:blur) { |event| event.defer { control.commit(entity) } }
      interaction.on(:click) { |event| event.defer { control.commit(entity) } unless event.local_position }
      entity << Bind.apply(-> { entity[Amount]?.try(&.value) || minimum }) do |_, number|
        field.buffer.replace_all(number.to_s) unless interaction.focused? || field.buffer.text == number.to_s
      end
      entity
    end

    # A modal popover of *actions* under *anchor*. Open it with
    # `Shown.new(true)` on the returned popup; choosing an action closes it.
    def self.menu(root : Entity, anchor : Entity, actions : Indexable(MenuAction), *, width = 160_f32) : Entity
      popup = popover(root, anchor, width, {actions.size, 1}.max * 28_f32, modal: true)
      popup << Popover.new
      popup << Semantics.new(:menu)
      actions.each do |entry|
        item = button(entry.label, control_style.with_enabled(entry.enabled))
        item << MenuItem.new
        item << Semantics.new(:menu_item)
        item[Interactive].state.on(:click) do |event|
          event.defer do
            popup << Shown.new(false)
            entry.run.call
          end
        end
        popup << item
      end
      popup
    end

    # A `menu` that clicking *anchor* opens and closes.
    def self.dropdown_menu(root : Entity, anchor : Entity, actions : Indexable(MenuAction), *, width = 160_f32) : Entity
      popup = menu(root, anchor, actions, width: width)
      anchor[Interactive].state.on(:click) do |event|
        event.defer { popup << Shown.new(!(popup[Shown]?.try(&.value) || false)); nil }
      end
      popup
    end

    # A `menu` that a context click on *anchor* opens.
    def self.context_menu(root : Entity, anchor : Entity, actions : Indexable(MenuAction), *, width = 160_f32) : Entity
      popup = menu(root, anchor, actions, width: width)
      anchor[Interactive].state.on(:context_menu) do |event|
        event.prevent_default
        event.defer { popup << Shown.new(true); nil }
      end
      popup
    end

    # A button that opens a menu of *labels*; its `Choice` is the selected
    # index (*selected* initially) and its caption shows that label.
    def self.select(root : Entity, labels : Indexable(Label), *, selected : Int32 = 0,
                    width = 160_f32, style : Style = control_style) : Entity
      raise ArgumentError.new("Select requires at least one label") if labels.empty?
      raise ArgumentError.new("Select index out of range") unless 0 <= selected < labels.size
      trigger = button(labels[selected], style)
      trigger << SelectTrigger.new
      trigger << Semantics.new(:combo_box)
      trigger << Choice.new(selected)
      trigger << Bind.apply(-> { trigger[Choice]?.try(&.value) }) do |node, current|
        current.try { |index| labels[index]?.try { |label| node << Caption.new(label) } }
      end
      actions = labels.map_with_index do |label, index|
        MenuAction.new(label, -> { trigger << Choice.new(index); nil })
      end
      dropdown_menu(root, trigger, actions, width: width)
      trigger
    end

    def self.tooltip(root : Entity, anchor : Entity, text : Label, *, width = 160_f32,
                     height = 28_f32, delay = 350.milliseconds) : Entity
      raise ArgumentError.new("Tooltip delay must be positive") unless delay > Time::Span.zero
      tooltip = portal(root, popover(anchor, width, height))
      tooltip << Shown.new(false)
      tooltip << Tooltip.new
      tooltip << Semantics.new(:tooltip, text.text)
      tooltip << label(text)
      interaction = anchor[Interactive].state
      scope = tooltip[Retained].scope
      pending = nil.as(Timer?)
      active = false
      # Input events start the delay when hover or focus begins, not at the
      # next layout.
      {EventKind::HoverEnter, EventKind::HoverLeave, EventKind::Focus, EventKind::Blur}.each do |kind|
        interaction.on(kind) do |event|
          event.defer do
            now = interaction.hovered? || interaction.focused?
            next if now == active
            active = now
            pending.try &.close
            if now
              pending = scope.after(delay) { tooltip << Shown.new(true) }
            else
              tooltip << Shown.new(false)
            end
          end
        end
      end
      tooltip
    end

    def self.toast(root : Entity, text : Label, *, duration = 3.seconds, width = 220_f32, height = 40_f32) : Entity
      layout = Layout::Style.new(width: Layout::Length.points(width), height: Layout::Length.points(height), absolute: true, padding: 7_f32)
      toast = panel(Style.new(layout: layout))
      toast << NoticeOverlay.new
      toast << Toast.new
      toast << Semantics.new(:status, text.text)
      toast << label(text)
      portal(root, toast)
      toast[Retained].scope.after(duration) do
        toast.kill!
        root.delete(toast)
      end
      toast
    end
  end
end
