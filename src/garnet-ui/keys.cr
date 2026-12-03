require "garnet-input"

module Garnet::UI
  # The platform's command modifier: ⌘ (`Super`) on macOS and iOS, Ctrl
  # (`Control`) elsewhere. `Event#primary?` and `KeyStroke#primary?` test it.
  def self.primary_modifier : Garnet::Input::Modifiers
    {% if flag?(:darwin) %} Garnet::Input::Modifiers::Super {% else %} Garnet::Input::Modifiers::Control {% end %}
  end

  # Modifier tests shared by `Event`, `KeyStroke` and `Wheel`, over a
  # `#modifiers` getter.
  module ModifierState
    abstract def modifiers : Garnet::Input::Modifiers

    # Reports whether Shift is held.
    def shift? : Bool
      modifiers.shift?
    end

    # Reports whether Ctrl is held.
    def control? : Bool
      modifiers.control?
    end

    # Reports whether Alt (⌥ Option) is held.
    def alt? : Bool
      modifiers.alt?
    end

    # Reports whether Super (⌘ Command, the Windows key) is held.
    def super? : Bool
      modifiers.super?
    end

    # Reports whether the platform command modifier (`UI.primary_modifier`) is held.
    def primary? : Bool
      modifiers.includes?(UI.primary_modifier)
    end
  end

  # The modifier state after *key* makes *transition*, given the state
  # *modifiers* a host reported with it. Hosts disagree on whether a
  # modifier key's own press or release is included, so this adds the flag
  # for a pressed modifier key and removes it for a released one.
  def self.track_modifiers(modifiers : Garnet::Input::Modifiers, key : Garnet::Input::Key,
                           transition : Garnet::Input::Transition) : Garnet::Input::Modifiers
    flag = case key
           when .left_shift?, .right_shift?     then Garnet::Input::Modifiers::Shift
           when .left_control?, .right_control? then Garnet::Input::Modifiers::Control
           when .left_alt?, .right_alt?         then Garnet::Input::Modifiers::Alt
           when .left_super?, .right_super?     then Garnet::Input::Modifiers::Super
           else                                      return modifiers
           end
    transition.release? ? modifiers & ~flag : modifiers | flag
  end

  # A key transition routed to a focused `KeyInputHandler` (see
  # `Router#key`), with the modifiers held at the time.
  struct KeyStroke
    include ModifierState

    getter key : Garnet::Input::Key
    getter transition : Garnet::Input::Transition
    getter modifiers : Garnet::Input::Modifiers

    def initialize(@key, @transition = Garnet::Input::Transition::Press,
                   @modifiers = Garnet::Input::Modifiers::None)
    end

    # Reports whether the key went down (not a repeat).
    def press? : Bool
      transition.press?
    end

    # Reports whether this is an auto-repeat while the key stays down.
    def repeat? : Bool
      transition.repeat?
    end

    # Reports whether the key went up.
    def release? : Bool
      transition.release?
    end

    # Reports whether the key went down or repeated.
    def down? : Bool
      !transition.release?
    end
  end

  # Wheel or trackpad scrolling handed to a `WheelHandler` built with
  # `WheelHandler.event`: the pointer position and deltas in layout units,
  # and the modifiers held (Ctrl or ⌘ to zoom, say).
  struct Wheel
    include ModifierState

    getter x : Float32, y : Float32, delta_x : Float32, delta_y : Float32
    getter modifiers : Garnet::Input::Modifiers

    def initialize(@x, @y, @delta_x, @delta_y, @modifiers = Garnet::Input::Modifiers::None)
    end
  end

  # Protocol for focusable widgets that take keys but are not text fields:
  # canvases such as a node graph, a timeline or a waveform. Attach it with
  # `KeyInputHost`.
  #
  # While the widget (or a descendant that is not a text field) has focus,
  # `Router#key` hands it each key first. Return `true` from `#handle_key`
  # to claim the key; unclaimed keys continue to focus traversal (Tab,
  # arrows), activation and escape, and then to the application's own
  # shortcuts and gameplay. Typed text and IME composition go to text
  # fields only, unless `#accepts_text?` says the widget is editing text
  # right now (an inline search box, say); the router then treats it like a
  # text field and delivers `Router#text_input` to `#insert_text`.
  #
  # ```
  # class Canvas
  #   include UI::KeyInputHandler
  #
  #   def handle_key(stroke : UI::KeyStroke) : Bool
  #     return false unless stroke.down?
  #     case stroke.key
  #     when .delete? then delete_selection; true
  #     when .a?      then stroke.primary? && select_all
  #     else               false
  #     end
  #   end
  # end
  #
  # entity << UI::KeyInputHost.new(canvas)
  # ```
  module KeyInputHandler
    # Handles one key transition and reports whether it was claimed.
    abstract def handle_key(stroke : KeyStroke) : Bool

    # Reports whether the widget currently edits text and wants typed text.
    def accepts_text? : Bool
      false
    end

    # Receives typed or pasted-as-typed text while `#accepts_text?`.
    def insert_text(value : String) : Bool
      false
    end

    # Copies the widget's selection through *write* (`Router#copy_text`).
    def copy_selection(&_write : String ->) : Bool
      false
    end

    # Copies and removes the widget's selection (`Router#cut_text`).
    def cut_selection(&_write : String ->) : Bool
      false
    end

    # Receives clipboard text (`Router#paste_text`).
    def paste_text(value : String) : Bool
      false
    end

    # The value read back by accessibility, like `TextInputHandler#value_text`.
    def value_text : String?
      nil
    end
  end

  # Attaches a `KeyInputHandler` to a focusable UI node (one with
  # `Interactive`).
  struct KeyInputHost < Garnet::Component
    getter handler : KeyInputHandler

    def initialize(@handler)
    end
  end

  # Runs *callback* during `Root#layout` before the node's children are
  # read, every frame. The callback may add, remove or change the node's
  # descendants (an accessibility overlay that follows a canvas, say) but
  # nothing outside them. Keep it pull-based: compare the revisions it
  # depends on and return early when nothing changed.
  #
  # ```
  # canvas << UI::BeforeLayout.new { rebuild_overlay if graph.revision != @overlay_revision }
  # ```
  struct BeforeLayout < Garnet::Component
    getter callback : Proc(Nil)

    def initialize(&@callback : -> Nil)
    end
  end
end
