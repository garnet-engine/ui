module Garnet::UI
  # What a drag carries: a *kind* that drop targets accept or refuse (such
  # as `"assets"`, `"folder"`, or `"files"` for paths dropped from the OS),
  # the *items* it moves (asset GUIDs, folder paths, file paths) and a short
  # *label* a host can draw beside the pointer.
  #
  # ```
  # UI::DragPayload.new("assets", ["9f1c…"], "crate.png")
  # ```
  struct DragPayload
    # The payload kind of files dropped onto the window from the OS (see
    # `Router#drop_files`).
    FILES = "files"

    getter kind : String, items : Array(String), label : String

    def initialize(@kind : String, @items : Array(String), @label : String = "")
    end
  end

  # Makes an element a drag source. Pressing it and moving the pointer past
  # a few points starts a drag with the payload *payload* returns at that
  # moment (nil: no drag), so a tile can drag the whole selection it is
  # part of. The press is cancelled, so the element doesn't click.
  #
  # Drags route through the `Router` that owns the frame, so they cross
  # every docked panel, split pane and mode view it presents: hit testing
  # finds the `Droppable` under the pointer wherever it is.
  #
  # ```
  # tile << UI::Draggable.new(-> { UI::DragPayload.new("assets", selection, name).as(UI::DragPayload?) })
  # ```
  struct Draggable < Garnet::Component
    getter payload : Proc(DragPayload?)

    def initialize(@payload : Proc(DragPayload?))
    end
  end

  # Makes an interactive element a drop target for payloads of *kinds*.
  # While a drag it accepts is over it (the nearest accepting ancestor of
  # what the pointer is over), it gets `DragEnter`, `DragOver` on every move
  # and `DragLeave`, and the `DragOver` marker (`:drag_over` in
  # stylesheets); releasing there sends it `Drop`. The events carry the
  # payload in `Event#payload`. *accepts*, when given, refines the choice
  # per payload, such as only assets of one kind.
  #
  # ```
  # folder << UI::Droppable.new(["assets", UI::DragPayload::FILES])
  # folder[UI::Interactive].state.on(:drop) { |event| event.defer { move_into(folder_path, event.payload) } }
  # ```
  struct Droppable < Garnet::Component
    getter kinds : Array(String)
    @accepts : Proc(DragPayload, Bool)?

    def initialize(@kinds : Array(String), accepts : Proc(DragPayload, Bool)? = nil)
      @accepts = accepts
    end

    # Whether a drag carrying *payload* may drop here.
    def accepts?(payload : DragPayload) : Bool
      return false unless @kinds.includes?(payload.kind)
      @accepts.try(&.call(payload)) != false
    end
  end

  # Set on the `Droppable` a drag is over (see `Droppable`).
  struct DragOver < Garnet::Component
  end

  # A drag in progress (see `Router#drag`): its payload, the element it
  # started from, and the pointer position.
  class DragSession
    getter payload : DragPayload, source : Entity
    getter x : Float32, y : Float32
    # The drop target under the pointer, if any.
    getter target : Entity?

    def initialize(@payload : DragPayload, @source : Entity, @x : Float32, @y : Float32)
    end

    protected setter target : Entity?

    protected def move(@x : Float32, @y : Float32) : Nil
    end
  end
end
