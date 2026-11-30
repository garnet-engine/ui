module Garnet::UI
  module Transitions
    def self.box(scope : Scope, entity : Entity, styles : Signals::Readable(BoxStyle), duration : Time::Span,
                 &theme : -> Theme) : Nil
      animate(scope, styles, duration, ->(style : BoxStyle) { entity << style; nil }) do |from, to, amount|
        from.interpolate(to, amount.to_f32, theme.call)
      end
    end

    def self.icon(scope : Scope, entity : Entity, colors : Signals::Readable(Paint), duration : Time::Span,
                  &theme : -> Theme) : Nil
      path = entity[Icon].path
      animate(scope, colors, duration, ->(paint : Paint) { entity << Icon.new(path, paint); nil }) do |from, to, amount|
        if amount >= 1
          to
        else
          BoxStyle.mix_paint(from, to, amount.to_f32, theme.call) || to
        end
      end
    end

    private def self.animate(scope : Scope, source : Signals::Readable(T), duration : Time::Span,
                             publish : Proc(T, Nil), &interpolate : T, T, Float64 -> T) : Nil forall T
      raise ArgumentError.new("Transition duration must be positive") unless duration > Time::Span.zero
      visible = Signals::State(T).new(source.get)
      active = nil.as(Animation::Tween(T)?)
      scope.bind(visible, &publish)
      scope.bind(source) do |to|
        active = Animation::Tween(T).new(visible, visible.get, to, duration, &interpolate) if to != visible.get || active
      end
      scope.on_frame do |delta|
        if tween = active
          tween.advance(delta)
          active = nil if tween.finished? && active.same?(tween)
        end
      end
    end
  end
end
