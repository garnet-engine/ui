module Garnet::UI
  enum DockSide
    Center
    Left
    Right
    Top
    Bottom
  end

  record DockPanel, id : Symbol, title : Label, content : Entity,
    repositionable : Bool = true, accepts_drop : Bool = true, stackable : Bool = true,
    resize_horizontal : Bool = true, resize_vertical : Bool = true

  abstract class DockState
  end

  class DockStackState < DockState
    getter panels : Indexable(Symbol), active : Symbol
    getter? collapsed : Bool

    def initialize(panels : Enumerable(Symbol), @active, *, @collapsed = false)
      @panels = panels.to_a.dup
    end
  end

  class DockSplitState < DockState
    getter first : DockState, second : DockState, ratio : Float32?, extent : Float32?
    getter? vertical : Bool
    getter priority : SplitPriority

    def initialize(@first, @second, @ratio : Float32? = nil, @vertical = false,
                   @priority : SplitPriority = SplitPriority::None, @extent : Float32? = nil)
    end
  end

  module Widgets
    private SIDEBAR_LEFT_OPEN = Vector::Path.build do |path|
      path.move_to(0, 0); path.line_to(14, 0); path.line_to(14, 12); path.line_to(0, 12); path.close
      path.move_to(6, 2); path.line_to(6, 10); path.line_to(12, 10); path.line_to(12, 2); path.close
    end
    private SIDEBAR_LEFT_CLOSED = Vector::Path.build do |path|
      path.move_to(0, 0); path.line_to(14, 0); path.line_to(14, 12); path.line_to(0, 12); path.close
      path.move_to(2, 2); path.line_to(2, 10); path.line_to(4, 10); path.line_to(4, 2); path.close
      path.move_to(6, 2); path.line_to(6, 10); path.line_to(12, 10); path.line_to(12, 2); path.close
    end
    private SIDEBAR_RIGHT_OPEN = Vector::Path.build do |path|
      path.move_to(0, 0); path.line_to(14, 0); path.line_to(14, 12); path.line_to(0, 12); path.close
      path.move_to(2, 2); path.line_to(2, 10); path.line_to(8, 10); path.line_to(8, 2); path.close
    end
    private SIDEBAR_RIGHT_CLOSED = Vector::Path.build do |path|
      path.move_to(0, 0); path.line_to(14, 0); path.line_to(14, 12); path.line_to(0, 12); path.close
      path.move_to(2, 2); path.line_to(2, 10); path.line_to(8, 10); path.line_to(8, 2); path.close
      path.move_to(10, 2); path.line_to(10, 10); path.line_to(12, 10); path.line_to(12, 2); path.close
    end

    # A side panel button with the same states and geometry as a DockLayout.
    # Register its click action through Interactive, like any other button.
    def self.sidebar_toggle(side : DockSide, title : String, *, collapsed : Bool, test_id : String? = nil) : Entity
      layout = Layout::Style.new(width: Layout::Length.points(26_f32),
        height: Layout::Length.points(26_f32), padding: 6_f32, shrink: 0_f32)
      control = button(style: Style.new(layout: layout, clip: true, rounded_clip: false))
      control << CursorHint.new(:hand)
      control << DockToggle.new
      update_sidebar_toggle(control, side, title, collapsed: collapsed, test_id: test_id)
      control
    end

    # Refresh the indicator and accessible action together without replacing
    # the button, so a key or pointer interaction can keep its target.
    def self.update_sidebar_toggle(control : Entity, side : DockSide, title : String, *, collapsed : Bool, test_id : String? = nil) : Nil
      icon = case side
             when .left?  then collapsed ? SIDEBAR_LEFT_CLOSED : SIDEBAR_LEFT_OPEN
             when .right? then collapsed ? SIDEBAR_RIGHT_CLOSED : SIDEBAR_RIGHT_OPEN
             else              raise ArgumentError.new("A sidebar must be on the left or right")
             end
      control << Icon.new(icon, :muted)
      action = collapsed ? "Expand" : "Collapse"
      control << Semantics.new(:button, "#{action} #{title}", test_id: test_id)
    end
  end

  # A reusable workspace of tab groups and resizable splits. Panel entities
  # move between groups with their children, components and interaction intact.
  class DockLayout
    private abstract class Node
    end

    private class Tabs < Node
      getter panels : Array(Symbol)
      property active : Symbol
      property? collapsed = false

      def initialize(@panels, @active)
      end
    end

    private class Split < Node
      property first : Node, second : Node
      getter? vertical : Bool
      getter priority : SplitPriority
      # The split pane built for this node; its `Amount` / `SplitExtent` holds
      # the live ratio or pixel size (both nil while auto-sizing).
      property pane : Entity? = nil

      def initialize(@first, @second, @vertical, @ratio : Float32?,
                     @priority : SplitPriority = SplitPriority::None, @extent : Float32? = nil)
      end

      # The ratio the user left the pane at, or the initial one (nil in auto/pixel mode).
      def ratio : Float32?
        if pane = @pane
          pane[Amount]?.try(&.value)
        else
          @ratio
        end
      end

      # The non-priority pane's pixel extent for priority splits (nil in auto mode).
      def extent : Float32?
        if pane = @pane
          pane[SplitExtent]?.try(&.value)
        else
          @extent
        end
      end

      # Keeps the current ratio and pixel extent across a rebuild.
      def retain_ratio : Nil
        @ratio = ratio
        @extent = extent
      end
    end

    private record Drop, group : Tabs, panel : Symbol, side : DockSide
    private record Guide, overlay : Entity, area : Entity
    private record TabDrag, panel : Symbol, x : Float32, y : Float32 do
      def crossed_threshold?(at_x : Float32, at_y : Float32) : Bool
        (at_x - x).abs + (at_y - y).abs >= 8_f32
      end
    end

    private DIVIDER_WIDTH =  6_f32
    private RAIL_WIDTH    = 36_f32
    private CHEVRONS      = {
      DockSide::Left   => { {8, 0}, {2, 6}, {8, 12}, {10, 10}, {6, 6}, {10, 2} },
      DockSide::Right  => { {4, 0}, {10, 6}, {4, 12}, {2, 10}, {6, 6}, {2, 2} },
      DockSide::Top    => { {0, 8}, {6, 2}, {12, 8}, {10, 10}, {6, 6}, {2, 10} },
      DockSide::Bottom => { {0, 4}, {6, 10}, {12, 4}, {10, 2}, {6, 6}, {2, 2} },
    }.to_h do |side, points|
      {side, Vector::Path.build do |path|
        path.move_to(*points.first)
        points.skip(1).each { |point| path.line_to(*point) }
        path.close
      end}
    end
    private OPPOSITE = {DockSide::Left => DockSide::Right, DockSide::Right => DockSide::Left,
                        DockSide::Top => DockSide::Bottom, DockSide::Bottom => DockSide::Top}

    getter entity : Entity
    @layout : Node
    @panels : Hash(Symbol, DockPanel)
    @body : Entity?
    @mounted = {} of Symbol => Entity
    @tab_regions = {} of Tabs => Entity
    @collapsing_regions = Set(Tabs).new
    @headers = {} of Symbol => Entity
    @collapse_buttons = {} of Tabs => Tuple(Entity, DockSide)
    @sidebar_collapse_buttons = {} of Tabs => Tuple(Entity, DockSide)
    @restore_buttons = {} of Tabs => Tuple(Entity, DockSide)
    @leading_restore_targets = {} of Tabs => Array(Tabs)
    @trailing_restore_targets = {} of Tabs => Array(Tabs)
    @collapsible_groups = Set(Tabs).new
    @collapsible_panels : Set(Symbol)
    @hide_collapsed_sidebars = false
    @guides = {} of Tabs => Guide
    @badges = {} of Symbol => Badge
    @hidden_panels = Set(Symbol).new
    @drag : TabDrag?
    @dragging = false
    @preview : Drop?

    # Split tab groups made up of `collapsible_panels` get a local toggle.
    # When *hide_collapsed_sidebars* is true, left/right sidebars collapse to
    # zero width with no in-panel chevron rail (toggled from an external bar).
    def initialize(panels : Enumerable(DockPanel),
                   *, style : Style = Style.new(layout: Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32)),
                   @underlined_tabs = false, collapsible_panels : Enumerable(Symbol) = [] of Symbol,
                   @hide_collapsed_sidebars = false)
      entries = panels.to_a
      ids = entries.map(&.id)
      if ids.empty? || ids.uniq.size != ids.size || entries.map(&.content).uniq.size != ids.size ||
         entries.any? { |panel| panel.content.dead? || panel.content.world || !panel.content[Style]? }
        raise ArgumentError.new("Dock panels require unique IDs and live, unmounted UI content")
      end
      @panels = entries.to_h { |panel| {panel.id, panel} }
      @collapsible_panels = collapsible_panels.to_set
      @layout = Tabs.new(ids, ids.first)
      @entity = Widgets.panel(style)
      @entity << Bounds.new
      rebuild
    end

    def groups : Array(Array(Symbol))
      leaves(@layout).map { |group| group.panels.dup }
    end

    def snapshot : DockState
      capture(@layout)
    end

    # Cheap fingerprint of the live dock tree (panel grouping, active tabs,
    # collapsed flags, and live split ratios/extents) for auto-save detection.
    def layout_signature : UInt64
      hasher = Crystal::Hasher.new
      hash_node(@layout, hasher)
      hasher.result
    end

    def restore(state : DockState) : Nil
      replacement = parse(state)
      ids = leaves(replacement).flat_map(&.panels)
      unless ids.uniq.size == ids.size && ids.to_set == @panels.keys.to_set
        raise ArgumentError.new("Dock state must contain every registered panel exactly once")
      end
      @layout = replacement
      rebuild
    end

    # The `Garnet::Name` id of panel *id*'s tab.
    def self.tab_anchor(id : Symbol) : String
      "dock-tab:#{id}"
    end

    # The `Garnet::Name` id of the area showing panel *id*'s content.
    def self.panel_anchor(id : Symbol) : String
      "dock-panel:#{id}"
    end

    # Shows a dot on panel *id*'s tab while *fingerprint* differs from its
    # value when the panel was last shown (see `Attention`): what the panel
    # displays has changed since the user last looked.
    def badge(id : Symbol, &fingerprint : -> UInt64) : Nil
      raise ArgumentError.new("Unknown dock panel #{id}") unless @panels.has_key?(id)
      @badges[id] = Badge.new(DockLayout.panel_anchor(id), &fingerprint)
      @headers[id]?.try { |tab| tab << @badges[id] }
    end

    def select(id : Symbol) : Bool
      return false if @hidden_panels.includes?(id)
      group = leaves(@layout).find { |tabs| tabs.panels.includes?(id) }
      return false unless group
      activate(group, id)
      true
    end

    def active?(id : Symbol) : Bool
      return false if @hidden_panels.includes?(id)
      group = leaves(@layout).find { |tabs| tabs.panels.includes?(id) }
      !!group && group.active == id && !group.collapsed?
    end

    # Reports whether panel *id* is currently visible in its tab bar.
    def visible?(id : Symbol) : Bool
      @panels.has_key?(id) && !@hidden_panels.includes?(id)
    end

    # Shows or hides panel *id* (both its tab header and content slot).
    # Hiding the active panel automatically switches its group to the first
    # remaining visible panel.
    def set_visible(id : Symbol, visible : Bool) : Bool
      return false unless @panels.has_key?(id)
      changed = visible ? @hidden_panels.delete(id) : @hidden_panels.add?(id)
      return true unless changed
      if group = leaves(@layout).find { |tabs| tabs.panels.includes?(id) }
        next_active = group.active
        if !visible && next_active == id
          if fallback = group.panels.find { |panel_id| !@hidden_panels.includes?(panel_id) }
            next_active = fallback
          end
        elsif visible && @hidden_panels.includes?(next_active)
          next_active = id
        end
        activate(group, next_active, expand: false)
      end
      true
    end

    # Updates the displayed tab caption for *id* (e.g. contextual sidebar switching).
    def set_title(id : Symbol, title : Label) : Nil
      return unless panel = @panels[id]?
      @panels[id] = DockPanel.new(panel.id, title, panel.content,
        repositionable: panel.repositionable, accepts_drop: panel.accepts_drop, stackable: panel.stackable)
      if tab = @headers[id]?
        tab << Caption.new(title) unless tab.dead?
      end
    end

    def collapsed?(id : Symbol) : Bool
      group = leaves(@layout).find { |tabs| tabs.panels.includes?(id) }
      group.try(&.collapsed?) || false
    end

    # Hides a split group's contents while preserving its open size.
    def collapse(id : Symbol, collapsed : Bool) : Bool
      group = leaves(@layout).find { |tabs| tabs.panels.includes?(id) }
      return false unless group && (@collapse_buttons.has_key?(group) || @collapsible_groups.includes?(group) || legacy_lower_dock?(@layout, group))
      group.collapsed = collapsed
      activate(group, group.active, expand: false)
      true
    end

    def dock(id : Symbol, target : Symbol, side : DockSide = DockSide::Center, *, ratio = 0.5_f32) : Bool
      raise ArgumentError.new("Dock split ratio must be in 0.1..0.9") unless 0.1_f32 <= ratio <= 0.9_f32
      groups = leaves(@layout)
      source = groups.find { |group| group.panels.includes?(id) }
      destination = groups.find { |group| group.panels.includes?(target) }
      return false unless source && destination
      return self.select(id) if side.center? && source.same?(destination)
      return false unless drop_allowed?(source, id, Drop.new(destination, target, side))

      source.panels.delete(id)
      source.active = source.panels.first if source.active == id && !source.panels.empty?
      if side.center?
        destination.panels << id
        destination.active = id
      else
        created = Tabs.new([id], id)
        first, second = side.left? || side.top? ? {created, destination} : {destination, created}
        replacement = Split.new(first, second, side.top? || side.bottom?, ratio)
        @layout = replace(@layout, destination, replacement)
      end
      source.collapsed = false
      destination.collapsed = false
      @layout = prune(@layout).not_nil!
      rebuild
      true
    end

    private def drop_allowed?(source : Tabs, id : Symbol, target : Drop) : Bool
      return false unless @panels[id].repositionable && @panels[target.panel].accepts_drop
      if target.side.center?
        !source.same?(target.group) && @panels[id].stackable &&
          target.group.panels.all? { |member| @panels[member].stackable }
      else
        !source.same?(target.group) || source.panels.size > 1
      end
    end

    private def hash_node(node : Node, hasher : Crystal::Hasher) : Crystal::Hasher
      case node
      when Tabs
        hasher = node.panels.hash(hasher)
        hasher = node.active.hash(hasher)
        node.collapsed?.hash(hasher)
      when Split
        hasher = node.vertical?.hash(hasher)
        hasher = node.priority.hash(hasher)
        hasher = node.ratio.hash(hasher)
        hasher = node.extent.hash(hasher)
        hasher = hash_node(node.first, hasher)
        hash_node(node.second, hasher)
      else
        hasher
      end
    end

    private def capture(node : Node) : DockState
      case node
      when Tabs
        DockStackState.new(node.panels, node.active, collapsed: node.collapsed?)
      when Split
        DockSplitState.new(capture(node.first), capture(node.second), node.ratio, node.vertical?, node.priority, node.extent)
      else
        raise Error.new("Unknown dock node")
      end
    end

    private def parse(state : DockState) : Node
      case state
      when DockStackState
        raise ArgumentError.new("Dock stack must contain its active panel") unless state.panels.includes?(state.active)
        stack = Tabs.new(state.panels.to_a.dup, state.active)
        stack.collapsed = state.collapsed?
        stack
      when DockSplitState
        if ratio = state.ratio
          raise ArgumentError.new("Dock split ratio must be in 0.1..0.9") unless 0.1_f32 <= ratio <= 0.9_f32
        elsif state.priority.none?
          raise ArgumentError.new("Dock split requires a ratio unless a priority side is set")
        end
        if ext = state.extent
          raise ArgumentError.new("Dock split extent must be finite and nonnegative") unless ext.finite? && ext >= 0_f32
        end
        Split.new(parse(state.first), parse(state.second), state.vertical?, state.ratio, state.priority, state.extent)
      else
        raise ArgumentError.new("Unknown dock state")
      end
    end

    private def leaves(root : Node) : Array(Tabs)
      case root
      when Tabs  then [root]
      when Split then leaves(root.first) + leaves(root.second)
      else            raise Error.new("Unknown dock node")
      end
    end

    private def legacy_lower_dock?(node : Node, target : Tabs) : Bool
      @collapsible_panels.empty? && node.is_a?(Split) &&
        ((node.vertical? && node.second.same?(target)) ||
          legacy_lower_dock?(node.first, target) || legacy_lower_dock?(node.second, target))
    end

    private def replace(root : Node, target : Tabs, split : Split) : Node
      return split if root.same?(target)
      if root.is_a?(Split)
        root.first = replace(root.first, target, split)
        root.second = replace(root.second, target, split)
      end
      root
    end

    private def prune(root : Node) : Node?
      if root.is_a?(Split)
        first, second = prune(root.first), prune(root.second)
        return first || second unless first && second
        root.first, root.second = first, second
      elsif root.as(Tabs).panels.empty?
        return nil
      end
      root
    end

    private def collapsible_tabs?(group : Tabs) : Bool
      !@collapsible_panels.empty? && group.panels.all? { |id| @collapsible_panels.includes?(id) }
    end

    private def top_left_leaf(node : Node) : Tabs
      case node
      when Tabs  then node
      when Split then top_left_leaf(node.first)
      else            raise Error.new("Unknown dock node")
      end
    end

    private def top_right_leaf(node : Node) : Tabs
      case node
      when Tabs  then node
      when Split then top_right_leaf(node.vertical? ? node.first : node.second)
      else            raise Error.new("Unknown dock node")
      end
    end

    private def collect_sidebar_restore_targets(node : Node) : Nil
      return unless node.is_a?(Split)
      unless node.vertical?
        if (first = node.first.as?(Tabs)) && collapsible_tabs?(first)
          host = top_left_leaf(node.second)
          (@leading_restore_targets[host] ||= [] of Tabs) << first
        end
        if (second = node.second.as?(Tabs)) && collapsible_tabs?(second)
          host = top_right_leaf(node.first)
          (@trailing_restore_targets[host] ||= [] of Tabs) << second
        end
      end
      collect_sidebar_restore_targets(node.first)
      collect_sidebar_restore_targets(node.second)
    end

    # Marks *group*'s region as one its split pane collapses to a rail.
    private def collapsing(group : Tabs) : Nil
      @collapsing_regions << group
      @tab_regions[group]?.try { |region| StateSystem.mark(region, Collapsed, group.collapsed?) }
    end

    private def each_split(node : Node, &block : Split ->) : Nil
      if node.is_a?(Split)
        block.call(node)
        each_split(node.first, &block)
        each_split(node.second, &block)
      end
    end

    private def rebuild : Nil
      clear_drag
      @mounted.each { |id, slot| slot.delete(@panels[id].content) }
      @mounted.clear
      each_split(@layout, &.retain_ratio)
      @tab_regions.clear
      @collapsing_regions.clear
      @headers.clear
      @collapse_buttons.clear
      @sidebar_collapse_buttons.clear
      @restore_buttons.clear
      @leading_restore_targets.clear
      @trailing_restore_targets.clear
      @collapsible_groups.clear
      @guides.clear
      if previous = @body
        previous.kill!
        entity.delete(previous)
      end
      collect_sidebar_restore_targets(@layout) if @hide_collapsed_sidebars
      body = widget(@layout)
      entity << body
      owner = entity.world
      @mounted.each do |id, slot|
        content = @panels[id].content
        if owner
          owner.adopt(content, slot)
        else
          slot << content
        end
      end
      @body = body
    end

    private def widget(node : Node, side : DockSide? = nil) : Entity
      case node
      when Split
        resizable = leaves(node).all? do |group|
          group.panels.all? do |id|
            panel = @panels[id]
            node.vertical? ? panel.resize_vertical : panel.resize_horizontal
          end
        end
        first_side, second_side = node.vertical? ? {DockSide::Top, DockSide::Bottom} : {DockSide::Left, DockSide::Right}
        first = widget(node.first, first_side)
        second = widget(node.second, second_side)
        if (group = node.first.as?(Tabs)) && (@collapse_buttons.has_key?(group) || @collapsible_groups.includes?(group))
          collapsing(group)
        end
        if (group = node.second.as?(Tabs)) && (@collapse_buttons.has_key?(group) || @collapsible_groups.includes?(group) || legacy_lower_dock?(node, group))
          collapsing(group)
        end
        extent = if !node.vertical? && @hide_collapsed_sidebars
                   0_f32
                 else
                   @collapsible_panels.empty? ? 30_f32 : RAIL_WIDTH
                 end
        pane = Widgets.split_pane(first, second, node.ratio,
          vertical: node.vertical?, resizable: resizable, divider: DIVIDER_WIDTH,
          collapsed_extent: extent, priority: node.priority, extent: node.extent,
          layout: Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32))
        node.pane = pane
        pane
      when Tabs
        tabs(node, side)
      else
        raise Error.new("Unknown dock node")
      end
    end

    private def tabs(group : Tabs, side : DockSide?) : Entity
      region = Widgets.panel(Style.new(layout: Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32), clip: true))
      region << DockRegion.new
      @tab_regions[group] = region
      region << Bounds.new
      if @underlined_tabs
        bar = Widgets.panel(Style.new(layout: Layout::Style.new(direction: :row, padding: 3_f32, gap: 3_f32, align: :center, shrink: 0_f32)))
        bar << TabBar.new
      else
        bar = Widgets.panel(Style.new(layout: Layout::Style.new(direction: :row, align: :center, shrink: 0_f32)))
      end
      region << bar
      collapsible = side && collapsible_tabs?(group)
      sidebar_edge = collapsible && @hide_collapsed_sidebars && (side.try(&.left?) || side.try(&.right?))
      local_toggle = collapsible && !sidebar_edge
      @collapsible_groups.add(group) if collapsible
      leading_restores = @leading_restore_targets[group]?
      trailing_restores = @trailing_restore_targets[group]?
      has_trailing = local_toggle || (sidebar_edge && side.try(&.right?)) || (trailing_restores && !trailing_restores.empty?)

      if sidebar_edge && side.try(&.left?)
        bar << sidebar_toggle_button(group, DockSide::Left, restore: false)
      end
      if leading_restores
        leading_restores.each do |target|
          bar << sidebar_toggle_button(target, DockSide::Left, restore: true)
        end
      end

      tab_list = bar
      if has_trailing
        layout = Layout::Style.new(direction: :row, grow: 1_f32, min_width: 0_f32,
          height: Layout::Length.points(30_f32), gap: @underlined_tabs ? 3_f32 : 0_f32)
        tab_list = Widgets.panel(Style.new(layout: layout, clip: true))
        bar << tab_list
      end
      group.panels.each do |id|
        panel = @panels[id]
        slot = Widgets.panel(Style.new(layout: Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32), clip: true))
        slot << DockSlot.new
        content_style = panel.content[Style]
        if content_style.layout.height.nil? && content_style.layout.grow.zero?
          panel.content << content_style.with_layout(content_style.layout.with_grow(1_f32))
        end
        slot << Garnet::Name.new(DockLayout.panel_anchor(id))
        region << slot
        @mounted[id] = slot
        tab = Widgets.button(panel.title, Style.new(layout: Layout::Style.new(height: Layout::Length.points(30_f32), padding: 5_f32, shrink: 0_f32)))
        tab << Tab.new
        tab << UnderlinedTab.new if @underlined_tabs
        tab << Semantics.new(:tab)
        tab << Garnet::Name.new(DockLayout.tab_anchor(id))
        @badges[id]?.try { |badge| tab << badge }
        tab << Bounds.new
        tab << CursorHint.new(:hand, :move) if panel.repositionable
        tab_list << tab
        @headers[id] = tab
        bind_tab(tab, group, id)
      end
      if side && local_toggle
        bar << collapse_button(group, side)
      elsif sidebar_edge && side.try(&.right?)
        bar << sidebar_toggle_button(group, DockSide::Right, restore: false)
      elsif !collapsible && !legacy_lower_dock?(@layout, group)
        group.collapsed = false
      end
      if trailing_restores
        trailing_restores.each do |target|
          bar << sidebar_toggle_button(target, DockSide::Right, restore: true)
        end
      end
      overlay = Widgets.panel(Style.new(layout: guide_layout(nil), enabled: false))
      overlay << Scene::Components::Z.new(-1_f32)
      area = Widgets.panel
      overlay << area
      region << overlay
      @guides[group] = Guide.new(overlay, area)
      activate(group, group.active, expand: false)
      region
    end

    private def sidebar_toggle_button(group : Tabs, side : DockSide, *, restore : Bool) : Entity
      button = Widgets.sidebar_toggle(side, @panels[group.active].title.text, collapsed: restore,
        test_id: "toggle:#{group.active}")
      state = button[Interactive].state
      state.on(:click) do |event|
        event.defer { collapse(group.active, !group.collapsed?); nil }
      end
      if restore
        @restore_buttons[group] = {button, side}
      else
        @sidebar_collapse_buttons[group] = {button, side}
      end
      sync_sidebar_toggle(group)
      button
    end

    private def sync_sidebar_toggle(group : Tabs) : Nil
      active = group.active
      title = @panels[active].title.text
      collapsed = group.collapsed?
      if control = @sidebar_collapse_buttons[group]?
        button, side = control
        unless button.dead?
          Widgets.update_sidebar_toggle(button, side, title, collapsed: false, test_id: "toggle:#{active}")
        end
      end
      if control = @restore_buttons[group]?
        button, side = control
        unless button.dead?
          button << button[Style].with_display(collapsed)
          Widgets.update_sidebar_toggle(button, side, title, collapsed: true, test_id: "toggle:#{active}")
        end
      end
    end

    private def collapse_button(group : Tabs, side : DockSide) : Entity
      layout = Layout::Style.new(width: Layout::Length.points(26_f32),
        height: Layout::Length.points(30_f32), padding: 7_f32, shrink: 0_f32)
      button = Widgets.button(style: Style.new(layout: layout))
      button << DockCollapse.new
      button << CursorHint.new(:hand)
      button[Interactive].state.on(:click) do |event|
        event.defer { collapse(group.active, !group.collapsed?); nil }
      end
      @collapse_buttons[group] = {button, side}
      button
    end

    private def activate(group : Tabs, active : Symbol, *, expand = true) : Nil
      group.collapsed = false if expand
      group.active = active
      collapsed = group.collapsed?
      if @collapsing_regions.includes?(group) && (region = @tab_regions[group]?)
        StateSystem.mark(region, Collapsed, collapsed)
      end
      hide_tabs = false
      if control = @collapse_buttons[group]?
        button, side = control
        hide_tabs = collapsed && (side.left? || side.right?)
        button << Icon.new(CHEVRONS[collapsed ? OPPOSITE[side] : side], :muted)
        button << Semantics.new(:button, "#{collapsed ? "Expand" : "Collapse"} #{@panels[active].title.text}")
      end
      sync_sidebar_toggle(group)
      group.panels.each do |id|
        hidden = @hidden_panels.includes?(id)
        slot = @mounted[id]
        slot << slot[Style].with_display(id == active && !collapsed && !hidden)
        tab = @headers[id]
        tab << tab[Style].with_display(!hide_tabs && !hidden)
        decorate_tab(id, id == active && !hidden)
      end
    end

    # Marks a tab active (`Current`) or as the drop target of a dragged
    # panel (`DropTarget`); stylesheets give those their look.
    private def decorate_tab(id : Symbol, active : Bool) : Nil
      tab = @headers[id]
      target = !!((preview = @preview) && preview.side.center? && preview.panel == id)
      StateSystem.mark(tab, DropTarget, target)
      StateSystem.mark(tab, Current, active && !target)
    end

    private def bind_tab(tab : Entity, group : Tabs, id : Symbol) : Nil
      state = tab[Interactive].state
      state.on(:click) { |event| event.defer { activate(group, id) } }
      return unless @panels[id].repositionable
      state.on(:pointer_down) do |event|
        clear_drag
        @drag = TabDrag.new(id, event.x, event.y)
      end
      state.on(:pointer_move) do |event|
        next unless state.pressed? && (drag = @drag) && drag.panel == id
        @dragging ||= drag.crossed_threshold?(event.x, event.y)
        show_drop(drop_target(group, id, event.x, event.y)) if @dragging
      end
      state.on(:pointer_up) do |event|
        next unless (drag = @drag) && drag.panel == id
        if @dragging || drag.crossed_threshold?(event.x, event.y)
          event.prevent_default
          if target = drop_target(group, id, event.x, event.y)
            event.defer { dock(id, target.panel, target.side); nil }
          end
        end
        clear_drag
      end
      state.on(:pointer_cancel) { |_event| clear_drag }
    end

    private def clear_drag : Nil
      @drag = nil
      @dragging = false
      show_drop(nil)
    end

    private def show_drop(target : Drop?) : Nil
      previous = @preview
      return if previous == target
      @preview = target
      if previous
        guide = @guides[previous.group].overlay
        guide << guide[Style].with_display(false)
        decorate_tab(previous.panel, previous.panel == previous.group.active) if previous.side.center?
      end
      return unless target
      side = target.side
      guide = @guides[target.group]
      guide.overlay << guide.overlay[Style].with_layout(guide_layout(side))
      half = Layout::Length.percent(50_f32)
      full = Layout::Length.percent(100_f32)
      width = side.left? || side.right? ? half : full
      height = side.top? || side.bottom? ? half : full
      guide.area << Style.new(layout: Layout::Style.new(width: width, height: height))
      if side.center?
        StateSystem.mark(guide.area, DockGuide, false)
        guide.area << Semantics.new(:status, "Stack with #{@panels[target.panel].title.text}")
        decorate_tab(target.panel, target.panel == target.group.active)
      else
        StateSystem.mark(guide.area, DockGuide, true)
        guide.area << Semantics.new(:status, "Split #{side.to_s.downcase}")
      end
    end

    private def guide_layout(side : DockSide?) : Layout::Style
      full = Layout::Length.percent(100_f32)
      vertical = side.try { |edge| edge.top? || edge.bottom? }
      far_edge = side.try { |edge| edge.right? || edge.bottom? }
      Layout::Style.new(width: full, height: full, absolute: true, display: !side.nil?, padding: 3_f32,
        direction: vertical ? Layout::Direction::Column : Layout::Direction::Row,
        justify: far_edge ? Layout::Justify::End : Layout::Justify::Start)
    end

    private def contains?(bounds : Layout::Rect, x : Float32, y : Float32) : Bool
      bounds.x <= x < bounds.x + bounds.width && bounds.y <= y < bounds.y + bounds.height
    end

    private def drop_target(source : Tabs, id : Symbol, x : Float32, y : Float32) : Drop?
      return unless (workspace = @entity[Bounds]?.try(&.rect)) && contains?(workspace, x, y)
      nearest = nil.as(Drop?)
      nearest_distance = DIVIDER_WIDTH
      @tab_regions.each do |group, region|
        next unless bounds = region[Bounds]?.try(&.rect)
        if contains?(bounds, x, y)
          if label = group.panels.find { |panel| @headers[panel][Bounds]?.try(&.rect).try { |rect| contains?(rect, x, y) } }
            target = Drop.new(group, label, :center)
          else
            u, v = (x - bounds.x) / bounds.width, (y - bounds.y) / bounds.height
            distance, edge = { {u, DockSide::Left}, {1_f32 - u, DockSide::Right},
                              {v, DockSide::Top}, {1_f32 - v, DockSide::Bottom} }.min_by(&.[0])
            target = Drop.new(group, group.active, distance < 0.24_f32 ? edge : DockSide::Center)
          end
          return target if drop_allowed?(source, id, target)
          return nil
        end

        if gap = divider_edge(bounds, x, y)
          distance, edge = gap
          target = Drop.new(group, group.active, edge)
          if distance <= nearest_distance && drop_allowed?(source, id, target)
            nearest = target
            nearest_distance = distance
          end
        end
      end
      nearest
    end

    private def divider_edge(bounds : Layout::Rect, x : Float32, y : Float32) : Tuple(Float32, DockSide)?
      if bounds.y <= y < bounds.y + bounds.height
        x < bounds.x ? {bounds.x - x, DockSide::Left} : {x - bounds.x - bounds.width, DockSide::Right}
      elsif bounds.x <= x < bounds.x + bounds.width
        y < bounds.y ? {bounds.y - y, DockSide::Top} : {y - bounds.y - bounds.height, DockSide::Bottom}
      end
    end
  end
end
