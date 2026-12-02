module Garnet::UI
  # Keeps `Hovered`, `Pressed`, `Focused` and `Disabled` on interactive
  # elements in step with their interaction state, for stylesheets.
  module StateSystem
    def self.run(world : World) : Nil
      changes = [] of Tuple(Entity, Interaction, Bool)
      world.query(Interactive) do |entity, interactive|
        changes << {entity, interactive.state, entity[Style]?.try(&.enabled?) != false}
      end
      changes.each do |(entity, state, enabled)|
        mark(entity, Hovered, state.hovered.get)
        mark(entity, Pressed, state.pressed.get)
        mark(entity, Focused, state.focused.get)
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

  # Brings every `Bound` value up to date (see `ValueBinding#sync`).
  module BindingSystem
    def self.run(world : World) : Nil
      bindings = [] of Binding
      world.query(Bound) { |_, bound| bindings << bound.binding }
      bindings.each(&.sync)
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

  # Applies each `Styles` sheet to its entity and descendants: every
  # component the matching rules call for is added when missing, and
  # components the sheet added are replaced or removed as matches change.
  # Components set any other way are left alone.
  module StyleSystem
    private record Scope, sheet : StyleSheet, depth : Int32

    def self.run(world : World) : Nil
      roots = [] of Entity
      world.query(Styles) { |entity, _| roots << entity }
      roots.each do |entity|
        apply(entity) unless styled_ancestor?(entity)
      end
    end

    # Styles the subtree under *entity* by the `Styles` on it and its
    # descendants (the sheets of its ancestors don't apply).
    def self.apply(entity : Entity) : Nil
      visit(entity, [] of Scope)
    end

    private def self.styled_ancestor?(entity : Entity) : Bool
      node = entity.parent
      while node
        return true if node[Styles]?
        node = node.parent
      end
      false
    end

    private def self.visit(entity : Entity, scopes : Array(Scope)) : Nil
      return if entity.dead?
      if styles = entity[Styles]?
        scope = Scope.new(styles.sheet, scopes.size)
        scopes = styles.isolated? ? [scope] : scopes + [scope]
      end
      style(entity, scopes)
      entity.children.each { |child| visit(child, scopes) }
    end

    # The components the matching rules call for, by type, with the
    # innermost sheet, then the most specific rule, then the latest, winning.
    private def self.wanted(entity : Entity, scopes : Array(Scope)) : Hash(String, StyleValue)
      matched = [] of Tuple(Int32, Int32, Int32, StyleSheet::Rule)
      scopes.each do |scope|
        scope.sheet.rules.each do |rule|
          matched << {scope.depth, rule.selector.specificity, rule.order, rule} if rule.selector.matches?(entity)
        end
      end
      values = {} of String => StyleValue
      matched.sort_by! { |(depth, specificity, order, _)| {depth, specificity, order} }
      matched.each { |(_, _, _, rule)| rule.values.each { |value| values[value.type] = value } }
      values
    end

    private def self.style(entity : Entity, scopes : Array(Scope)) : Nil
      styled = entity[Styled]?
      return if scopes.empty? && styled.nil?
      wanted = scopes.empty? ? {} of String => StyleValue : wanted(entity, scopes)
      applied = styled.try(&.applied) || {} of String => StyleValue
      before = applied.size
      wanted.each { |type, value| place(entity, type, value, applied) }
      applied.reject! do |type, owned|
        next false if wanted.has_key?(type)
        owned.remove.call(entity) if owned.get.call(entity) == owned.value
        true
      end
      entity << Styled.new(applied) if styled.nil? && (applied.size > 0 || before > 0)
    end

    # Puts *value* on *entity* unless it is there already or a component
    # of its type was set some other way.
    private def self.place(entity : Entity, type : String, value : StyleValue, applied : Hash(String, StyleValue)) : Nil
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
  # `ui.bindings` (`Bound` values), `ui.attention` (`Changed` and `Badged`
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
      schedule.add(:prepare_render, -100, name: "ui.styles") { |scheduled, _| StyleSystem.run(scheduled) }
    end
  end
end
