module Garnet::UI
  # A pending `Scope#after` or `Scope#interval` callback.
  class Timer
    protected property due : Time::Span
    @callback : Proc(Nil)?

    protected def initialize(@due, @period : Time::Span?, @callback)
    end

    # Stops the timer so its callback never runs again. Repeated calls have
    # no effect. A one-shot timer closes itself after it fires.
    def close : Nil
      @callback = nil
    end

    # Reports whether `#close` has run (or a one-shot timer has fired).
    def closed? : Bool
      @callback.nil?
    end

    # Older name for `#close`.
    @[Deprecated("Use `#close`")]
    def cancel : Nil
      close
    end

    # Reports whether the timer will still fire; the inverse of `#closed?`.
    def active? : Bool
      !@callback.nil?
    end

    protected def fire : Nil
      return unless callback = @callback
      if period = @period
        @due += period
      else
        close
      end
      callback.call
    end
  end

  class Scope
    @elapsed = Time::Span.zero
    @timers = [] of Timer
    @frame_callbacks = [] of Proc(Time::Span, Nil)

    def on_frame(&block : Time::Span ->) : Nil
      check
      @frame_callbacks << block
    end

    def after(delay : Time::Span, &block : ->) : Timer
      schedule(delay, nil, block)
    end

    def interval(period : Time::Span, &block : ->) : Timer
      schedule(period, period, block)
    end

    protected def needs_frame? : Bool
      !closed? && (!@frame_callbacks.empty? || @timers.any?(&.active?) || @owned_scopes.any?(&.needs_frame?))
    end

    protected def advance(delta : Time::Span) : Nil
      return if closed?
      advance_timers(delta)
      @frame_callbacks.dup.each do |callback|
        break if closed?
        callback.call(delta)
      end
      @owned_scopes.dup.each &.advance(delta)
    end

    private def advance_timers(delta : Time::Span) : Nil
      return if @timers.empty?
      deadline = @elapsed + delta
      scheduled = @timers.dup
      while timer = scheduled.min_by? { |entry| entry.active? ? entry.due : Time::Span::MAX }
        break unless timer.active?
        break if timer.due > deadline
        @elapsed = {timer.due, @elapsed}.max
        timer.fire
      end
    ensure
      if deadline
        @elapsed = deadline
        @timers.select!(&.active?)
      end
    end

    private def schedule(delay : Time::Span, period : Time::Span?, callback : Proc(Nil)) : Timer
      check
      raise ArgumentError.new("Timer delay must be positive") unless delay > Time::Span.zero
      timer = Timer.new(@elapsed + delay, period, callback)
      @timers << timer
      timer
    end
  end
end
