module Garnet::UI
  # One instrumented Root#layout pass. The trace stores identifiers and
  # durations only, so a retained sample cannot keep a widget tree alive.
  class LayoutTrace
    enum Picture
      Hidden
      Empty
      Cached
      Recorded
    end

    # These intervals are already included in the widget's sync time.
    record BindingTiming, label : String, duration : Time::Span, changed : Bool

    record Entry, node : DispatchTrace::Node, sync : Time::Span,
      paint : Time::Span = Time::Span.zero, picture : Picture = Picture::Hidden,
      bindings : Array(BindingTiming)? = nil do
      def total : Time::Span
        sync + paint
      end
    end

    # Nested sync calls finish before their parent. The difference in the
    # running total is exactly the time already attributed to descendants.
    record Start, instant : Time::Instant, nested : Time::Span

    @entries = {} of UInt64 => Entry
    getter sync = Time::Span.zero
    getter paint = Time::Span.zero
    getter solve = Time::Span.zero

    def entries : Array(Entry)
      @entries.values
    end

    protected def reset : Nil
      @entries.clear
      @sync = @paint = @solve = Time::Span.zero
    end

    protected def start : Start
      Start.new(Time.instant, @sync)
    end

    protected def synced(entity : Entity, started : Start, bindings : Array(BindingTiming)?) : Nil
      elapsed = (Time.instant - started.instant) - (@sync - started.nested)
      @sync += elapsed
      @entries[entity.object_id] = Entry.new(DispatchTrace::Node.snapshot(entity), elapsed, bindings: bindings)
    end

    protected def solved(started : Time::Instant) : Nil
      @solve += Time.instant - started
    end

    protected def painted(entity : Entity, started : Time::Instant, status : Picture) : Nil
      elapsed = Time.instant - started
      @paint += elapsed
      key = entity.object_id
      @entries[key] = @entries[key].copy_with(paint: elapsed, picture: status)
    end
  end
end
