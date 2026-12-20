module Garnet::UI
  # Opt-in diagnostics for a Router. Snapshots omit the live widget tree,
  # event payloads, field contents and deferred callbacks.
  class DispatchTrace
    record Node, name : String?, test_id : String? do
      def self.snapshot(entity : Entity)
        new(entity[Garnet::Name]?.try(&.value), entity[Semantics]?.try(&.test_id))
      end
    end

    record Handler, node : Node, phase : Phase, capture : Bool, duration : Time::Span,
      stopped : Bool, prevented : Bool, failed : Bool

    record Entry, sequence : UInt64, kind : EventKind, path : Array(Node),
      local_position : Tuple(Float32, Float32)?, handlers : Array(Handler),
      duration : Time::Span, stopped : Bool, prevented : Bool, failed : Bool

    getter revision = 0_u64
    getter? paused = false
    setter paused : Bool
    @entries = Deque(Entry).new

    def initialize(@limit : Int32 = 100, @moves : Bool = false)
      raise ArgumentError.new("Trace limit must be positive") unless @limit > 0
    end

    def entries : Array(Entry)
      @entries.to_a
    end

    def clear : Nil
      @entries.clear
      @revision &+= 1
    end

    protected def begin_event(kind, region)
      return if paused? || (!@moves && (kind.pointer_move? || kind.drag_over?))
      Pending.new(self, region.path.map { |entity| Node.snapshot(entity) })
    end

    protected def append(event, path, handlers, duration, failed)
      @revision &+= 1
      @entries.shift if @entries.size == @limit
      @entries << Entry.new(@revision, event.kind, path, event.local_position, handlers,
        duration, event.stopped?, event.default_prevented?, failed)
    end

    # Each dispatch owns its timing and snapshots, even if a listener detaches
    # the target, changes the router's trace or raises an exception.
    class Pending
      @started = Time.instant
      @handlers = [] of Handler

      def initialize(@owner : DispatchTrace, @path : Array(Node))
      end

      def invoke(subscription, event, capture)
        node = Node.snapshot(event.current_target)
        start = Time.instant
        failed = false
        begin
          subscription.call(event)
        rescue error
          failed = true
          raise error
        ensure
          @handlers << Handler.new(node, event.phase, capture, Time.instant - start,
            event.stopped?, event.default_prevented?, failed)
        end
      end

      def finish(event, failed)
        @owner.append(event, @path, @handlers, Time.instant - @started, failed)
      end
    end
  end
end
