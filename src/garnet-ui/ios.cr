require "../garnet-ui"

module Garnet::UI
  lib IOSNative
    alias Activate = UInt64 -> Bool
    alias Edit = UInt8*, Int32, Int32, UInt8* -> Bool
    fun begin_accessibility = garnet_ios_accessibility_begin(activate : Activate) : Bool
    fun add_accessibility = garnet_ios_accessibility_add(id : UInt64, label : UInt8*, value : UInt8*, role : Int32, enabled : Bool,
                                                         x : Float32, y : Float32, width : Float32, height : Float32)
    fun end_accessibility = garnet_ios_accessibility_end
    fun open_text = garnet_ios_text_open(value : UInt8*, first : Int32, last : Int32, multiline : Bool,
                                         x : Float32, y : Float32, width : Float32, height : Float32, edit : Edit) : Bool
    fun close_text = garnet_ios_text_close
  end

  # One UIKit scene owns the bridge. UI layout coordinates are UIKit points.
  class IOSBridge
    @@active : IOSBridge?
    @entities = {} of UInt64 => Entity
    @field : TextBuffer?

    def initialize(@router : Router)
      raise Error.new("An iOS UI bridge is already active") if @@active
      @@active = self
    end

    def present(frame : Frame) : Nil
      @router.present(frame)
      return unless IOSNative.begin_accessibility(->(id : UInt64) { @@active.try(&.activate(id)) || false })

      @entities.clear
      frame.accessibility.each do |node|
        id = node.entity.object_id
        @entities[id] = node.entity
        role = case node.role
               when .text?                                                      then 1
               when .button?, .menu_item?, .tab?, .checkbox?, .switch?, .radio? then 2
               else                                                                  0
               end
        bounds = node.bounds
        IOSNative.add_accessibility(id, node.label.to_s, node.value.to_s, role, node.enabled, bounds.x, bounds.y, bounds.width, bounds.height)
      end
      IOSNative.end_accessibility
    end

    def open_text(field : TextBuffer, bounds : Layout::Rect) : Bool
      close_text
      @field = field
      range = field.selection
      if IOSNative.open_text(field.text, range.begin, range.end, field.multiline?, bounds.x, bounds.y, bounds.width, bounds.height,
           ->(text : UInt8*, first : Int32, last : Int32, marked : UInt8*) {
             @@active.try(&.edit(String.new(text), first, last, marked.null? ? nil : String.new(marked))) || false
           })
        true
      else
        @field = nil
        false
      end
    end

    def close_text : Nil
      if field = @field
        IOSNative.close_text
        field.cancel_composition
        @field = nil
      end
    end

    def close : Nil
      return unless @@active.same?(self)
      close_text
      if IOSNative.begin_accessibility(->(_id : UInt64) { false })
        IOSNative.end_accessibility
      end
      @entities.clear
      @@active = nil
    end

    # Reports whether this bridge is no longer the active one, after `#close`.
    def closed? : Bool
      !@@active.same?(self)
    end

    protected def activate(id : UInt64) : Bool
      if entity = @entities[id]?
        @router.activate(entity)
      else
        false
      end
    end

    protected def edit(value : String, first : Int32, last : Int32, marked : String?) : Bool
      field = @field || return false
      field.native_edit(value, first, last, marked)
      true
    rescue TextInputError
      false
    end
  end
end
