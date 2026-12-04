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

    # Despawns *branch*, a child of *parent* that `mount` built, closing its scope.
    def self.unmount(parent : Entity, branch : Entity) : Nil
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
