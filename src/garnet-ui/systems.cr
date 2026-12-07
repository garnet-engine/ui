module Garnet::UI
  # Keeps `Hovered`, `Pressed`, `Focused` and `Disabled` on interactive
  # elements in step with their interaction state, for stylesheets.
  module StateSystem
    def self.run(world : World) : Nil
      changes : Array(Tuple(Entity, Interaction, Bool))? = nil
      world.query(Interactive) do |entity, interactive|
        state = interactive.state
        enabled = entity[Style]?.try(&.enabled?) != false
        if state.hovered? != !entity[Hovered]?.nil? ||
           state.pressed? != !entity[Pressed]?.nil? ||
           state.focused? != !entity[Focused]?.nil? ||
           (!enabled) != !entity[Disabled]?.nil?
          (changes ||= [] of Tuple(Entity, Interaction, Bool)) << {entity, state, enabled}
        end
      end
      changes.try &.each do |(entity, state, enabled)|
        mark(entity, Hovered, state.hovered?)
        mark(entity, Pressed, state.pressed?)
        mark(entity, Focused, state.focused?)
        mark(entity, Disabled, !enabled)
      end
    end

    # Adds or removes the *marker* component so it is present exactly when *on*.
    def self.mark(entity : Entity, marker : T.class, on : Bool) : Nil forall T
      present = !entity[T]?.nil?
      if on && !present
        entity << T.new
      elsif !on && present
        entity.delete(T)
      end
    end
  end

  # Syncs every `Bind` in a World (see `ValueSync`, `Apply`,
  # `ValueBinding`), early in the frame so systems after it and layout see
  # bound values. `Root#layout` syncs its nodes again, which costs a
  # revision comparison when nothing changed.
  module BindingSystem
    def self.run(world : World) : Nil
      bound = [] of Tuple(Entity, Bind)
      world.query(Bind) { |entity, bind| bound << {entity, bind} }
      bound.each { |(entity, bind)| bind.sync(entity) }
    end
  end

  # Gives elements `Changed` and `Badged` from the root's `Attention`
  # ledger and the elements its last layout showed.
  module AttentionSystem
    def self.run(root : Root, elapsed : Time::Span) : Nil
      frame = root.frame || return
      attention = root.attention
      attention.observe(frame.elements.map { |(_, id, fingerprint, _)| {id, fingerprint} },
        frame.badges.map { |(_, badge, fingerprint)| {badge.watch, fingerprint} }, elapsed)
      frame.elements.each do |(entity, id, _, _)|
        next if entity.dead? || entity[Changed]?
        if remaining = attention.remaining(id)
          entity << Changed.new
          entity.expire(Changed, after: remaining, clock: :real)
        end
      end
      frame.badges.each do |(entity, badge, _)|
        StateSystem.mark(entity, Badged, attention.dot?(badge.watch)) unless entity.dead?
      end
    end
  end

  # Applies each `Styles` sheet to its entity and descendants. Every
  # component the matching rules call for is added when missing, and the
  # components the sheet added are replaced or removed as matches change.
  # Components set any other way are left alone.
  #
  # Matching is a `Garnet::SelectorTracker` per `Styles`, so each frame
  # restyles only the elements whose matches changed: something gained or
  # lost a marker or state, moved, or came under or left a sheet. The
  # cascade is per element: the sheets over it from outermost to innermost
  # (stopping at an isolated one), each sheet's rules least specific first,
  # later components of a type replacing earlier ones.
  class StyleSystem
    private record Scope, sheet : StyleSheet, tracker : Garnet::SelectorTracker(Array(StyleValue))

    @scopes = {} of Entity => Scope

    def run(world : World) : Nil
      present = {} of Entity => Styles
      world.query(Styles) { |entity, styles| present[entity] = styles }
      restyle = Set(Entity).new
      @scopes.reject! do |entity, scope|
        next false if present[entity]?.try(&.sheet).same?(scope.sheet)
        scope.tracker.each_matched { |member, _| restyle << member }
        scope.tracker.close
        true
      end
      present.each do |entity, styles|
        scope = @scopes[entity]? || begin
          rules = styles.sheet.rules.map { |rule| {rule.selector, rule.values} }
          @scopes[entity] = Scope.new(styles.sheet, Garnet::SelectorTracker(Array(StyleValue)).new(world, entity, rules))
        end
        restyle.concat(scope.tracker.update)
      end
      restyle.each { |entity| style(entity) }
    end

    # Stops every tracker.
    def close : Nil
      @scopes.each_value(&.tracker.close)
      @scopes.clear
    end

    # The components the rules over *entity* call for, by type.
    private def wanted(entity : Entity) : Hash(String, StyleValue)
      scopes = [] of Scope
      node = entity
      while node
        if node[Styles]? && (scope = @scopes[node]?)
          scopes << scope
          break if node[Styles].isolated?
        end
        node = node.parent
      end
      values = {} of String => StyleValue
      scopes.reverse_each do |over|
        over.tracker.matches(entity).each { |rule| rule.value.each { |value| values[value.type] = value } }
      end
      values
    end

    private def style(entity : Entity) : Nil
      return if entity.dead?
      wanted = wanted(entity)
      styled = entity[Styled]?
      return if wanted.empty? && styled.nil?
      applied = styled.try(&.applied) || {} of String => StyleValue
      wanted.each { |type, value| place(entity, type, value, applied) }
      applied.reject! do |type, owned|
        next false if wanted.has_key?(type)
        owned.remove.call(entity) if owned.get.call(entity) == owned.value
        true
      end
      entity << Styled.new(applied) if styled.nil? && !applied.empty?
    end

    # Puts *value* on *entity* unless it is there already or a component
    # of its type was set some other way.
    private def place(entity : Entity, type : String, value : StyleValue, applied : Hash(String, StyleValue)) : Nil
      current = value.get.call(entity)
      return if current && current == value.value
      owned = applied[type]?
      return if current && !(owned && current == owned.value)
      entity << value.value
      applied[type] = value
    end
  end

  # Installs the UI's systems in a world, in `PrepareRender` before
  # `ui.layout`: `ui.states` (interaction to state components),
  # `ui.bindings` (every `Bind`), `ui.attention` (`Changed` and `Badged`
  # from *root*'s last layout) and `ui.styles` (stylesheets). `Changed`
  # expires through `Garnet::Expiry`, so the world also runs the gameplay
  # timers. `UI::Plugin` installs these; a host that lays out its own
  # `Root` installs them directly and advances the world's schedule each
  # frame before laying out.
  class Systems
    include Garnet::Plugin

    getter root : Root

    def initialize(@root : Root)
    end

    def build(world : World) : Nil
      Garnet::Gameplay.install(world)
      schedule = world.schedule
      schedule.add(:prepare_render, -400, name: "ui.states") { |scheduled, _| StateSystem.run(scheduled) }
      schedule.add(:prepare_render, -300, name: "ui.bindings") { |scheduled, _| BindingSystem.run(scheduled) }
      schedule.add(:prepare_render, -200, name: "ui.attention") { |_, seconds| AttentionSystem.run(@root, seconds.to_f64.seconds) }
      styles = StyleSystem.new
      schedule.add(:prepare_render, -100, name: "ui.styles") { |scheduled, _| styles.run(scheduled) }
    end
  end
end
