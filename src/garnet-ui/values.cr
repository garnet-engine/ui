module Garnet::UI
  # Whether a checkbox, switch, toggle or radio item is on. Clicking the
  # control writes a new `Checked`; bind it with `Bind.value(Checked, …)`.
  struct Checked < Garnet::Component
    # `value` (not `value?`) is the getter every value component shares, for `ValueSync`.
    getter value : Bool # ameba:disable Naming/QueryBoolMethods

    def initialize(@value : Bool = false)
    end

    def checked? : Bool
      @value
    end
  end

  # The number a slider, number input, progress bar or split pane shows.
  struct Amount < Garnet::Component
    getter value : Float32

    def initialize(value : ::Number = 0_f32)
      @value = value.to_f32
    end
  end

  # The selected index of a choice (tabs, radio group, select, accordion),
  # or nil for none.
  struct Choice < Garnet::Component
    getter value : Int32?

    def initialize(@value : Int32? = nil)
    end
  end

  # The selected id of a tree, or nil for none.
  struct SelectedId < Garnet::Component
    getter value : Symbol?

    def initialize(@value : Symbol? = nil)
    end
  end

  # Whether an element is shown. Layout gives a hidden element
  # `display: none` (its subtree stays, with its state); an element without
  # `Shown` is shown. Dialogs, popovers and menus open and close through it.
  struct Shown < Garnet::Component
    # `value` (not `value?`) is the getter every value component shares, for `ValueSync`.
    getter value : Bool # ameba:disable Naming/QueryBoolMethods

    def initialize(@value : Bool = true)
    end

    def shown? : Bool
      @value
    end
  end

  # The text a label shows. Layout replaces the element's `Caption` with
  # this text (same font, size and color) when it differs.
  struct LabelText < Garnet::Component
    getter value : String

    def initialize(@value : String)
    end
  end

  # Marks content that a `Widgets.split_pane` shows collapsed to its rail.
  struct Collapsed < Garnet::Component
  end

  # The item index a `Widgets.virtual_list` slot row shows now. The list
  # writes it before layout as the list scrolls.
  struct RowIndex < Garnet::Component
    getter value : Int32

    def initialize(@value : Int32)
    end
  end
end

module Garnet::UI
  # Asks the router to focus this element: the next `Router#present` of a
  # frame where it is visible and focusable focuses it and removes the
  # marker. UI code without a router (a mode's panel, a list slot) uses it
  # to move the keyboard into a field it just showed, such as an inline
  # rename.
  struct RequestFocus < Garnet::Component
  end

  # Stable logical focus identity that survives UI tree rebuilds.
  # When a focused element (or a descendant inside a region carrying `FocusId`)
  # is unmounted and rebuilt on the next `Router#present`, the router restores
  # focus to the new frame's focusable element with the same `FocusId`.
  struct FocusId < Garnet::Component
    getter id : String

    def initialize(@id : String)
    end
  end
end
