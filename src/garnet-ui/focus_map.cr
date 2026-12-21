module Garnet::UI
  # One presented frame. Edges describe changes of focus, excluding adjustments
  # within a widget and destinations that would require running a reveal callback.
  class DirectionalFocusMap
    getter routes : Hash(Entity, Hash(FocusDirection, Entity))
    getter entry : Entity?

    getter unreachable : Set(Entity)

    def initialize(@entry, @routes)
      @unreachable = find_unreachable
    end

    # A reachable virtual list may expose other destinations on the next frame.
    # We cannot prove any control unreachable in that case.
    private def find_unreachable : Set(Entity)
      remaining = routes.keys.to_set
      start = entry || return remaining
      pending = [start]
      while node = pending.pop?
        next unless remaining.delete(node)
        return Set(Entity).new if node[FocusReveal]?
        pending.concat(routes[node].values)
      end
      remaining
    end
  end

  class Router
    # Inspect without dispatching input, moving focus or revealing virtual rows.
    # Building all spatial edges takes quadratic time. Use for diagnostics only.
    def directional_focus_map : DirectionalFocusMap
      routes = {} of Entity => Hash(FocusDirection, Entity)
      frame = @frame || return DirectionalFocusMap.new(nil, routes)
      candidates = focus_candidates(frame)
      start = candidates.find(&.same?(@focused)) || candidates.first?
      candidates.each do |source|
        node = source.entity
        edges = routes[node] = {} of FocusDirection => Entity
        FocusDirection.each do |direction|
          next if directional_control(node, direction)
          target = linked_target(frame, source, direction)
          target ||= spatial_target(candidates, source, direction) unless node[FocusReveal]?
          edges[direction] = target.entity if target
        end
      end
      DirectionalFocusMap.new(start.try(&.entity), routes)
    end

    private def directional_control(node, direction)
      horizontal = direction.left? || direction.right?
      control = horizontal ? node[TreeBranch]? : (node[CommandPaletteControl]? || node[NumericInput]?)
      return control if control
      if divider = node[SplitDivider]?
        return divider if divider.vertical? != horizontal
      end
      node[RangeControl]? if horizontal
    end

    private def linked_target(frame, focused, direction)
      links = focused.entity[FocusNeighbors]? || return
      id = links.targets[direction.to_s.downcase]? || return
      neighbor = region_for_focus_id(frame, id) || return
      neighbor if frame.visible_bounds(neighbor)
    end

    private def focus_candidates(frame)
      frame.eligible_interactive_regions.select do |region|
        frame.valid?(region) && region.interaction.try(&.focusable?) && frame.visible_bounds(region)
      end
    end

    private def spatial_target(candidates, focused, direction)
      return candidates.first? unless focused
      center_x, center_y = focused.center
      best = Float64::INFINITY
      chosen = nil.as(Region?)
      candidates.each do |candidate|
        x, y = candidate.center
        dx, dy = x - center_x, y - center_y
        forward, across = case direction
                          in .left?  then {-dx, dy}
                          in .right? then {dx, dy}
                          in .up?    then {-dy, dx}
                          in .down?  then {dy, dx}
                          end
        next if forward <= 0
        score = forward.to_f64 + across.to_f64 ** 2 / forward
        if score < best
          best = score
          chosen = candidate
        end
      end
      chosen
    end
  end
end
