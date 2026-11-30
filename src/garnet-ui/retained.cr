module Garnet::UI
  # Keys are identity-based so independently authored components can use the same value type.
  abstract class ContextKey
  end

  class Context(T) < ContextKey
  end

  class Scope
    private abstract class Value
    end

    private class Entry(T) < Value
      getter value : T

      def initialize(@value)
      end
    end

    @cleanup = [] of Proc(Nil)
    @owned_scopes = [] of Scope
    @values = {} of ContextKey => Value
    getter? closed = false

    def initialize(@parent : Scope? = nil)
    end

    def provide(key : Context(T), value : T) : Nil forall T
      check
      @values[key] = Entry(T).new(value)
    end

    def fetch(key : Context(T)) : T forall T
      check
      if value = @values[key]?
        value.as(Entry(T)).value
      elsif parent = @parent
        parent.fetch(key)
      else
        raise KeyError.new("The UI context has no value in this scope")
      end
    end

    def bind(source : Signals::Readable(T), &block : T ->) : Nil forall T
      check
      watch = Signals.watch(source) { |value, _| block.call(value) }
      on_close { watch.close }
      block.call(source.get)
    end

    protected def own(scope : Scope) : Nil
      check
      @owned_scopes << scope
      on_close { scope.close }
    end

    def on_close(&block : ->) : Nil
      check
      @cleanup << block
    end

    def close : Nil
      return if @closed
      @closed = true
      @timers.each &.close
      @timers.clear
      @frame_callbacks.clear
      @owned_scopes.clear
      error = nil
      @cleanup.reverse_each do |cleanup|
        begin
          cleanup.call
        rescue exception
          error ||= exception
        end
      end
      @cleanup.clear
      @values.clear
      raise error if error
    end

    private def check : Nil
      raise ClosedError.new("UI component scope is closed") if @closed
    end
  end

  struct Retained < Garnet::Component
    getter scope : Scope

    def initialize(@scope)
    end
  end

  struct Modal < Garnet::Component
  end

  module Components
    def self.mount(parent : Entity, &build : Scope -> Entity) : Entity
      scope = Scope.new(inherited_scope(parent))
      begin
        node = build.call(scope)
        raise ArgumentError.new("A retained UI component must return a new widget root") if node.parent || node.world || node.dead?
        node[Retained]?.try { |retained| scope.own(retained.scope) }
        node << Retained.new(scope)
        parent << node
        node
      rescue error
        scope.close
        raise error
      end
    end

    # Bind a conditional branch under a retained parent. The inactive branch is destroyed.
    def self.show(parent : Entity, scope : Scope, visible : Signals::Readable(Bool), &build : Scope -> Entity) : Nil
      branch = nil.as(Entity?)
      scope.bind(visible) do |should_show|
        if should_show
          branch ||= mount(parent, &build)
        elsif active = branch
          branch = nil
          discard(parent, active)
        end
      end
      scope.on_close do
        if active = branch
          discard(parent, active)
        end
      end
    end

    # Rebuild a fragment when the supplied value changes.
    def self.dynamic(parent : Entity, source : Signals::Readable(T), *, style : Style = Style.new,
                     &build : Scope, T -> Entity) : Entity forall T
      container = mount(parent) { Widgets.panel(style) }
      branch = nil.as(Entity?)
      container[Retained].scope.bind(source) do |value|
        replacement = mount(container) { |scope| build.call(scope, value) }
        previous = branch
        branch = replacement
        discard(container, previous) if previous
      end
      container
    end

    # Keys retain entities, local state, and handlers across updates and moves.
    def self.for_each(parent : Entity, items : Signals::Readable(Array(T)), *,
                      key : Proc(T, K), style : Style = Style.new,
                      &build : Scope, Signals::Readable(T) -> Entity) : Entity forall T, K
      list = mount(parent) { Widgets.panel(style) }
      entries = {} of K => Tuple(Entity, Signals::State(T))
      list[Retained].scope.bind(items) do |values|
        keys = values.map { |value| key.call(value) }
        raise ArgumentError.new("Retained UI lists require distinct keys") unless keys.uniq.size == keys.size
        next_entries = {} of K => Tuple(Entity, Signals::State(T))
        added = [] of Entity
        begin
          keys.each_with_index do |id, index|
            next_entries[id] = entries[id]? || begin
              state = Signals::State(T).new(values[index])
              child = mount(list) { |scope| build.call(scope, state) }
              added << child
              {child, state}
            end
          end
        rescue error
          added.each &.kill!
          raise error
        end
        entries.each { |id, (child, _)| child.kill! unless next_entries.has_key?(id) }
        ordered = keys.map { |id| next_entries[id][0] }
        if list.children.to_a != ordered
          ordered.each do |child|
            if owner = list.world
              owner.reparent(child, nil)
              owner.reparent(child, list)
            else
              list.delete(child)
              list << child
            end
          end
        end
        entries = next_entries
        Signals.batch do
          keys.each_with_index { |id, index| entries[id][1].set(values[index]) }
        end
      end
      list
    end

    private def self.discard(parent : Entity, branch : Entity) : Nil
      branch[Retained]?.try(&.scope.close)
    ensure
      branch.kill!
      parent.delete(branch)
    end

    private def self.inherited_scope(parent : Entity) : Scope?
      node = parent.as(Entity?)
      while entity = node
        if retained = entity[Retained]?
          return retained.scope
        end
        node = entity.parent
      end
      nil
    end
  end
end
