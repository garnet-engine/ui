require "garnet-input"
require "../garnet-ui"
require "./gamepad"

module Garnet::UI
  # Runs a retained UI tree inside a world.
  #
  # Installs the `Root` and its `Router` as resources, and the UI systems
  # (`Systems`: interaction states, value bindings, attention and
  # stylesheets), which run in `PrepareRender` before layout. The tree gets
  # `StyleSheet.standard` in its theme unless it brings its own `Styles`.
  # Each frame, in
  # `PrepareRender` (system `ui.layout`), it advances retained scopes, lays the
  # tree out to `Scene::Screen`, presents the frame to the router and submits
  # its drawing to `Scene::RenderQueue` at *layer* (`RenderQueue::UI` by
  # default). It also sets `Input::Devices#cursor` from the router.
  #
  # Input comes from `Input::Devices` (it requires `Input::Plugin`), and the
  # UI gets first claim: pointer presses over UI regions, scrolling consumed
  # by scroll views, keys used for focus navigation, activation, escape and
  # text editing, typed text while a field is focused, touches that begin on
  # UI and gamepad navigation edges. Everything else reaches gameplay.
  #
  # While a `Modal` is open the UI also claims its navigation, activation
  # and escape keys (Tab, the arrows unless *navigation* is `:none`, Enter,
  # Space, Escape and Menu) whether or not they did anything, so they never
  # leak to the game behind it. Other keys, such as a dialog's E or 1 and 2
  # answers, still reach gameplay actions. While a text field is focused the
  # UI claims every key.
  #
  # A focused `KeyInputHandler` (a canvas widget) gets each key first and
  # keeps the ones it claims; the rest go on to focus navigation and then
  # gameplay. ⌘/Ctrl-C, -X and -V reach its clipboard methods when it did
  # not claim them itself.
  #
  # The router's `Router#modifiers` follow the modifiers each key and mouse
  # button event reports, so UI events carry them.
  #
  # Click handlers reach the world through `Event#world`, or use
  # `Interaction#on_click_emit` and `#on_click_press`.
  class Plugin
    include Garnet::Plugin

    # Capture unhandled presses, text, scroll and pad controls for a
    # full-screen menu. Pointer positions and paired releases stay live.
    property? exclusive_input = false

    # The UI root.
    getter root : Root
    # The input router.
    getter router : Router
    # The frame laid out most recently.
    getter frame : Frame? = nil
    @interceptors = [] of Input::Interceptor
    @devices : Input::Devices? = nil

    # When directional keys move focus between controls.
    enum Navigation
      # Only while a control already has focus or a modal is open, so arrow
      # keys reach gameplay until the player tabs, clicks or uses a gamepad
      # to enter the UI (the default).
      Focused
      # Always: arrow keys take focus even when nothing is focused, as in
      # menu-only screens.
      Always
      # Never: arrow keys and the gamepad D-pad always reach gameplay, even
      # with a focused control or an open modal, for games steered with them
      # that still have clickable buttons. Tab and the pointer still move
      # focus, and Enter, Space and A activate the focused control.
      None
    end

    # Wraps the tree rooted at *entity*. Lines (wheel) scroll *line_height*
    # layout units. *navigation* chooses when arrow keys belong to the UI
    # (see `Navigation`). *msdf_text* defaults to true so captions render via
    # GPU MSDF quads instead of per-frame CPU vector tessellation.
    def initialize(entity : Entity, theme : Theme = Theme.dark, *, @layer : Int32 = Scene::RenderQueue::UI,
                   @line_height : Float32 = 36_f32, @navigation : Navigation = Navigation::Focused,
                   msdf_text : Bool = true, msdf_atlas : MsdfAtlasSource? = nil)
      # Keep the UI out of camera extraction if the game adopts it into the world.
      entity << Scene::Components::ScreenSpace.new
      # The standard look, unless the tree brings its own stylesheet.
      entity << Styles.new(StyleSheet.standard(theme)) unless entity[Styles]?
      @root = Root.new(entity, theme, msdf_atlas, msdf_text: msdf_text)
      @router = Router.new
    end

    def build(world : World) : Nil
      devices = world.require_plugin(Input::Plugin).devices
      @devices = devices
      world.add_resource(@root)
      world.add_resource(@router)
      world.add_plugin(Systems.new(@root))
      @router.world = world
      world.resource(Scene::Screen) { Scene::Screen.new }
      world.resource(Scene::RenderQueue) { Scene::RenderQueue.new }
      # Let `Scene::Components::ViewportAnchor` follow nodes carrying `Bounds`.
      Scene.screen_rects(world).register(Bounds) { |bounds| bounds.rect.try { |rect| {rect.x, rect.y, rect.width, rect.height} } }
      @interceptors << devices.intercept do |event|
        exclusive = exclusive_input?
        claim(event, devices) || exclusive || exclusive_input?
      end
      @interceptors << devices.intercept_gamepads do |_, pad|
        exclusive = exclusive_input?
        @router.route_gamepad(pad, directions: !@navigation.none?)
        pad.claim_all if exclusive || exclusive_input?
      end
      world.schedule.add(:prepare_render, name: "ui.layout") do |w, seconds|
        screen = w.resource(Scene::Screen)
        next unless screen.visible?
        @root.advance(seconds.to_f64.seconds)
        frame = @root.layout(screen.width, screen.height, pixel_scale: screen.scale)
        @router.present(frame)
        @frame = frame
        w.resource(Scene::RenderQueue).submit(frame.drawing, @layer)
        devices.cursor = cursor(@router.cursor)
      end
    end

    def close(world : World) : Nil
      @interceptors.each(&.close)
      @interceptors.clear
      world.remove_resource(Root) if world.resource?(Root).same?(@root)
      world.remove_resource(Router) if world.resource?(Router).same?(@router)
      @router.world = nil if @router.world.same?(world)
      @router.close
      @root.close
    end

    private def claim(event : Input::Event, devices : Input::Devices) : Bool
      case event
      when Input::KeyEvent
        @router.modifiers = UI.track_modifiers(event.modifiers, event.key, event.transition)
      when Input::MouseButtonEvent
        @router.modifiers = event.modifiers
      when Input::FocusEvent
        @router.modifiers = Input::Modifiers::None unless event.focused
      end
      case event
      in Input::MouseMoveEvent
        @router.move(event.x, event.y, event.pointer)
        false
      in Input::MouseButtonEvent
        over = over_ui?(event.x, event.y)
        if event.button.left?
          @router.move(event.x, event.y, event.pointer)
          if event.transition.press?
            @router.down(button: event.button)
            over
          else
            @router.up(button: event.button)
            false
          end
        elsif event.transition.press?
          # Another button presses only what is under it, so a press over
          # the game stays the game's.
          return false unless over
          @router.move(event.x, event.y, event.pointer)
          @router.down(button: event.button)
          true
        else
          @router.up(button: event.button)
          false
        end
      in Input::ScrollEvent
        @router.wheel(event.x, event.y, -event.dy * @line_height) != 0
      in Input::TextEvent
        return false unless @router.editing_text?
        begin
          if event.preedit
            @router.text_preedit(event.text.empty? ? nil : event.text)
          else
            @router.text_input(event.text)
          end
        rescue TextInputError
          # The field's limit can reject an insertion.
        end
        true
      in Input::TouchEvent
        if event.phase.begin?
          over_ui?(event.x, event.y) && @router.touch(event.id, :begin, event.x, event.y, event.pointer)
        else
          @router.touch(event.id, TouchPhase.new(event.phase.value), event.x, event.y, event.pointer)
        end
      in Input::FocusEvent
        @router.blur unless event.focused
        false
      in Input::KeyEvent
        dispatch(event, devices) || (!event.transition.release? && held_by_ui?(event.key))
      end
    end

    # Keys the UI keeps even when they did nothing: every key while a text
    # field is focused, and a modal's navigation keys.
    private def held_by_ui?(key : Input::Key) : Bool
      return true if @router.editing_text?
      return false unless @router.modal?
      case key
      when .tab?, .enter?, .kp_enter?, .space?, .escape?, .menu? then true
      when .left?, .right?, .up?, .down?                         then !@navigation.none?
      else                                                            false
      end
    end

    private def over_ui?(x : Float32, y : Float32) : Bool
      frame = @frame || return false
      !frame.hit(x, y).nil? || !frame.dismissible.nil?
    end

    # Mirrors the keyboard behaviour of `UI::GLFWInput` over neutral keys.
    private def dispatch(event : Input::KeyEvent, devices : Input::Devices) : Bool
      key = event.key
      shift = event.modifiers.shift?
      shortcut = event.modifiers.super? || event.modifiers.control?
      press = event.transition.press?
      # Releases are offered but cannot be withheld: a focused canvas sees
      # them, and nothing else acts on them.
      if event.transition.release?
        @router.key(KeyStroke.new(key, event.transition, @router.modifiers)) if @router.key_focused?
        return false
      end
      if @router.key_focused?
        return true if @router.key(KeyStroke.new(key, event.transition, @router.modifiers))
        if shortcut && press
          clipboard = devices.clipboard
          case key
          when .c? then return true if @router.copy_text { |value| clipboard.try &.text = value }
          when .x? then return true if @router.cut_text { |value| clipboard.try &.text = value }
          when .v? then return true if (text = clipboard.try(&.text)) && @router.paste_text(text)
          else
          end
        end
      end
      if shortcut && @router.editing_text?
        return true if !press && (key.c? || key.x? || key.v?)
        clipboard = devices.clipboard
        case key
        when .c? then return @router.copy_text { |value| clipboard.try &.text = value }
        when .x? then return @router.cut_text { |value| clipboard.try &.text = value }
        when .v?
          if text = clipboard.try(&.text)
            begin
              @router.text_input(text)
            rescue TextInputError
            end
          end
          return true
        when .z? then return @router.text_command(shift ? TextCommand::Redo : TextCommand::Undo)
        when .y? then return @router.text_command(:redo)
        else
        end
      end
      command = case key
                when .left?      then TextCommand::Left
                when .right?     then TextCommand::Right
                when .up?        then TextCommand::Up
                when .down?      then TextCommand::Down
                when .enter?     then TextCommand::Newline
                when .home?      then TextCommand::Home
                when .end?       then TextCommand::End
                when .backspace? then TextCommand::Backspace
                when .delete?    then TextCommand::Delete
                when .a?         then TextCommand::SelectAll if shortcut
                end
      return true if command && @router.text_command(command, extend_selection: shift)
      return false unless press
      case key
      when .tab? then @router.tab(shift)
      when .enter?, .kp_enter?
        @router.activate
      when .space?
        @router.editing_text? || @router.activate
      when .escape? then @router.escape
      when .menu?   then @router.context_menu(keyboard: true)
      when .left?, .right?, .up?, .down?
        return false if @navigation.none?
        return false unless @navigation.always? || @router.focused? || @router.captures_keyboard?
        @router.navigate(key.left? ? FocusDirection::Left : key.right? ? FocusDirection::Right : key.up? ? FocusDirection::Up : FocusDirection::Down)
      else false
      end
    end

    private def cursor(shape : CursorShape) : Input::Cursor
      case shape
      in .arrow?             then Input::Cursor::Arrow
      in .hand?              then Input::Cursor::Hand
      in .text?              then Input::Cursor::Text
      in .crosshair?         then Input::Cursor::Crosshair
      in .resize_horizontal? then Input::Cursor::ResizeHorizontal
      in .resize_vertical?   then Input::Cursor::ResizeVertical
      in .move?              then Input::Cursor::Move
      in .forbidden?         then Input::Cursor::Forbidden
      end
    end
  end

  class Interaction
    # Presses gameplay action *action* for one tick on every click (see
    # `Input::Actions#press`), so an on-screen button drives the same action
    # as its key. Needs the UI to run under `UI::Plugin`.
    #
    # ```
    # pulse[UI::Interactive].state.on_click_press(:pulse)
    # ```
    def on_click_press(action : Symbol) : Subscription
      on(EventKind::Click) { |click| click.world.plugin(Input::Plugin).press(action) }
    end
  end
end
