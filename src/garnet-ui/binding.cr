module Garnet::UI
  # Where a bound value lives: a field of a component on another entity, a
  # computed expression, a document property. A `Bind` pulls from it and,
  # when the target is writable, pushes the user's edits back.
  #
  # `#revision` changes whenever the value may have. A target that cannot
  # tell returns nil, and the binding compares values instead.
  #
  # To bind to something else (for example a property of a
  # `Garnet::SceneData::AssetDocument` in another World, whose document
  # revision says when it changed), include `Target(T)`.
  module Target(T)
    # Changes whenever `#read` may return something else; nil when unknown.
    abstract def revision : UInt64?

    # The current value.
    abstract def read : T

    # Whether `#write` stores values.
    def writable? : Bool
      false
    end

    # Stores *value*. Read-only targets raise `Error`.
    def write(value : T) : Nil
      raise Error.new("This binding target is read-only")
    end
  end

  # One field of component *C* on *entity*, in the same World as the UI.
  # The revision is the component's World revision
  # (`Garnet::ComponentRef#revision`), so an unchanged component costs a
  # lookup and no read. Writing replaces the component with the result of
  # *write*.
  #
  # Build it with `UI.field`, which generates type-safe accessors from a
  # field name, or pass the procs yourself.
  class FieldTarget(C, T)
    include Target(T)
    getter entity : Entity

    def initialize(@entity : Entity, @get : Proc(C, T), @set : Proc(C, T, C)? = nil)
    end

    def revision : UInt64?
      return if @entity.dead?
      @entity.world.try(&.revision?(@entity, C))
    end

    def read : T
      @get.call(@entity[C])
    end

    def writable? : Bool
      !@set.nil?
    end

    def write(value : T) : Nil
      setter = @set || raise Error.new("This binding target is read-only")
      @entity << setter.call(@entity[C], value)
    end
  end

  # A value computed by a closure: one-way. With *revision*, the closure
  # runs only when that number changes (a document's revision, say);
  # without it, it runs on every sync and the binding compares results.
  class ComputedTarget(T)
    include Target(T)

    def initialize(@revision : Proc(UInt64)? = nil, &@compute : -> T)
    end

    def revision : UInt64?
      @revision.try(&.call)
    end

    def read : T
      @compute.call
    end
  end

  # A target made of procs, for state that lives outside components (a
  # resource, a document): *revision*, *read* and an optional *write*.
  class ProcTarget(T)
    include Target(T)

    def initialize(*, @revision : Proc(UInt64?), @read : Proc(T), @write : Proc(T, Nil)? = nil)
    end

    def revision : UInt64?
      @revision.call
    end

    def read : T
      @read.call
    end

    def writable? : Bool
      !@write.nil?
    end

    def write(value : T) : Nil
      writer = @write || raise Error.new("This binding target is read-only")
      writer.call(value)
    end
  end

  # Keeps value component *V* on the bound entity in step with a `Target`,
  # in both directions:
  #
  # * the target's revision moved since the last sync: its value is copied
  #   into *V* (`V.new(value)`);
  # * *V* changed since the last sync (the user edited the widget): its
  #   value is written to the target, and the target's new revision is taken
  #   as seen so it does not bounce back;
  # * both changed since the last sync: the user's edit wins.
  #
  # When neither changed, a sync compares two revisions and reads nothing.
  # A read-only target always wins: an edit is replaced by the target's
  # value on the same sync.
  #
  # *V* is a value component with a `value : T` getter and a `new(value)`
  # constructor, such as `Checked`, `Amount`, `Choice`, `Shown` or `LabelText`.
  class ValueSync(V, T) < Binding
    @target_seen : UInt64? = nil
    @widget_seen : UInt64? = nil
    @widget_value : T? = nil
    @synced = false
    @user_written = false

    getter target : Target(T)

    def initialize(@target : Target(T))
    end

    def sync(entity : Entity) : Bool
      return false if entity.dead?
      widget_revision = UI.revision?(entity, V)
      target_revision = @target.revision
      component = entity[V]?
      edited = !component.nil? && @synced && widget_changed?(widget_revision, component.value)
      return write_back(entity, component.value) if component && edited && @target.writable?
      return false if !edited && target_seen?(target_revision)
      pull_target(entity, component, target_revision)
    end

    private def pull_target(entity : Entity, component : V?, target_revision : UInt64?) : Bool
      value = @target.read
      @target_seen = target_revision
      if component.nil? || value != component.value
        entity << V.new(value)
        @user_written = false
        remember(entity, value)
        return true
      end
      remember(entity, value)
      false
    end

    def fingerprint : UInt64?
      @widget_value.hash
    end

    def user_written? : Bool
      @user_written
    end

    def clear_user_written : Nil
      @user_written = false
    end

    private def target_seen?(revision : UInt64?) : Bool
      @synced && !revision.nil? && revision == @target_seen
    end

    private def write_back(entity : Entity, value : T) : Bool
      @target.write(value)
      @target_seen = @target.revision
      @user_written = true
      remember(entity, value)
      true
    end

    private def widget_changed?(revision : UInt64?, current : T) : Bool
      revision ? revision != @widget_seen : current != @widget_value
    end

    private def remember(entity : Entity, value : T) : Nil
      @widget_seen = UI.revision?(entity, V)
      @widget_value = value
      @synced = true
    end
  end

  # Applies a target's value to the bound entity with a block, one-way:
  # whenever the value changes the block runs with the entity and the new
  # value (to set a style, a caption, a layout). The block runs on the
  # first sync too.
  class Apply(T) < Binding
    @seen : UInt64? = nil
    @value : T? = nil
    @synced = false

    def initialize(@target : Target(T), &@apply : Entity, T ->)
    end

    def sync(entity : Entity) : Bool
      return false if entity.dead?
      revision = @target.revision
      return false if @synced && !revision.nil? && revision == @seen
      value = @target.read
      @seen = revision
      return false if @synced && value == @value
      @value = value
      @synced = true
      @apply.call(entity, value)
      true
    end

    def fingerprint : UInt64?
      nil
    end
  end

  # The bindings of one element. `Root#layout` syncs them before reading
  # the element, and `BindingSystem` (`ui.bindings`) syncs every `Bind` in a
  # World earlier in the frame.
  #
  # ```
  # # A checkbox showing and editing `Settings#music` of *player*:
  # music = UI::Widgets.checkbox(label)
  # music << UI::Bind.new(UI::ValueSync(UI::Checked, Bool).new(UI.field(player, Settings, music)))
  #
  # # A label showing a computed string:
  # score << UI::Bind.text { "Score #{game.score}" }
  #
  # # Restyle a row from hover and selection:
  # row << UI::Bind.apply(-> { {hover.hovered?, selection.includes?(id)} }) do |row, (hovered, selected)|
  #   row << UI::BoxStyle.new(fill: selected ? :primary : (hovered ? :accent : nil))
  # end
  # ```
  struct Bind < Garnet::Component
    getter bindings : Array(Binding)

    def initialize(bindings : Enumerable(Binding))
      @bindings = bindings.to_a
    end

    def initialize(*bindings : Binding)
      @bindings = bindings.to_a.map(&.as(Binding))
    end

    # Give a single binding a static diagnostic label before combining it
    # with other bindings. Keep live values out of the label.
    def named(label : String) : self
      raise ArgumentError.new("Name one binding at a time") unless @bindings.size == 1
      @bindings.first.trace_label = label
      self
    end

    # Syncs every binding; returns whether any did work.
    def sync(entity : Entity, timings : Array(LayoutTrace::BindingTiming)? = nil) : Bool
      unless timings
        return @bindings.reduce(false) { |worked, binding| binding.sync(entity) || worked }
      end
      worked = false
      @bindings.each_with_index do |binding, index|
        started = Time.instant
        changed = binding.sync(entity)
        duration = Time.instant - started
        timings << LayoutTrace::BindingTiming.new(binding.trace_label || "Binding #{index + 1}", duration, changed)
        worked ||= changed
      end
      worked
    end

    # The fingerprint of the first binding's value, for `Attention`.
    def fingerprint : UInt64?
      @bindings.first?.try(&.fingerprint)
    end

    # Whether the first binding's latest change came from a direct user edit.
    def user_written? : Bool
      @bindings.first?.try(&.user_written?) || false
    end

    # Clears the user-written flag on the first binding.
    def clear_user_written : Nil
      @bindings.first?.try(&.clear_user_written)
    end

    # Binds value component *component* to *target* (see `ValueSync`).
    def self.value(component : V.class, target : Target(T)) : self forall V, T
      new(ValueSync(V, T).new(target))
    end

    # Shows the block's string in the element's `LabelText` (one-way).
    def self.text(revision : Proc(UInt64)? = nil, &block : -> String) : self
      value(LabelText, ComputedTarget(String).new(revision, &block))
    end

    # Keeps value component *component* equal to the block's result (one-way).
    def self.compute(component : V.class, revision : Proc(UInt64)? = nil, &block : -> T) : self forall V, T
      value(component, ComputedTarget(T).new(revision, &block))
    end

    # Runs the block with the element and *value*'s result whenever that changes.
    def self.apply(value : Proc(T), revision : Proc(UInt64)? = nil, &block : Entity, T ->) : self forall T
      new(Apply(T).new(ComputedTarget(T).new(revision, &value), &block))
    end
  end

  # Adds *bind*'s bindings to *entity*'s `Bind`, or gives it *bind*, so
  # bindings from different owners (a widget and its user) coexist.
  def self.bind(entity : Entity, bind : Bind) : Entity
    if existing = entity[Bind]?
      entity << Bind.new(existing.bindings + bind.bindings)
    else
      entity << bind
    end
    entity
  end

  # The World revision of *entity*'s *type* component, or nil outside a World.
  def self.revision?(entity : Entity, type : T.class) : UInt64? forall T
    return if entity.dead?
    entity.world.try(&.revision?(entity, T))
  end

  # A `FieldTarget` for field *field* of component *component* on *entity*.
  # Reading calls the getter; writing replaces the component with
  # `copy_with(field: value)`, which every `Garnet::Component` has.
  #
  # ```
  # UI.field(player, Settings, volume) # => FieldTarget(Settings, Float32)
  # UI.field(player, Settings, music?) # a `getter?` field: copy_with(music: value)
  # ```
  macro field(entity, component, field)
    ::Garnet::UI.field_target({{ entity }}, {{ component }}, ->(%c : {{ component }}) { %c.{{ field.id }} }) do |%c, %v|
      %c.copy_with({{ field.id.gsub(/\?$/, "") }}: %v)
    end
  end

  # A writable `FieldTarget` from a getter and a block that returns the
  # component with a new value; `UI.field` builds both from a field name.
  def self.field_target(entity : Entity, component : C.class, get : Proc(C, T), &set : C, T -> C) : FieldTarget(C, T) forall C, T
    FieldTarget(C, T).new(entity, get, set)
  end
end
