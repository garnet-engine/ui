require "garnet-input"
require "./dispatch_trace"

module Garnet::UI
  # A virtual control can reveal a destination while handling directional
  # navigation. The router resolves its stable ID in the next laid-out frame.
  struct FocusReveal < Garnet::Component
    getter reveal : Proc(FocusDirection, String?)

    def initialize(&@reveal : FocusDirection -> String?)
    end
  end

  enum EventKind
    HoverEnter
    HoverLeave
    PointerMove
    PointerDown
    PointerUp
    PointerCancel
    Click
    ContextMenu
    Focus
    Blur
    # Sent to the element a drag starts from (see `Draggable`).
    DragStart
    # Sent to a `Droppable` as a drag it accepts comes over it, moves over
    # it, and leaves it.
    DragEnter
    DragOver
    DragLeave
    # Sent to the `Droppable` a drag is released over, or that files from
    # the OS are dropped on (`Router#drop_files`).
    Drop
    # Sent to the drag's source when it ends; `Event#dropped?` says whether
    # it was dropped on a target.
    DragEnd
  end
  enum CursorShape
    Arrow
    Hand
    Text
    Crosshair
    ResizeHorizontal
    ResizeVertical
    Move
    Forbidden
  end

  struct CursorHint < Garnet::Component
    getter hover : CursorShape?, drag : CursorShape?

    def initialize(@hover = nil, @drag = nil)
    end
  end

  enum TouchPhase
    Begin
    Move
    End
    Cancel
  end

  enum FocusDirection
    Left
    Right
    Up
    Down
  end
  enum Phase
    Capture
    Target
    Bubble
  end

  # Represents one routed UI event during capture, target, or bubble dispatch.
  #
  # The target remains fixed while `#current_target` changes through the route.
  # Use `#defer` for follow-up work that must run after dispatch, and
  # `#world` to reach the game:
  #
  # ```
  # button[UI::Interactive].state.on(:click) { |event| event.world.emit(Restart.new) }
  # ```
  #
  # Pointer events carry the device in `#pointer` (`Garnet::Input::PointerInfo`):
  # its type (mouse, pen, touch or eraser), `#pressure` from 0 to 1, pen
  # `#tilt_x`/`#tilt_y` in degrees and `#in_range?`, so a brush widget can
  # read pen pressure from the same `PointerMove` events it already handles.
  #
  # Every event also carries the keyboard `#modifiers` held at the time,
  # with `#shift?`, `#control?`, `#alt?`, `#super?` and the platform's
  # command modifier `#primary?` (⌘ on macOS, Ctrl elsewhere), so a
  # shift-click or an Alt-drag needs no host bookkeeping:
  #
  # ```
  # canvas[UI::Interactive].state.on(:pointer_down) { |event| select(event.local_position, add: event.shift?) }
  # ```
  class Event
    include ModifierState

    getter kind : EventKind, target : Entity, x : Float32, y : Float32
    getter pointer_id : UInt64?
    # The mouse button a pointer event is about: the one pressed or
    # released, or for a move or cancel, the held button whose capture
    # routed it (`Left`, the primary button, for plain movement). Listeners
    # get pointer events of other buttons only when they ask (see
    # `Interaction#on`).
    getter button : Garnet::Input::MouseButton
    # The pointing device behind this event, as of the latest pointer input.
    getter pointer : Garnet::Input::PointerInfo
    # The keyboard modifiers held when the event was routed (`Router#modifiers`).
    getter modifiers : Garnet::Input::Modifiers
    getter local_position : Tuple(Float32, Float32)?
    getter target_width : Float32
    property current_target : Entity
    property phase : Phase = Phase::Target
    getter? stopped = false
    getter? immediate_stopped = false
    getter? default_prevented = false
    # What a drag event carries (see `Draggable` and `Droppable`).
    getter payload : DragPayload?
    # For `DragEnd`: whether the drag was dropped on a target.
    getter? dropped = false
    @active = true

    def initialize(@kind, @target, @x, @y, @deferred : Array(Proc(Nil)), @pointer_id = nil,
                   @local_position = nil, @target_width = 0_f32, @world : World? = nil,
                   @pointer : Garnet::Input::PointerInfo = Garnet::Input::PointerInfo::MOUSE,
                   @modifiers : Garnet::Input::Modifiers = Garnet::Input::Modifiers::None,
                   @button : Garnet::Input::MouseButton = Garnet::Input::MouseButton::Left,
                   @payload : DragPayload? = nil, @dropped : Bool = false)
      @current_target = target
    end

    # Whether the event is about the primary (left) mouse button.
    def primary_button? : Bool
      @button.left?
    end

    # Pressure from 0 to 1 (a mouse reads 1 while its button is held).
    def pressure : Float32
      @pointer.pressure
    end

    # Pen tilt in degrees (see `Garnet::Input::PointerInfo`).
    def tilt_x : Float32
      @pointer.tilt_x
    end

    # :ditto:
    def tilt_y : Float32
      @pointer.tilt_y
    end

    # The kind of pointing device.
    def pointer_type : Garnet::Input::PointerType
      @pointer.type
    end

    # Reports whether a pen is near the surface (always true otherwise).
    def in_range? : Bool
      @pointer.in_range
    end

    # The world the UI runs in: the router's (`UI::Plugin` sets it) or else
    # the target entity's. Raises `UI::Error` for a detached UI routed
    # without one.
    def world : World
      world? || raise Error.new("This UI event has no World; run the UI with UI::Plugin or set Router#world")
    end

    # The world the UI runs in, or `nil`. See `#world`.
    def world? : World?
      @world || @target.world
    end

    # Stops traversal to further targets after listeners on the current target finish.
    def stop_propagation
      raise Error.new("Event dispatch has ended") unless @active
      @stopped = true
    end

    # Suppresses the router's default action for this dispatch when one exists.
    def prevent_default
      raise Error.new("Event dispatch has ended") unless @active
      @default_prevented = true
    end

    # Stops further listeners and traversal for this dispatch.
    def stop_immediate_propagation
      stop_propagation
      @immediate_stopped = true
    end

    # Queues the block to run after the router finishes dispatching input.
    def defer(&block : -> Nil)
      raise Error.new("Event dispatch has ended") unless @active
      @deferred << block
    end

    protected def finish
      @active = false
    end
  end

  # Holds a registered event listener until it is closed or its interaction closes.
  class Subscription
    getter kind : EventKind
    getter? capture : Bool
    # The mouse button whose pointer events reach the listener; nil for every button.
    getter button : Garnet::Input::MouseButton?
    @callback : Proc(Event, Nil)?

    def initialize(@kind, @capture, @callback, @button : Garnet::Input::MouseButton? = Garnet::Input::MouseButton::Left)
    end

    # Whether *event* is one this listener takes: its kind and, for pointer
    # down, up, move and cancel, its button.
    def accepts?(event : Event) : Bool
      return false unless event.kind == @kind
      case @kind
      when .pointer_down?, .pointer_up?, .pointer_move?, .pointer_cancel?
        button = @button
        button.nil? || button == event.button
      else
        true
      end
    end

    # Reports whether a callback is still attached.
    def active? : Bool
      !@callback.nil?
    end

    # Detaches the callback so subsequent dispatches skip it. Repeated calls
    # have no effect.
    def close : Nil
      @callback = nil
    end

    # Reports whether `#close` has run.
    def closed? : Bool
      @callback.nil?
    end

    # Older name for `#close`.
    @[Deprecated("Use `#close`")]
    def cancel : Nil
      close
    end

    protected def call(event : Event)
      @callback.try(&.call(event))
    end
  end

  # Holds a node's pointer and keyboard state and event listeners.
  #
  # The router writes `#hovered?`, `#pressed?` and `#focused?`; `#revision`
  # increments whenever one of them changes. `StateSystem` mirrors them into
  # the `Hovered`, `Pressed` and `Focused` components each frame, which is
  # what stylesheets and systems read.
  class Interaction
    getter? hovered = false
    getter? pressed = false
    getter? focused = false
    # Increments whenever `#hovered?`, `#pressed?` or `#focused?` changes.
    getter revision = 0_u64
    getter? focusable : Bool
    getter? closed = false
    @listeners = [] of Subscription

    def initialize(@focusable = true)
    end

    # Emits *event* into the UI's world (`Event#world`) on every click, and
    # returns the listener's handle.
    #
    # ```
    # restart[UI::Interactive].state.on_click_emit(Restart.new)
    # ```
    def on_click_emit(event : T) : Subscription forall T
      on(EventKind::Click) { |click| click.world.emit(event) }
    end

    # Registers a listener for events of *kind* and returns its handle; close
    # the handle to detach the listener.
    #
    # With *capture*, the listener participates in the capture phase. The default
    # participates at the target or during bubbling.
    #
    # Pointer down, up, move and cancel events reach the listener only for
    # *button*, the primary (left) one unless given; pass nil for every
    # button and read `Event#button`:
    #
    # ```
    # view.on(:pointer_down, button: nil) { |event| start_drag(event.button, event.local_position) }
    # ```
    def on(kind : EventKind, capture = false, *, button : Garnet::Input::MouseButton? = Garnet::Input::MouseButton::Left,
           &block : Event -> Nil) : Subscription
      raise ClosedError.new("Interaction is closed") if closed?
      subscription = Subscription.new(kind, capture, block, button)
      @listeners.reject! { |listener| !listener.active? }
      @listeners << subscription
      subscription
    end

    protected def listeners : Array(Subscription)
      @listeners.dup
    end

    # Sets whether the pointer is over the node or one of its descendants.
    def hovered=(value : Bool) : Bool
      @revision &+= 1 unless value == @hovered
      @hovered = value
    end

    # Sets whether a press that began on the node is held.
    def pressed=(value : Bool) : Bool
      @revision &+= 1 unless value == @pressed
      @pressed = value
    end

    # Sets whether the node has keyboard focus.
    def focused=(value : Bool) : Bool
      @revision &+= 1 unless value == @focused
      @focused = value
    end

    protected def reset
      self.hovered = false
      self.pressed = false
      self.focused = false
    end

    # Cancels registered callbacks and resets pointer and focus state.
    def close
      return if closed?
      @closed = true
      @listeners.each(&.close)
      @listeners.clear
      reset
    end
  end

  # Routes pointer, touch, keyboard, and focus events against the presented UI frame.
  #
  # Present the frame that is currently visible. Pass pointer coordinates in that
  # frame's layout units. Route host input on the UI owner and use `Event#defer`
  # to schedule operations that would otherwise reenter the router.
  class Router
    # Attach a bounded trace when inspecting routed UI input.
    property trace : DispatchTrace?
    @frame : Frame?
    @hover = [] of Entity
    @pressed : Region?
    # The region each held non-primary mouse button pressed, which gets
    # that button's moves, release and cancel (pointer capture).
    @captures = {} of Garnet::Input::MouseButton => Region
    @focused : Region?
    @focused_ids = [] of String
    @reveal_id : String?
    @modal_history = [] of Tuple(Entity, Entity?, Array(String))
    @known = Set(Interaction).new
    @x = 0_f32
    @y = 0_f32
    @pointer_known = false
    @pointer = Garnet::Input::PointerInfo::MOUSE
    @touch_id : UInt64?
    @closed = false
    @dispatching = false
    @deferred = [] of Proc(Nil)
    # A press on a `Draggable` that may turn into a drag: where it began.
    @drag_origin : Tuple(Float32, Float32)?
    # The drag in progress, and the drop target region under it.
    @drag : DragSession?
    @drop_region : Region?

    # How far, in layout units, a press on a `Draggable` must move to start a drag.
    DRAG_THRESHOLD = 4_f32

    # The world that handlers reach through `Event#world`. `UI::Plugin` sets it.
    property world : World? = nil

    # The keyboard modifiers currently held. Hosts update it as key and
    # pointer input arrives (`UI::Plugin` and `UI::GLFWInput` do), and every
    # routed `Event` and `Wheel` carries the value current at the time.
    property modifiers : Garnet::Input::Modifiers = Garnet::Input::Modifiers::None

    # Increments on every routed pointer, wheel, key, text, or drop event.
    getter input_revision : UInt64 = 0_u64

    # A host may reuse a static frame while this key and its other inputs are
    # unchanged. A focused native field has a steady caret. Selection and IME
    # preedit can change without a text revision or an input event. Custom
    # editors control their own drawing, so return nil while one accepts text.
    def idle_input_key : UInt64?
      target = @focused
      return @input_revision unless target && valid?(target)
      entity = target.entity
      return if entity[TextInputHost]? || entity[KeyInputHost]?.try(&.handler.accepts_text?)
      if buffer = target.text_field.try(&.field.buffer)
        {@input_revision, entity.object_id, buffer.object_id, buffer.revision,
         buffer.anchor, buffer.cursor, buffer.composition}.hash
      else
        {@input_revision, entity.object_id}.hash
      end
    end

    def initialize(@on_error : Proc(Exception, Nil)? = nil)
    end

    # The drag in progress, if any (see `Draggable`): hosts draw its label
    # beside the pointer, and a target can read where it is.
    def drag : DragSession?
      @drag
    end

    # Resolves the active drag or hover cursor hint, defaulting to `CursorShape::Arrow`.
    def cursor : CursorShape
      if drag = @drag
        return drag.target ? CursorShape::Hand : CursorShape::Forbidden
      end
      if pressed = @pressed
        pressed.path.reverse_each do |entity|
          if shape = entity[CursorHint]?.try(&.drag)
            return shape
          end
        end
      end
      @hover.reverse_each do |entity|
        if shape = entity[CursorHint]?.try(&.hover)
          return shape
        end
      end
      CursorShape::Arrow
    end

    # Reports whether a valid editable control currently has focus: a text
    # field, a `TextInputHost`, or a `KeyInputHost` whose handler
    # `KeyInputHandler#accepts_text?` right now.
    def editing_text? : Bool
      !!@focused.try do |target|
        valid?(target) && (text_target?(target.entity) || target.entity[KeyInputHost]?.try(&.handler.accepts_text?))
      end
    end

    # Returns the screen-space caret rectangle (or focused control bounds when
    # no caret geometry is available) for positioning an OS IME candidate window,
    # or `nil` when no editable control has focus.
    def text_input_rect : Layout::Rect?
      return unless editing_text?
      target = @focused || return
      if caret = target.text_field.try(&.caret_rect)
        top_left = target.matrix.transform(caret.x, caret.y)
        bottom_right = target.matrix.transform(caret.x + caret.width, caret.y + caret.height)
        left, right = {top_left[0], bottom_right[0]}.minmax
        top, bottom = {top_left[1], bottom_right[1]}.minmax
        Layout::Rect.new(left, top, {right - left, 1_f32}.max, {bottom - top, 1_f32}.max)
      else
        target.bounds
      end
    end

    # Reports whether keys go to a `KeyInputHandler` first: the focused node
    # or one of its ancestors has a `KeyInputHost`, and the focused node is
    # not a text field. Hosts call `#key` then (see `#key`).
    def key_focused? : Bool
      !key_handlers.empty?
    end

    # Hands *stroke* to the focused `KeyInputHandler`s, innermost first, and
    # reports whether one claimed it. Unclaimed keys are the host's to route
    # on: to focus traversal, activation and escape, and then to application
    # shortcuts or gameplay. Nothing is claimed while a text field has focus;
    # text fields take keys through `#text_command`.
    def key(stroke : KeyStroke) : Bool
      handled = false
      process do
        prune
        key_handlers.each do |handler|
          if handler.handle_key(stroke)
            handled = true
            break
          end
        end
      end
      handled
    end

    # Pastes *value* into the focused text field or `KeyInputHandler`
    # (`KeyInputHandler#paste_text`) and reports whether it was taken.
    def paste_text(value : String) : Bool
      return text_input(value) if editing_text? && !@focused.try(&.entity[KeyInputHost]?)
      handled = false
      process do
        prune
        key_handlers.each do |handler|
          if handler.paste_text(value)
            handled = true
            break
          end
        end
      end
      handled
    end

    # Programmatically focuses *entity* when it is present and focusable in the current frame.
    def focus_entity(entity : Entity) : Bool
      focused_ok = false
      process do
        prune
        if frame = @frame
          if target = frame.entries.find { |region| region.entity.same?(entity) && frame.valid?(region) && region.interaction.not_nil!.focusable? }
            frame.reveal_focus(target)
            focus(target)
            focused_ok = true
          end
        end
      end
      focused_ok
    end

    # Programmatically focuses the focusable element with `FocusId` *id* in the current frame.
    def focus_by_id(id : String) : Bool
      focused_ok = false
      process do
        prune
        if (frame = @frame) && (target = region_for_focus_id(frame, id))
          frame.reveal_focus(target)
          focus(target)
          focused_ok = true
        end
      end
      focused_ok
    end

    # Reports whether a valid control currently has keyboard focus.
    def focused? : Bool
      !!@focused.try { |target| valid?(target) }
    end

    # Returns the nearest `FocusId` of the currently focused element, if any.
    def focused_id : String?
      return unless focused?
      focus_id_for(@focused)
    end

    # Reports whether text editing or an active modal claims keyboard input.
    def captures_keyboard? : Bool
      editing_text? || modal?
    end

    # Reports whether the presented frame has an open modal (`Modal`).
    def modal? : Bool
      !!@frame.try(&.modal)
    end

    # Installs *frame* for hit testing and reconciles focus, modality, and removed interactions.
    def present(frame : Frame)
      return if frame.same?(@frame)
      process(input: false) do
        interactions = Set(Interaction).new(initial_capacity: frame.interactive_regions.size)
        frame.interactive_regions.each do |region|
          region.interaction.try { |state| interactions << state }
        end
        @known.each { |state| state.close unless interactions.includes?(state) }
        @known = interactions
        previous_modal = @frame.try(&.modal)
        next_modal = frame.modal
        previous_focus = @focused.try(&.entity)
        live_focus_ids = focus_ids_for(@focused)
        prev_focus_ids = live_focus_ids.empty? ? @focused_ids.dup : live_focus_ids
        restore = nil.as(Entity?)
        restore_focus_ids = [] of String
        unless previous_modal.same?(next_modal)
          if next_modal && !@modal_history.any? { |entry| entry[0].same?(next_modal) }
            @modal_history << {next_modal, @focused.try(&.entity), prev_focus_ids}
          else
            until @modal_history.empty? || @modal_history.last[0].same?(next_modal)
              entry = @modal_history.pop
              restore = entry[1]
              restore_focus_ids = entry[2]
            end
          end
        end
        @frame = frame
        @focused = updated_region(frame, @focused)
        @pressed = updated_region(frame, @pressed)
        @captures.each { |button, region| @captures[button] = updated_region(frame, region) || region }
        prune
        if restore || !restore_focus_ids.empty?
          target = restore.try { |ent| frame.region_for(ent).try { |region| region if frame.valid?(region) } } ||
                   region_for_any_focus_id(frame, restore_focus_ids)
          focus(target) if target
        elsif next_modal && !previous_modal.same?(next_modal)
          target = frame.eligible_interactive_regions.find { |region| frame.valid?(region) && region.interaction.not_nil!.focusable? }
          focus(target) if target
        elsif @focused.nil? && !prev_focus_ids.empty?
          if rebuilt = region_for_any_focus_id(frame, prev_focus_ids)
            @focused = rebuilt
            @focused_ids = focus_ids_for(rebuilt)
            rebuilt.interaction.not_nil!.focused = true
          else
            @focused_ids.clear
          end
        elsif @focused.nil?
          @focused_ids.clear
        else
          @focused_ids = focus_ids_for(@focused)
        end
        if id = @reveal_id
          @reveal_id = nil
          region_for_focus_id(frame, id).try { |target| focus(target) }
        end
        requested = frame.eligible_interactive_regions.find do |region|
          region.entity[RequestFocus]? && frame.valid?(region) && region.interaction.not_nil!.focusable?
        end
        if requested
          requested.entity.delete(RequestFocus)
          focus(requested)
        end
        # Resolve modal, rebuilt and explicitly requested focus first. Only
        # reveal the final target, never pin it while the user scrolls.
        if (current = @focused) && (requested || !current.entity.same?(previous_focus))
          frame.reveal_focus(current)
        end
        update_hover if @pointer_known
      end
    end

    # The pointing device of the latest pointer input (see `Event#pointer`).
    getter pointer : Garnet::Input::PointerInfo

    # Updates the pointer position and dispatches movement and hover
    # transitions. *pointer* carries pen pressure and tilt; events keep the
    # last one given.
    def move(x : Float32, y : Float32, pointer : Garnet::Input::PointerInfo? = nil)
      raise ArgumentError.new("Pointer coordinates must be finite") unless x.finite? && y.finite?
      @pointer = pointer if pointer
      process do
        @x, @y = x, y
        @pointer_known = true
        prune
        hovered = update_hover
        start_drag if @drag_origin && !@drag
        if @drag
          update_drag
          next
        end
        if target = @pressed || (@captures.empty? ? hovered : nil)
          emit(EventKind::PointerMove, target)
          if @pressed && valid?(target) && (point = target.local(x, y))
            target.text_field.try &.select(point[0], point[1], extend_selection: true)
          end
        end
        @captures.to_a.each do |button, region|
          emit(EventKind::PointerMove, region, button: button) if valid?(region)
        end
      end
    end

    # Presses *button* at the last pointer position and starts pointer
    # capture when allowed.
    #
    # The primary (left) button focuses, presses and clicks. Another button
    # captures the target it pressed until its `#up`, which gets its moves
    # and release (listeners opt in with `Interaction#on`'s *button*). The
    # right button then opens a context menu (`EventKind::ContextMenu`)
    # unless a pointer-down listener prevents the default, as a right-drag
    # camera does; the drag keeps its capture either way.
    def down(pointer : Garnet::Input::PointerInfo? = nil, button : Garnet::Input::MouseButton = Garnet::Input::MouseButton::Left)
      @pointer = pointer if pointer
      return secondary_down(button) unless button.left?
      process do
        prune
        if @pointer_known && (overlay = @frame.try(&.dismissible)) &&
           !overlay.contains?(@x, @y) && (dismiss = overlay.entity[Dismissible]?) && dismiss.outside?
          @deferred << -> { dismiss.dismiss }
          next
        end
        if target = @pointer_known ? @frame.try(&.hit(@x, @y)) : nil
          @pressed.try { |old| old.interaction.not_nil!.pressed = false }
          @pressed = target
          target.interaction.not_nil!.pressed = true
          @drag_origin = target.path.any?(&.[Draggable]?) ? {@x, @y} : nil
          event = emit(EventKind::PointerDown, target)
          if event.default_prevented?
            @drag_origin = nil
            target.interaction.not_nil!.pressed = false
            @pressed = nil
          elsif valid?(target) && target.interaction.not_nil!.focusable?
            focus(target)
            if valid?(target) && (point = target.local(@x, @y))
              target.text_field.try &.select(point[0], point[1])
            end
          end
        end
      end
    end

    # Returns the vertical distance consumed by nested scroll views or custom wheel handlers.
    def wheel(x : Float32, y : Float32, delta_y : Float32, delta_x : Float32 = 0_f32) : Float32
      unless x.finite? && y.finite? && delta_y.finite? && delta_x.finite?
        raise ArgumentError.new("Wheel coordinates and delta must be finite")
      end
      remaining = delta_y
      remaining_x = delta_x
      consumed = 0_f32
      process do
        if frame = @frame
          frame.scroll_path(x, y).reverse_each do |entity|
            break if remaining == 0 && remaining_x == 0
            if custom = entity[WheelHandler]?
              cx, cy = custom.call(Wheel.new(x, y, remaining_x, remaining, @modifiers))
              remaining_x -= cx
              remaining -= cy
              consumed += cy
              next
            end
            next if remaining == 0
            next unless scroll = entity[Scroll]?
            from = scroll.position.offset.clamp(0_f32, frame.scroll_limit(entity))
            to = (from.to_f64 + remaining).clamp(0.0, frame.scroll_limit(entity).to_f64).to_f32
            scroll.position.offset = to
            remaining -= to - from
            consumed += to - from
          end
        end
      end
      consumed
    end

    # Releases *button*. The primary button's release emits a click when the
    # same eligible target is under the pointer; another button's goes to
    # the target it pressed.
    def up(pointer : Garnet::Input::PointerInfo? = nil, button : Garnet::Input::MouseButton = Garnet::Input::MouseButton::Left)
      @pointer = pointer if pointer
      return secondary_up(button) unless button.left?
      process do
        prune
        @drag_origin = nil
        if @drag
          finish_drag(true)
          next
        end
        pressed = @pressed
        @pressed = nil
        pressed.try { |region| region.interaction.not_nil!.pressed = false }
        hit = @pointer_known ? @frame.try(&.hit(@x, @y)) : nil
        if target = pressed || hit
          event = emit(EventKind::PointerUp, target)
          if pressed && hit && pressed.entity.same?(hit.entity) && valid?(pressed) && !event.default_prevented?
            emit(EventKind::Click, hit)
          end
        end
      end
    end

    # Whether *button*, a non-primary mouse button, is held over a target
    # that captured it.
    def captured?(button : Garnet::Input::MouseButton) : Bool
      @captures.has_key?(button)
    end

    private def secondary_down(button : Garnet::Input::MouseButton) : Nil
      process do
        prune
        if @pointer_known && (overlay = @frame.try(&.dismissible)) &&
           !overlay.contains?(@x, @y) && (dismiss = overlay.entity[Dismissible]?) && dismiss.outside?
          @deferred << -> { dismiss.dismiss }
          next
        end
        target = @pointer_known ? @frame.try(&.hit(@x, @y)) : nil
        next unless target
        @captures[button]?.try { |old| emit(EventKind::PointerCancel, old, button: button) if valid?(old) }
        @captures[button] = target
        event = emit(EventKind::PointerDown, target, button: button)
        if button.right? && valid?(target) && !event.default_prevented?
          emit(EventKind::ContextMenu, target, pointer_id: nil)
        end
      end
    end

    private def secondary_up(button : Garnet::Input::MouseButton) : Nil
      process do
        prune
        if target = @captures.delete(button)
          emit(EventKind::PointerUp, target, button: button) if valid?(target)
        end
      end
    end

    # Routes a touch update for host pointer *id*, accepting one touch at a time.
    #
    # Returns `false` if another touch owns capture or the phase has no matching begin.
    #
    # *pointer* tells a finger from a stylus and carries its force and tilt;
    # it defaults to a plain touch.
    def touch(id : UInt64, phase : TouchPhase, x : Float32, y : Float32,
              pointer : Garnet::Input::PointerInfo = Garnet::Input::PointerInfo::TOUCH) : Bool
      raise ArgumentError.new("Touch coordinates must be finite") unless x.finite? && y.finite?
      if phase.begin?
        return false if @touch_id
        @touch_id = id
        begin
          move(x, y, pointer)
          down
        rescue ex
          @touch_id = nil
          raise ex
        end
      else
        return false unless @touch_id == id
        @pointer = pointer
        if phase.move?
          move(x, y)
        else
          begin
            if phase.cancel?
              process do
                @x, @y = x, y
                cancel_pressed
              end
            else
              move(x, y)
              up
            end
          ensure
            @touch_id = nil
            clear_hover
          end
        end
      end
      true
    end

    # Moves focus through eligible nodes in frame order, wrapping at either
    # end. Returns whether there was a focusable node.
    def tab(reverse = false) : Bool
      found = false
      process do
        prune
        if (target = @focused) && (host = target.entity[TextInputHost]?)
          if host.handler.handle_tab(reverse)
            found = true
            next
          end
        elsif (target = @focused) && (palette = target.entity[CommandPaletteControl]?)
          palette.move(reverse ? -1 : 1, wrap: true)
          found = true
          next
        end
        if frame = @frame
          candidates = frame.entries.select do |region|
            frame.valid?(region) && region.interaction.not_nil!.focusable?
          end
          unless candidates.empty?
            found = true
            index = @focused.try { |old| candidates.index { |region| region.entity.same?(old.entity) } }
            next_index = index ? (index + (reverse ? -1 : 1)) % candidates.size : (reverse ? candidates.size - 1 : 0)
            target = candidates[next_index]
            frame.reveal_focus(target)
            focus(target)
          end
        end
      end
      found
    end

    # Commits *value* to the focused editable field when one is active.
    def text_input(value : String) : Bool
      handled = false
      process do
        prune
        if target = @focused
          if host = target.entity[TextInputHost]?
            handled = host.handler.insert_text(value)
          elsif field = target.entity[Editable]?.try(&.field)
            field.buffer.commit(value)
            handled = true
          elsif (keys = target.entity[KeyInputHost]?) && keys.handler.accepts_text?
            handled = keys.handler.insert_text(value)
          end
        end
      end
      handled
    end

    # Tries to move focus spatially in *direction* and reports whether it changed.
    def navigate(direction : FocusDirection) : Bool
      changed = false
      process do
        prune
        if (direction.left? || direction.right?) && (branch = @focused.try { |region| region.entity[TreeBranch]? })
          branch.open(direction.right?)
          changed = true
          next
        end
        if (direction.up? || direction.down?) && (focused = @focused) && (palette = focused.entity[CommandPaletteControl]?)
          palette.move(direction.up? ? -1 : 1, wrap: true)
          changed = true
          next
        end
        if (direction.up? || direction.down?) && (focused = @focused) && (numeric = focused.entity[NumericInput]?)
          numeric.adjust(focused.entity, direction.up? ? 1 : -1)
          changed = true
          next
        end
        if divider = @focused.try { |region| region.entity[SplitDivider]? }
          if divider.vertical? ? (direction.up? || direction.down?) : (direction.left? || direction.right?)
            divider.adjust(direction.left? || direction.up? ? -1 : 1)
            changed = true
            next
          end
        end
        if (direction.left? || direction.right?) && (focused = @focused) && (range = focused.entity[RangeControl]?)
          decrease = direction.left? != focused.entity[Box].writing_direction.rtl?
          range.adjust(focused.entity, decrease ? -1 : 1)
          changed = true
          next
        end
        if frame = @frame
          if (links = @focused.try { |region| region.entity[FocusNeighbors]? }) &&
             (id = links.targets[direction.to_s.downcase]?) &&
             (neighbor = region_for_focus_id(frame, id)) && frame.visible_bounds(neighbor)
            focus(neighbor)
            changed = true
            next
          end
          if reveal = @focused.try { |region| region.entity[FocusReveal]? }
            if id = reveal.reveal.call(direction)
              @reveal_id = id
              changed = true
              next
            end
          end
          candidates = frame.entries.select { |region| frame.valid?(region) && region.interaction.not_nil!.focusable? && frame.visible_bounds(region) }
          target = if focused = @focused
                     center_x, center_y = focused.center
                     best = Float64::INFINITY
                     chosen = nil.as(Region?)
                     candidates.each do |candidate|
                       x, y = candidate.center
                       dx, dy = x - center_x, y - center_y
                       forward, across = case direction
                                         in .left?  then {-dx, dy}
                                         in .right? then {dx, dy}
                                         in .up?    then {-dy, dx}
                                         in .down?  then {dy, dx}
                                         end
                       next if forward <= 0
                       score = forward.to_f64 + across.to_f64 ** 2 / forward
                       if score < best
                         best = score
                         chosen = candidate
                       end
                     end
                     chosen
                   else
                     candidates.first?
                   end
          if target
            focus(target)
            changed = true
          end
        end
      end
      changed
    end

    # Updates the focused field's composition preview, or cancels it for `nil`.
    def text_preedit(value : String?) : Bool
      edit_text { |buffer| value ? buffer.preedit(value) : buffer.cancel_composition }
    end

    def text_command(command : TextCommand, extend_selection = false) : Bool
      handled = false
      process do
        prune
        if target = @focused
          if host = target.entity[TextInputHost]?
            handled = host.handler.handle_command(command, extend_selection)
          elsif field = target.entity[Editable]?.try(&.field)
            if (palette = target.entity[CommandPaletteControl]?) && handle_palette_command(palette, command)
              handled = true
              next
            end
            buffer = field.buffer
            if command.newline? && !extend_selection && (submit = target.entity[SubmitOnEnter]?)
              @deferred << submit.callback unless buffer.composition
              handled = true
            elsif buffer.multiline? || !(command.up? || command.down? || command.newline?)
              buffer.command(command, extend_selection: extend_selection)
              handled = true
            end
          end
        end
      end
      handled
    end

    def copy_text(&write : String ->) : Bool
      handled = false
      process do
        prune
        if target = @focused
          if host = target.entity[TextInputHost]?
            handled = host.handler.copy_selection(&write)
          elsif field = target.entity[Editable]?.try(&.field)
            if value = field.buffer.selected_text
              write.call(value)
            end
            handled = true
          else
            handled = key_handlers.any? { |handler| handler.copy_selection { |value| write.call(value) } }
          end
        end
      end
      handled
    end

    def cut_text(&write : String ->) : Bool
      handled = false
      process do
        prune
        if target = @focused
          if host = target.entity[TextInputHost]?
            handled = host.handler.cut_selection(&write)
          elsif field = target.entity[Editable]?.try(&.field)
            field.buffer.cut(&write)
            handled = true
          else
            handled = key_handlers.any? { |handler| handler.cut_selection { |value| write.call(value) } }
          end
        end
      end
      handled
    end

    # Dispatches a context menu request at focus or at the pointer position.
    #
    # Returns whether a handler prevented the default action.
    def context_menu(keyboard = false) : Bool
      handled = false
      process do
        prune
        target = keyboard ? @focused : @frame.try(&.hit(@x, @y))
        if target
          handled = emit(EventKind::ContextMenu, target, pointer_id: nil).default_prevented?
        end
      end
      handled
    end

    # Dismisses an active dismissible overlay or cancels a press, reporting whether it acted.
    def escape : Bool
      handled = false
      process do
        if (target = @focused) && (host = target.entity[TextInputHost]?) && host.handler.handle_escape
          handled = true
        elsif dismiss = @frame.try(&.dismissible).try { |region| region.entity[Dismissible]? }
          @deferred << -> { dismiss.dismiss }
          handled = true
        elsif @drag || @pressed || !@captures.empty?
          cancel_pressed
          handled = true
        end
      end
      handled
    end

    # Sends a keyboard-style click to the currently focused node.
    def activate : Bool
      handled = false
      process do
        prune
        if target = @focused
          handled = true
          if palette = target.entity[CommandPaletteControl]?
            @deferred << -> { palette.activate; nil }
          else
            emit(EventKind::Click, target, pointer_id: nil, pointer_position: false)
          end
        end
      end
      handled
    end

    private def handle_palette_command(palette : CommandPaletteControl, command : TextCommand) : Bool
      case command
      when .up?        then palette.move(-1, wrap: true); true
      when .down?      then palette.move(1, wrap: true); true
      when .page_up?   then palette.move(-8, wrap: false); true
      when .page_down? then palette.move(8, wrap: false); true
      when .newline?
        @deferred << -> { palette.activate; nil }
        true
      else
        false
      end
    end

    # Sends a click to a visible semantic node *entity* and reports whether it dispatched.
    def activate(entity : Entity) : Bool
      handled = false
      process do
        prune
        if frame = @frame
          target = frame.entries.find { |region| region.entity.same?(entity) && frame.valid?(region) }
          if target && entity[Semantics]?
            emit(EventKind::Click, target, pointer_id: nil, pointer_position: false)
            handled = true
          end
        end
      end
      handled
    end

    # Clears focus, capture, and hover after the host loses input focus.
    def blur
      process do
        cancel_pressed
        focus(nil)
        @touch_id = nil
        clear_hover
      end
    end

    # Releases the presented frame and closes known interactions.
    def close
      return if @closed
      blur
      @known.each &.close
      @known.clear
      @modal_history.clear
      @frame = nil
      @closed = true
    end

    # Reports whether `#close` has run.
    def closed? : Bool
      @closed
    end

    private def process(input : Bool = true, &)
      raise ClosedError.new("Router is closed") if @closed
      raise Error.new("Input dispatch is not reentrant; use Event#defer") if @dispatching
      @input_revision &+= 1 if input
      @dispatching = true
      begin
        yield
      rescue error
        @deferred.clear
        report(error)
      ensure
        @dispatching = false
      end
      work = @deferred.dup
      @deferred.clear
      work.each do |callback|
        begin
          callback.call
        rescue error
          report(error)
        end
      end
      prune
    end

    private def report(error : Exception) : Nil
      handler = @on_error || raise error
      handler.call(error)
    end

    private def valid?(region : Region) : Bool
      @frame.try(&.valid?(region)) || false
    end

    private def text_target?(entity : Entity) : Bool
      !!(entity[Editable]? || entity[TextInputHost]?)
    end

    # The `KeyInputHandler`s along the focused path, innermost first; none
    # while a text field has focus.
    private def focus_ids_for(region : Region?) : Array(String)
      ids = [] of String
      return ids unless region
      region.raw_path.reverse_each do |entity|
        next if entity.dead?
        if fid = entity[FocusId]?
          ids << fid.id
        end
      end
      ids
    end

    private def focus_id_for(region : Region?) : String?
      focus_ids_for(region).first?
    end

    private def region_for_focus_id(frame : Frame, id : String) : Region?
      frame.eligible_interactive_regions.find do |region|
        !region.entity.dead? &&
          region.entity[FocusId]?.try(&.id) == id &&
          frame.valid?(region) &&
          region.interaction.not_nil!.focusable?
      end
    end

    private def region_for_any_focus_id(frame : Frame, ids : Array(String)) : Region?
      ids.each do |id|
        if region = region_for_focus_id(frame, id)
          return region
        end
      end
      nil
    end

    private def key_handlers : Array(KeyInputHandler)
      handlers = [] of KeyInputHandler
      target = @focused || return handlers
      return handlers if !valid?(target) || text_target?(target.entity)
      target.path.reverse_each { |entity| entity[KeyInputHost]?.try { |host| handlers << host.handler } }
      handlers
    end

    private def updated_region(frame : Frame, previous : Region?) : Region?
      return unless previous
      if region = frame.region_for(previous.entity)
        if region.interaction.same?(previous.interaction) &&
           region.text_field.try(&.field).same?(previous.text_field.try(&.field))
          return region
        end
      end
      previous
    end

    private def cancel_pressed : Nil
      @drag_origin = nil
      finish_drag(false) if @drag
      pressed, @pressed = @pressed, nil
      if pressed
        pressed.interaction.try(&.pressed = false)
        emit(EventKind::PointerCancel, pressed) if valid?(pressed)
      end
      captures = @captures.to_a
      @captures.clear
      captures.each { |button, region| emit(EventKind::PointerCancel, region, button: button) if valid?(region) }
    end

    private def clear_hover : Nil
      @hover.each { |entity| entity[Interactive]?.try(&.state.hovered = false) }
      @hover.clear
      @pointer_known = false
    end

    private def edit_text(&block : TextBuffer ->) : Bool
      handled = false
      process do
        prune
        if target = @focused
          if field = target.entity[Editable]?.try(&.field)
            yield field.buffer
            handled = true
          end
        end
      end
      handled
    end

    private def prune
      if frame = @frame
        frame.interactive_regions.each do |region|
          next if frame.valid?(region)
          if state = region.interaction
            if region.entity.dead? || !frame.attached?(region.entity)
              state.close
            elsif state.hovered? || state.pressed? || state.focused?
              state.reset
            end
          end
        end
      end
      if pressed = @pressed
        unless valid?(pressed)
          pressed.interaction.try(&.pressed = false)
          @pressed = nil
        end
      end
      @captures.reject! { |_, region| !valid?(region) }
      if focused = @focused
        unless valid?(focused)
          focused.interaction.try(&.focused = false)
          focused.text_field.try(&.field.buffer.cancel_composition)
          @focused = nil
        end
      end
      unless @hover.empty?
        region = @frame.try(&.region_for(@hover.last))
        @hover.clear unless region && valid?(region)
      end
    end

    private def focus(target : Region?)
      if target.nil?
        @focused_ids.clear
      end
      return if @focused.try(&.entity) == target.try(&.entity)
      old = @focused
      @focused = target
      @focused_ids = (target && valid?(target)) ? focus_ids_for(target) : [] of String
      if old
        old.interaction.not_nil!.focused = false
        old.text_field.try(&.field.buffer.cancel_composition)
        emit(EventKind::Blur, old, false) if valid?(old)
      end
      if target && valid?(target)
        target.interaction.not_nil!.focused = true
        emit(EventKind::Focus, target, false)
      end
    end

    # Drops files from the OS (paths) on the `Droppable` under the pointer
    # that accepts `DragPayload::FILES`, sending it `Drop`. Returns whether
    # one took them. Hosts call it from their window's drop callback, after
    # moving the pointer to where the files were dropped.
    def drop_files(paths : Enumerable(String)) : Bool
      list = paths.to_a
      return false if list.empty?
      payload = DragPayload.new(DragPayload::FILES, list, list.size == 1 ? File.basename(list[0]) : "#{list.size} files")
      handled = false
      process do
        prune
        if @pointer_known && (target = drop_region(payload))
          emit(EventKind::Drop, target, payload: payload)
          handled = true
        end
      end
      handled
    end

    # Starts a drag once a press on a `Draggable` moved far enough.
    private def start_drag : Nil
      origin = @drag_origin || return
      pressed = @pressed
      unless pressed && valid?(pressed)
        @drag_origin = nil
        return
      end
      return if (@x - origin[0]).abs < DRAG_THRESHOLD && (@y - origin[1]).abs < DRAG_THRESHOLD
      @drag_origin = nil
      source = pressed.path.reverse.find(&.[Draggable]?) || return
      payload = source[Draggable].payload.call || return
      pressed.interaction.try(&.pressed = false)
      @pressed = nil
      emit(EventKind::PointerCancel, pressed)
      @drag = DragSession.new(payload, source, @x, @y)
      source_region(source).try { |region| emit(EventKind::DragStart, region, payload: payload) }
    end

    # Follows the pointer during a drag: enter, over and leave.
    private def update_drag : Nil
      drag = @drag || return
      drag.move(@x, @y)
      target = drop_region(drag.payload)
      previous = @drop_region
      unless target.try(&.entity).same?(previous.try(&.entity))
        if previous
          previous.entity.delete(DragOver) unless previous.entity.dead?
          emit(EventKind::DragLeave, previous, false, payload: drag.payload) if valid?(previous)
        end
        @drop_region = target
        drag.target = target.try(&.entity)
        if target
          target.entity << DragOver.new
          emit(EventKind::DragEnter, target, false, payload: drag.payload)
        end
      end
      emit(EventKind::DragOver, target, false, payload: drag.payload) if target && valid?(target)
    end

    # Ends the drag, dropping it on the target under the pointer when *drop*.
    private def finish_drag(drop : Bool) : Nil
      drag = @drag || return
      @drag = nil
      target = @drop_region
      @drop_region = nil
      dropped = false
      if target
        target.entity.delete(DragOver) unless target.entity.dead?
        if valid?(target)
          if drop
            emit(EventKind::Drop, target, payload: drag.payload)
            dropped = true
          else
            emit(EventKind::DragLeave, target, false, payload: drag.payload)
          end
        end
      end
      source_region(drag.source).try do |region|
        emit(EventKind::DragEnd, region, false, payload: drag.payload, dropped: dropped)
      end
    end

    # The nearest `Droppable` accepting *payload* along what the pointer is over.
    private def drop_region(payload : DragPayload) : Region?
      frame = @frame || return
      hit = frame.hit(@x, @y) || return
      hit.raw_path.reverse_each do |entity|
        next unless entity[Droppable]?.try(&.accepts?(payload))
        region = frame.region_for(entity)
        return region if region && frame.valid?(region)
      end
      nil
    end

    private def source_region(entity : Entity) : Region?
      frame = @frame || return
      region = frame.region_for(entity)
      region if region && frame.valid?(region)
    end

    private def update_hover : Region?
      frame = @frame
      return unless frame
      hit = frame.hit(@x, @y)
      path = hit.try(&.raw_path) || [] of Entity
      previous = @hover
      if previous == path
        return hit
      end
      @hover = path.dup
      (previous - path).reverse_each do |entity|
        entity[Interactive]?.try(&.state.hovered = false)
        if region = frame.region_for(entity)
          emit(EventKind::HoverLeave, region, false) if frame.valid?(region)
        end
      end
      (path - previous).each do |entity|
        entity[Interactive]?.try(&.state.hovered = true)
        if region = frame.region_for(entity)
          emit(EventKind::HoverEnter, region, false) if frame.valid?(region)
        end
      end
      hit
    end

    private def emit(kind : EventKind, region : Region, bubble = true, pointer_id : UInt64? = @touch_id, pointer_position = true,
                     button : Garnet::Input::MouseButton = Garnet::Input::MouseButton::Left,
                     payload : DragPayload? = nil, dropped : Bool = false) : Event
      event = Event.new(kind, region.entity, @x, @y, @deferred, pointer_id, pointer_position ? region.local(@x, @y) : nil,
        region.width, @world, @pointer, @modifiers, button, payload, dropped)
      trace = @trace.try(&.begin_event(kind, region))
      completed = false
      begin
        # Snapshot all listeners before invoking any; additions wait for next event.
        listeners = region.path.map { |entity| {entity, entity[Interactive]?.try(&.state.listeners) || [] of Subscription} }
        steps = [] of Tuple(Entity, Array(Subscription), Phase, Bool)
        if bubble
          listeners[0...-1].each { |pair| steps << {pair[0], pair[1], Phase::Capture, true} }
        end
        target = listeners.last
        steps << {target[0], target[1], Phase::Target, true}
        steps << {target[0], target[1], Phase::Target, false}
        if bubble
          listeners[0...-1].reverse_each { |pair| steps << {pair[0], pair[1], Phase::Bubble, false} }
        end
        steps.each do |entity, subscriptions, phase, capture|
          break if event.immediate_stopped? || !valid?(region) || (event.stopped? && !event.current_target.same?(entity))
          event.current_target = entity
          event.phase = phase
          subscriptions.each do |subscription|
            break if event.immediate_stopped? || !valid?(region)
            next unless subscription.active? && subscription.accepts?(event) && subscription.capture? == capture
            trace ? trace.invoke(subscription, event, capture) : subscription.call(event)
          end
        end
        completed = true
      ensure
        event.finish
        trace.try(&.finish(event, !completed))
      end
      event
    end
  end
end
