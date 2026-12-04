module Garnet::UI
  # Spawns the template's subtree under the element while *condition* is
  # true and despawns it (closing its retained scopes) when it turns false,
  # so a hidden branch holds no entities. To keep a hidden subtree and its
  # state instead, give it `Shown`.
  #
  # `Root#layout` checks the condition before reading the element's
  # children; a revision-bearing target is read only when its revision moves.
  #
  # ```
  # details << UI::Show.new(-> { selection.any? }) { build_details }
  # ```
  struct Show < Garnet::Component
    # :nodoc:
    class Slot
      property child : Entity? = nil
      property seen : UInt64? = nil
      property shown : Bool? = nil
    end

    getter condition : Target(Bool)
    @template : Proc(Scope, Entity)
    @slot = Slot.new

    # The template receives the subtree's `Scope`, closed when it despawns.
    def initialize(@condition : Target(Bool), &@template : Scope -> Entity)
    end

    def self.new(condition : Proc(Bool), revision : Proc(UInt64)? = nil, &template : Scope -> Entity) : self
      new(ComputedTarget(Bool).new(revision, &condition), &template)
    end

    # Whether the subtree is spawned now.
    def shown? : Bool
      !@slot.child.nil?
    end

    # Spawns or despawns the subtree to match the condition; returns whether
    # it did either.
    def reconcile(parent : Entity) : Bool
      revision = @condition.revision
      return false if !@slot.shown.nil? && !revision.nil? && revision == @slot.seen
      @slot.seen = revision
      show = @condition.read
      return false if show == @slot.shown
      @slot.shown = show
      if show
        template = @template
        @slot.child = Components.mount(parent) { |scope| template.call(scope) }
      elsif child = @slot.child
        @slot.child = nil
        Components.unmount(parent, child)
      end
      true
    end

    # Despawns the subtree, if any.
    def close(parent : Entity) : Nil
      if child = @slot.child
        @slot.child = nil
        Components.unmount(parent, child)
      end
    end
  end

  # The current item of one `ListOf` key. The template keeps it and binds to
  # it; when the collection later holds a different item under the same key,
  # `#value` changes in place and `#revision` increments, and the child's
  # entity, state and handlers stay.
  class ListItem(T)
    getter value : T
    getter revision = 0_u64

    def initialize(@value : T)
    end

    protected def value=(value : T) : Nil
      return if value == @value
      @value = value
      @revision &+= 1
    end
  end

  # :nodoc:
  abstract class ListSource
    abstract def reconcile(parent : Entity) : Bool
    abstract def entity?(key) : Entity?
  end

  # :nodoc:
  class KeyedList(T, K) < ListSource
    @entries = {} of K => Tuple(Entity, ListItem(T))
    @seen : UInt64? = nil
    @items : Array(T)? = nil

    def initialize(@source : Target(Array(T)), @key : Proc(T, K), @template : Proc(ListItem(T), Scope, Entity))
    end

    def entity?(key) : Entity?
      key.is_a?(K) ? @entries[key]?.try(&.[0]) : nil
    end

    def reconcile(parent : Entity) : Bool
      revision = @source.revision
      return false if @items && !revision.nil? && revision == @seen
      @seen = revision
      values = @source.read
      return false if values == @items
      @items = values.dup
      keys = values.map { |value| @key.call(value) }
      raise ArgumentError.new("ListOf requires distinct keys") unless keys.uniq.size == keys.size
      next_entries = {} of K => Tuple(Entity, ListItem(T))
      added = [] of Entity
      begin
        keys.each_with_index do |id, index|
          next_entries[id] = @entries[id]? || begin
            item = ListItem(T).new(values[index])
            template = @template
            child = Components.mount(parent) { |scope| template.call(item, scope) }
            added << child
            {child, item}
          end
        end
      rescue error
        added.each { |child| Components.unmount(parent, child) }
        raise error
      end
      @entries.each { |id, (child, _)| Components.unmount(parent, child) unless next_entries.has_key?(id) }
      ordered = keys.map { |id| next_entries[id][0] }
      if parent.children.reject(&.dead?) != ordered
        ordered.each do |child|
          if owner = parent.world
            owner.reparent(child, nil)
            owner.reparent(child, parent)
          else
            parent.delete(child)
            parent << child
          end
        end
      end
      @entries = next_entries
      keys.each_with_index { |id, index| @entries[id][1].value = values[index] }
      true
    end
  end

  # Keeps the element's children in step with a collection, by key: a
  # child is spawned from the template for each new key, despawned for each
  # key that left, and moved when the order changes. Children of keys that
  # stay keep their entity, state and handlers; their `ListItem` takes the
  # new item.
  #
  # `Root#layout` reconciles before reading the element's children. With
  # *revision*, the collection is read only when that number changes;
  # without it, it is read each layout and compared with the previous one.
  #
  # ```
  # inventory << UI::ListOf.new(-> { bag.items }, key: ->(item : Item) { item.id }) do |item|
  #   row = UI::Widgets.label(UI::Label.new(item.value.name, family))
  #   row << UI::Bind.text { item.value.name }
  #   row
  # end
  # ```
  struct ListOf < Garnet::Component
    getter source : ListSource

    def initialize(@source : ListSource)
    end

    # The template receives the item and the child's `Scope`, closed when
    # the child despawns.
    def self.new(items : Target(Array(T)), *, key : Proc(T, K), &template : ListItem(T), Scope -> Entity) : self forall T, K
      new(KeyedList(T, K).new(items, key, template).as(ListSource))
    end

    def self.new(items : Proc(Array(T)), *, key : Proc(T, K), revision : Proc(UInt64)? = nil,
                 &template : ListItem(T), Scope -> Entity) : self forall T, K
      new(ComputedTarget(Array(T)).new(revision, &items), key: key, &template)
    end

    # Reconciles the children with the collection; returns whether anything changed.
    def reconcile(parent : Entity) : Bool
      @source.reconcile(parent)
    end

    # The child shown for *key*, if any.
    def entity?(key) : Entity?
      @source.entity?(key)
    end
  end
end
