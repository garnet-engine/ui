module Garnet::UI
  # Animates paint toward a target over a scope's clock: each frame the
  # target is pulled (cheaply, when it has a revision), a change starts a
  # tween from what is shown now, and the tween's value is written to the
  # entity while it runs.
  module Transitions
    def self.box(scope : Scope, entity : Entity, styles : Target(BoxStyle), duration : Time::Span,
                 &theme : -> Theme) : Nil
      animate(scope, styles, duration, ->(style : BoxStyle) { entity << style; nil }) do |from, to, amount|
        from.interpolate(to, amount.to_f32, theme.call)
      end
    end

    def self.icon(scope : Scope, entity : Entity, colors : Target(Paint), duration : Time::Span,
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

    private def self.animate(scope : Scope, source : Target(T), duration : Time::Span,
                             publish : Proc(T, Nil), &interpolate : T, T, Float64 -> T) : Nil forall T
      raise ArgumentError.new("Transition duration must be positive") unless duration > Time::Span.zero
      visible = target = source.read
      seen = source.revision
      publish.call(visible)
      active = nil.as(Animation::Tween(T)?)
      scope.on_frame do |delta|
        revision = source.revision
        if revision.nil? || revision != seen
          seen = revision
          to = source.read
          if to != target
            target = to
            active = Animation::Tween(T).new(visible, to, duration, &interpolate)
          end
        end
        if tween = active
          tween.advance(delta)
          unless tween.value == visible
            visible = tween.value
            publish.call(visible)
          end
          active = nil if tween.finished?
        end
      end
    end
  end
end
