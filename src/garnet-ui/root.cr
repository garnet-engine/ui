require "./layout_trace"

module Garnet::UI
  record AccessibilityNode, entity : Entity, role : Role, label : String?, value : String?, bounds : Layout::Rect, enabled : Bool, focused : Bool,
    test_id : String? = nil

  # A transformed rectangle, shared by hit testing and ancestor clipping.
  class Region
    getter entity : Entity, matrix : Garnet::Math::Mat4, width : Float32, height : Float32
    @path : Array(Entity)?
    @parent : Region?
    @clips : Array(Region)
    getter? eligible : Bool
    protected getter interaction : Interaction?
    protected getter text_field : TextFieldFrame?
    protected getter raw_clips : Array(Region)

    def initialize(@entity, @matrix, @width, @height, path : Array(Entity), clips : Array(Region), @eligible, @text_field = nil,
                   corners : Corners = BoxStyle::SQUARE, *, copy : Bool = true)
      @corners = BoxStyle.fit_corners(corners, @width, @height)
      @path = copy ? path.dup : path
      @parent = nil
      @clips = copy ? clips.dup : clips
      @raw_clips = @clips
      @interaction = @entity[Interactive]?.try(&.state)
    end

    protected def initialize(@entity, @matrix, @width, @height, parent : Region?, clips : Array(Region), @eligible, @text_field = nil,
                             corners : Corners = BoxStyle::SQUARE)
      @corners = BoxStyle.fit_corners(corners, @width, @height)
      @path = nil
      @parent = parent
      @clips = clips
      @raw_clips = @clips
      @interaction = @entity[Interactive]?.try(&.state)
    end

    protected def raw_path : Array(Entity)
      @path ||= begin
        chain = [] of Entity
        cur : Region? = self
        while r = cur
          chain << r.entity
          cur = r.parent_region
        end
        chain.reverse!
        chain
      end
    end

    protected def parent_region : Region?
      @parent
    end

    def path : Array(Entity)
      raw_path.dup
    end

    def clips : Array(Region)
      @clips.dup
    end

    def contains?(x : Float32, y : Float32) : Bool
      point = local(x, y)
      return false unless point && 0 <= point[0] < width && 0 <= point[1] < height
      tl, tr, br, bl = @corners
      x, y = point
      corners = { {tl, tl - x, tl - y}, {tr, x - (width - tr), tr - y},
                 {br, x - (width - br), y - (height - br)}, {bl, bl - x, y - (height - bl)} }
      corners.none? { |(r, dx, dy)| dx > 0 && dy > 0 && dx*dx + dy*dy > r*r }
    end

    protected def local(x : Float32, y : Float32) : Tuple(Float32, Float32)?
      m = matrix
      a, b, c, d = m[0, 0], m[1, 0], m[0, 1], m[1, 1]
      determinant = a*d - b*c
      return unless determinant.finite? && determinant.abs > 1e-12
      dx, dy = x - m[0, 3], y - m[1, 3]
      local_x = (d*dx - c*dy)/determinant
      local_y = (a*dy - b*dx)/determinant
      {local_x, local_y}
    end

    protected def center : Tuple(Float32, Float32)
      matrix.transform(width * 0.5_f32, height * 0.5_f32)
    end

    protected def bounds : Layout::Rect
      a, b, c, d = matrix.transform(0_f32, 0_f32), matrix.transform(width, 0_f32), matrix.transform(0_f32, height), matrix.transform(width, height)
      left, right = {a[0], b[0], c[0], d[0]}.minmax
      top, bottom = {a[1], b[1], c[1], d[1]}.minmax
      Layout::Rect.new(left, top, right - left, bottom - top)
    end
  end

  # Captures the drawing, layout boxes, and interaction geometry from one layout.
  #
  # Render `#drawing` and pass the same frame to `Router#present` so the visible
  # interface and hit testing use the same geometry.
  class Frame
    # Returns the backend-independent drawing for this layout.
    getter drawing : Graphics::Drawing
    getter width : Float32, height : Float32
    protected getter entries : Array(Region)
    protected getter interactive_regions : Array(Region)
    protected getter eligible_interactive_regions : Array(Region)
    protected getter root : Entity
    protected getter modal : Entity?
    # The `Attention` decorations drawn over the UI, already part of `#drawing`.
    # The `Glow` and `Dot` decorations drawn over the UI, already part of `#drawing`.
    getter decorations : Graphics::Drawing?
    # The visible elements with an `Garnet::Name`: entity, id, fingerprint and bounds.
    getter elements : Array(Tuple(Entity, String, UInt64?, Layout::Rect))
    # Every element with a `Badge` (visible or not), with its current fingerprint.
    getter badges : Array(Tuple(Entity, Badge, UInt64))
    @by_entity : Hash(Entity, Region)?

    def initialize(@root, @drawing, @entries, @boxes : Hash(Entity, Layout::Rect), @width, @height,
                   @scroll_limits = {} of Entity => Float32, @accessibility = [] of AccessibilityNode,
                   @modal : Entity? = nil, @decorations : Graphics::Drawing? = nil,
                   @elements = [] of Tuple(Entity, String, UInt64?, Layout::Rect),
                   @badges = [] of Tuple(Entity, Badge, UInt64))
      @interactive_regions = [] of Region
      @eligible_interactive_regions = [] of Region
      @entries.each do |region|
        if region.interaction
          @interactive_regions << region
          @eligible_interactive_regions << region if region.eligible?
        end
      end
    end

    protected def region_for(entity : Entity) : Region?
      map = @by_entity ||= begin
        index = Hash(Entity, Region).new(initial_capacity: @entries.size)
        @entries.each { |region| index[region.entity] = region }
        index
      end
      map[entity]?
    end

    # Returns the layout box for *entity*, raising `KeyError` if it is absent.
    def box(entity : Entity) : Layout::Rect
      @boxes[entity]
    end

    # Returns a copy of the visible accessibility node list.
    def accessibility : Array(AccessibilityNode)
      @accessibility.dup
    end

    # Finds visible entities matching every supplied accessibility criterion.
    def find(*, role : Role? = nil, label : String? = nil, test_id : String? = nil) : Array(Entity)
      @accessibility.compact_map do |node|
        node.entity if (!role || role == node.role) && (!label || label == node.label) && (!test_id || test_id == node.test_id)
      end
    end

    protected def visible_bounds(region : Region) : Layout::Rect?
      Frame.clipped_bounds(region, width, height)
    end

    protected def self.clipped_bounds(region : Region, width : Float32, height : Float32) : Layout::Rect?
      left, top, right, bottom = 0_f32, 0_f32, width, height
      region.raw_clips.each do |clip|
        bounds = clip.bounds
        left, top = {left, bounds.x}.max, {top, bounds.y}.max
        right, bottom = {right, bounds.x + bounds.width}.min, {bottom, bounds.y + bounds.height}.min
      end
      bounds = region.bounds
      left, top = {left, bounds.x}.max, {top, bounds.y}.max
      right, bottom = {right, bounds.x + bounds.width}.min, {bottom, bounds.y + bounds.height}.min
      Layout::Rect.new(left, top, right - left, bottom - top) if left < right && top < bottom
    end

    # Returns the maximum vertical scroll offset of *entity* in layout units.
    def scroll_limit(entity : Entity) : Float32
      @scroll_limits[entity]? || 0_f32
    end

    # Accumulate local layout boxes rather than reading painted coordinates.
    # Several Tab events may arrive before the next layout. Carry only the
    # part shown by each inner viewport into its enclosing scroll view.
    protected def reveal_focus(target : Region) : Nil
      return if @scroll_limits.empty?
      path = target.raw_path
      rect = box(target.entity)
      top = rect.y
      bottom = top + rect.height
      (path.size - 2).downto(0) do |index|
        parent = path[index]
        area = box(parent)
        if scroll = parent[Scroll]?
          height = area.height
          return if height <= 0
          position = scroll.position
          offset = if top < position.offset || bottom - top > height
                     top
                   else
                     {position.offset, bottom - height}.max
                   end
          position.offset = offset.clamp(0_f32, scroll_limit(parent))
          top = {0_f32, top - position.offset}.max
          bottom = {height, bottom - position.offset}.min
          return if top >= bottom
        end
        top += area.y
        bottom += area.y
      end
    end

    # Height inside the nearest scrolling viewport, before its vertical
    # crop. Preserve clips inside the row, including those on cell templates.
    # Returns nil for elements outside a scrollable region.
    def scroll_content_height(entity : Entity) : Float32?
      region = region_for(entity) || return
      bounds = region.bounds
      top, bottom = bounds.y, bounds.y + bounds.height
      region.raw_clips.reverse_each do |clip|
        return {bottom - top, 0_f32}.max if scroll_limit(clip.entity) > 0
        rect = clip.bounds
        top = {top, rect.y}.max
        bottom = {bottom, rect.y + rect.height}.min
      end
      nil
    end

    protected def valid?(region : Region) : Bool
      return false unless region.eligible?
      expected = region.interaction
      return false if expected.nil? || expected.closed?
      state = region.entity[Interactive]?.try(&.state)
      return false unless state && state.same?(expected)
      edit = region.entity[Editable]?.try(&.field)
      return false unless edit.same?(region.text_field.try(&.field))
      live_path?(region)
    end

    private def live_path?(region : Region) : Bool
      return false unless region.eligible?
      path = region.raw_path
      return false unless path.first.same?(root)
      if modal = @modal
        return false unless path.includes?(modal)
      end
      in_world = !root.world.nil?
      path.each_with_index do |entity, index|
        style = entity[Style]?
        return false if entity.dead? || !style || !style.visible? || !style.enabled? || !style.layout.display?
        if index > 0
          parent = path[index - 1]
          if in_world && entity.world
            return false unless entity.parent.same?(parent)
          else
            return false unless parent.children.includes?(entity)
          end
        end
      end
      true
    end

    protected def dismissible : Region?
      entries.reverse_each.find { |region| region.eligible? && region.entity[Dismissible]? && live_path?(region) }
    end

    protected def scroll_path(x : Float32, y : Float32) : Array(Entity)
      return [] of Entity unless x >= 0 && x < width && y >= 0 && y < height
      entries.reverse_each do |region|
        if region.eligible? && region.contains?(x, y) && region.raw_clips.all?(&.contains?(x, y)) && live_path?(region)
          return region.path
        end
      end
      [] of Entity
    end

    # The interactive target under a pointer in frame coordinates, after
    # clipping, transforms, modal filtering and paint order.
    def pointer_target(x : Float32, y : Float32) : Entity?
      hit(x, y).try(&.entity)
    end

    protected def hit(x : Float32, y : Float32) : Region?
      return nil unless x >= 0 && x < width && y >= 0 && y < height
      @eligible_interactive_regions.reverse_each do |region|
        next unless region.contains?(x, y) && region.raw_clips.all?(&.contains?(x, y))
        return region if valid?(region)
      end
      nil
    end

    protected def attached?(entity : Entity) : Bool
      return false if entity.dead? || root.dead?
      return true if entity.same?(root)
      # World-attached trees maintain direct parent links: walk up in O(depth)
      # with zero allocations instead of scanning the full UI tree.
      if owner = root.world
        return false unless entity.world.same?(owner)
        current : Entity? = entity
        steps = 0
        while node = current
          return true if node.same?(root)
          return false if node.dead?
          steps += 1
          return false if steps > 256
          current = node.parent
        end
        return false
      end
      pending = [root]
      seen = Set(Entity).new
      until pending.empty?
        current = pending.pop
        next if current.dead? || !seen.add?(current)
        return true if current.same?(entity)
        return false if seen.size > 10_000
        pending.concat(current.children)
      end
      false
    end
  end

  # Owns layout and retained UI state for a tree of entities.
  #
  # Advance retained state with `#advance`, then generate a frame with `#layout`.
  # Close the root when its UI tree is retired.
  class Root
    private EMPTY_DRAWING  = Graphics::Drawing.adopt([] of Graphics::DrawingOp)
    private EMPTY_REGIONS  = [] of Region
    private EMPTY_ENTITIES = [] of Entity

    private record PictureCacheKey,
      width : Float32,
      height : Float32,
      insets : ContentInsets,
      writing_direction : Layout::WritingDirection,
      background : Garnet::Color?,
      decoration : BoxStyle?,
      theme_id : UInt64,
      art_id : UInt64,
      rich_id : UInt64,
      label_id : UInt64,
      foreground : (Garnet::Color | Symbol)?,
      icon_path_id : UInt64,
      icon_paint : Paint?,
      selected_state : Int8,
      range_fraction : Float32,
      progress_fraction : Float32,
      field_hash : UInt64

    getter entity : Entity
    property theme : Theme
    # Optional shared MSDF glyph atlas (or per-font cache) used to render
    # `Label` and `RichLabel` captions on the GPU instead of CPU vector glyph
    # tessellation.
    property msdf_atlas : MsdfAtlasSource?
    # What elements looked like when last seen; see `Attention`.
    getter attention = Attention.new
    # The frame laid out most recently.
    getter frame : Frame?
    @animating = false
    @fading = false
    @owned = Set(Interaction).new
    @owned_scratch = Set(Interaction).new
    @scopes = Set(Scope).new
    @advance_pending = [] of Entity
    @advance_seen = Set(Entity).new
    @advance_scopes = Set(Scope).new
    @child_scratch = [] of Array(Entity)
    @clips = {} of Entity => Graphics::Primitive
    @clip_keys = {} of Entity => Tuple(Float32, Float32, Corners, Bool)
    @pictures = {} of Entity => Tuple(PictureCacheKey, Graphics::Drawing)
    @active_scratch = Set(Entity).new
    private record GridViewport, list : Entity, depth : Int32, displayed : Bool, shown : Bool,
      direction : Layout::WritingDirection, layout : Layout::Style
    @grid_children = {} of Entity => Array(Entity)
    @grid_viewports = [] of GridViewport
    @path_stack = [] of Entity
    @bounds = [] of Entity
    @last_entries_size = 0
    @last_accessibility_size = 0
    @last_elements_size = 0
    @last_badges_size = 0
    @layout_tree = Layout::Tree(Entity).new
    # Extracts each frame's drawing; built once, since it sets up its
    # drawable list on construction.
    @scene = Scene.new
    @closed = false
    @advancing = false

    # Returns incremental Yoga layout statistics from the most recent `#layout` pass.
    def layout_stats : Layout::TreeStats
      @layout_tree.last_stats
    end

    # Wraps the UI tree rooted at *entity* and assigns its default *theme*.
    def initialize(@entity, @theme = Theme.dark,
                   @msdf_atlas : MsdfAtlasSource? = nil,
                   *, msdf_text : Bool = false)
      @msdf_atlas = MsdfAtlasCache.new if msdf_text && @msdf_atlas.nil?
    end

    # Reports whether retained scopes found in the last layout or advance have clock work.
    def needs_frame? : Bool
      @scopes.any?(&.needs_frame?) || @fading || @animating
    end

    # Advances retained scopes by a nonnegative *delta* and closes removed scopes.
    #
    # Call from the UI owner's clock. The method rejects recursive advancement.
    def advance(delta : Time::Span) : Nil
      raise ClosedError.new("UI root is closed") if @closed
      raise ArgumentError.new("UI advancement cannot be negative") if delta < Time::Span.zero
      raise Error.new("UI advancement is not reentrant") if @advancing
      @advancing = true
      begin
        pending = @advance_pending
        pending.clear
        pending << entity
        seen = @advance_seen
        seen.clear
        scopes = @advance_scopes
        scopes.clear
        until pending.empty?
          node = pending.pop
          next if node.dead? || !seen.add?(node)
          node[Motion]?.try(&.player.advance(node, delta))
          node[Retained]?.try { |retained| scopes << retained.scope }
          node.children.reverse_each { |child| pending << child }
        end
        @scopes.each { |scope| scope.close unless scopes.includes?(scope) }
        @scopes, @advance_scopes = scopes, @scopes
        @advance_scopes.clear
        @scopes.each &.advance(delta)
      ensure
        @advancing = false
      end
    end

    # Lays out the tree at *width* by *height* layout units and extracts a `Frame`.
    #
    # A positive *pixel_scale* rounds layout to physical pixels. All UI descendants
    # require a `Style`. The frame is ready for rendering and `Router#present`.
    # Before a node's children are read, its `Bind`ings sync, its `Shown` and
    # `LabelText` are applied, its `Show` and `ListOf` reconcile and its
    # `BeforeLayout` callback runs.
    def layout(width : Float32, height : Float32, *, pixel_scale = 0_f32, writing_direction : Layout::WritingDirection = Layout::WritingDirection::LTR, trace : LayoutTrace? = nil) : Frame
      raise ClosedError.new("UI root is closed") if @closed
      trace.try(&.reset)
      active = @active_scratch
      active.clear
      @grid_viewports.clear
      @layout_tree.begin_sync
      sync_node = uninitialized Proc(Entity, Int32, Bool, Bool, Bool, Layout::WritingDirection, Tuple(Float32, Float32))
      sync_node = ->(entity : Entity, depth : Int32, parent_vertical : Bool, displayed : Bool, shown : Bool, inherited : Layout::WritingDirection) : Tuple(Float32, Float32) do
        sync_start = trace.try(&.start)
        if depth > 64 || active.size >= 10_000
          raise ArgumentError.new("UI depth/node limit exceeded (depth=#{depth}, nodes=#{active.size})")
        end
        raise ArgumentError.new("UI hierarchy cycle or multiple parents") unless active.add?(entity)
        timings = derive(entity, trace)
        style = entity[Style]? || raise ArgumentError.new("Every UI descendant requires a UI Style")
        if entity[Graphics::Components::Mask]? || entity[Graphics::Components::Viewport]? || entity[Graphics::Components::Surface]? || entity[Graphics::Components::Pattern]?
          raise ArgumentError.new("UI input through masks/viewports is not supported")
        end
        if entity[Graphics::Components::Clip]? && !style.clip? && !entity[Scroll]? && !entity[Editable]?
          clip = entity[Graphics::Components::Clip]
          if @clips[entity]?.try(&.same?(clip.primitive))
            entity.delete(Graphics::Components::Clip)
            @clips.delete(entity)
            @clip_keys.delete(entity)
          else
            raise ArgumentError.new("UI owns rectangle Clip components")
          end
        end
        if rows = entity[VirtualRows]?
          rows.update(entity[Scroll].position)
        end
        live = entity[LiveRows]?
        if live && !live.responsive?
          live.update(entity, entity[Scroll].position)
        end
        entity[BeforeLayout]?.try(&.callback.call)
        node_shown = shown && style.visible? && style.layout.display?
        if player = entity[Motion]?.try(&.player)
          player.prepare_layout(entity, node_shown) if player.clip.layout?
        end
        node_layout = layout_of(entity, style, player)
        direction = node_layout.writing_direction || inherited
        node_displayed = displayed && node_layout.display?
        # Collection viewports have a zero flex basis and zero minimum height.
        # Resolve their width before building variable-column rows. Reuse the
        # retained child list so an unchanged viewport needs no new Yoga solve.
        responsive = live.try(&.responsive?)
        horizontal_dir = node_layout.direction.row? || node_layout.direction.row_reverse?
        child_parent_vertical = !horizontal_dir
        raw_children = entity.children
        live_children = if responsive || raw_children.empty?
                          EMPTY_ENTITIES
                        else
                          while @child_scratch.size <= depth
                            @child_scratch << [] of Entity
                          end
                          list = @child_scratch[depth]
                          list.clear
                          raw_children.each { |child| list << child unless child.dead? }
                          list
                        end
        vis_count = 0
        sum_w = 0_f32
        max_w = 0_f32
        sum_h = 0_f32
        max_h = 0_f32
        live_children.each do |child|
          cw, ch = sync_node.call(child, depth + 1, child_parent_vertical, node_displayed, node_shown, direction)
          next unless node_displayed
          cstyle = child[Style]
          clayout = layout_of(child, cstyle)
          next if !clayout.display? || clayout.absolute?
          vis_count += 1
          ow = cw + MinExtent.margin_extent(clayout, false, direction)
          oh = ch + MinExtent.margin_extent(clayout, true)
          sum_w += ow
          max_w = ow if ow > max_w
          sum_h += oh
          max_h = oh if oh > max_h
        end
        my_min_w, my_min_h = if !node_displayed
                               {0_f32, 0_f32}
                             else
                               insets = ContentInsets.resolve(node_layout, direction)
                               chrome_wrapper = !entity[DockRegion]?.nil? || !entity[DockSlot]?.nil? || !entity[SplitPane]?.nil?
                               if vis_count > 0
                                 cw_content = (horizontal_dir && !node_layout.wrap?) ? (sum_w + node_layout.gap * (vis_count - 1)) : max_w
                                 ch_content = (!horizontal_dir && !node_layout.wrap?) ? (sum_h + node_layout.gap * (vis_count - 1)) : max_h
                                 has_w = true
                                 has_h = true
                               else
                                 cw_content, has_w = MinExtent.leaf_content(entity, node_layout, false)
                                 ch_content, has_h = MinExtent.leaf_content(entity, node_layout, true)
                               end
                               mw = MinExtent.resolve_axis(
                                 cw_content, has_w, insets.horizontal, node_layout.min_width, node_layout.width,
                                 node_layout.max_width, node_layout.shrink, chrome_wrapper, !parent_vertical
                               )
                               mh = MinExtent.resolve_axis(
                                 ch_content, has_h, insets.vertical, node_layout.min_height, node_layout.height,
                                 node_layout.max_height, node_layout.shrink, chrome_wrapper, parent_vertical
                               )
                               {mw, mh}
                             end
        # A vertical scroller has a bounded viewport, but the flex basis of
        # each child must include all its wrapped lines. Otherwise a nested
        # panel can overflow its measured box and cover its next sibling.
        effective_layout = !horizontal_dir && entity[Scroll]? ? node_layout.with_overflow(:scroll) : node_layout
        if node_displayed && depth > 0 && vis_count > 0 && !node_layout.absolute? &&
           entity[SplitPane]?.nil? && entity[DockRegion]?.nil? && entity[DockSlot]?.nil?
          if !parent_vertical && node_layout.min_width.nil? &&
             (node_layout.width.nil? || node_layout.width.try(&.percent?)) && my_min_w > 0_f32
            effective_layout = effective_layout.with_min_width(my_min_w)
          elsif parent_vertical && node_layout.min_height.nil? &&
                (node_layout.height.nil? || node_layout.height.try(&.percent?)) && my_min_h > 0_f32
            effective_layout = effective_layout.with_min_height(my_min_h)
          end
        end
        measure = nil.as(Proc(Layout::Constraints, Layout::Size)?)
        measure_key = nil.as(UInt64?)
        keep_measure = false
        if rich = entity[RichCaption]?.try(&.label)
          measure_key = rich.object_id
          if @layout_tree.measure_key?(entity) == measure_key
            keep_measure = true
          else
            measure = ->(constraints : Layout::Constraints) { rich.measure(constraints) }
          end
        elsif label = entity[Caption]?.try(&.label)
          measure_key = label.object_id
          if @layout_tree.measure_key?(entity) == measure_key
            keep_measure = true
          else
            measure = ->(constraints : Layout::Constraints) { label.measure(constraints) }
          end
        end
        if responsive
          @grid_viewports << GridViewport.new(entity, depth, node_displayed, node_shown, direction, effective_layout)
          live_children = @grid_children[entity]? || EMPTY_ENTITIES
        end
        @layout_tree.sync(entity, effective_layout, live_children, measure, measure_key, keep_measure: keep_measure)
        trace.try(&.synced(entity, sync_start, timings)) if sync_start
        {my_min_w, my_min_h}
      end
      begin
        sync_node.call(entity, 0, true, true, true, writing_direction)
        unless @grid_viewports.empty?
          measure_start = Time.instant if trace
          measured = @layout_tree.calculate_view(entity, width, height, pixel_scale: pixel_scale, writing_direction: writing_direction)
          trace.try(&.solved(measure_start)) if measure_start
          @grid_viewports.each do |grid|
            list = grid.list
            list[LiveRows].update(list, list[Scroll].position, measured[list])
            children = @grid_children[list] ||= [] of Entity
            children.clear
            list.children.each do |child|
              next if child.dead?
              sync_node.call(child, grid.depth + 1, true, grid.displayed, grid.shown, grid.direction)
              children << child
            end
            @layout_tree.sync(list, grid.layout, children)
          end
        end
      ensure
        @child_scratch.each(&.clear)
        @grid_viewports.clear
      end
      @grid_children.reject! { |list, _| !active.includes?(list) } unless @grid_children.empty?
      @layout_tree.prune(active)
      solve_start = Time.instant if trace
      raw_boxes = @layout_tree.calculate_view(entity, width, height, pixel_scale: pixel_scale, writing_direction: writing_direction)
      trace.try(&.solved(solve_start)) if solve_start
      boxes, hidden_overlays = place_overlays(raw_boxes, width, height, writing_direction)
      entries = Array(Region).new(@last_entries_size)
      accessibility = Array(AccessibilityNode).new(@last_accessibility_size)
      scroll_limits = {} of Entity => Float32
      observed_bounds = {} of Entity => Layout::Rect?
      elements = Array(Tuple(Entity, String, UInt64?, Layout::Rect)).new(@last_elements_size)
      badges = Array(Tuple(Entity, Badge, UInt64)).new(@last_badges_size)
      decorated = [] of Tuple(Entity, Layout::Rect)
      modal = nil.as(Entity?)
      path_stack = @path_stack
      path_stack.clear
      @animating = false
      publish = uninitialized Proc(Entity, Region?, Garnet::Math::Mat4, Array(Region), Bool, Bool, Float32, Layout::WritingDirection, Nil)
      publish = ->(entity : Entity, parent_region : Region?, parent : Garnet::Math::Mat4, clips : Array(Region), visible : Bool, enabled : Bool, parent_scroll : Float32, inherited : Layout::WritingDirection) do
        style = entity[Style]
        box = boxes[entity]
        visible = visible && style.visible? && style.layout.display? && !entity.dead? && !hidden_overlays.includes?(entity)
        enabled = enabled && style.enabled?
        check_outputs(entity)
        published = entity[Published]?
        motion = entity[Motion]?.try(&.player)
        layout = layout_of(entity, style, motion)
        direction = layout.writing_direction || inherited
        insets = ContentInsets.resolve(layout, direction)
        geometry = Box.new(box, insets, direction)
        entity << geometry unless entity[Box]? == geometry
        if motion
          motion.observe(entity, visible) unless visible && motion.clip.layout?
          if visible
            motion.transform(entity, box)
            @animating ||= motion.playing?
          end
        end
        placement = Scene::Components::Placement.new(box.x, box.y - parent_scroll)
        if !visible
          hidden_unchanged = published && published.placement == placement && !published.visible && published.drawing.same?(EMPTY_DRAWING)
          unless hidden_unchanged
            entity << placement unless published && published.placement == placement
            entity << Scene::Components::Visibility.new(false) if published.nil? || published.visible
            entity << Graphics::Components::Picture.new(EMPTY_DRAWING) unless published && published.drawing.same?(EMPTY_DRAWING)
            entity << Published.new(placement, false, EMPTY_DRAWING)
          end
          observed_bounds[entity] = nil if entity[Bounds]?
          if badge = entity[Badge]?
            badges << {entity, badge, badge.fingerprint.call}
          end
          path_stack.push(entity)
          if entity[Interactive]?
            entries << Region.new(entity, Garnet::Math::Mat4.identity, box.width, box.height, path_stack.dup, EMPTY_REGIONS, false, copy: false)
          end
          entity.children.each do |child|
            next if child.dead?
            publish.call(child, nil, Garnet::Math::Mat4.identity, EMPTY_REGIONS, false, false, 0_f32, direction)
          end
          path_stack.pop
        else
          entity << placement unless published && published.placement == placement
          entity << Scene::Components::Visibility.new(true) unless published && published.visible
          world = parent * placement.matrix
          if affine = entity[Scene::Components::Affine]?
            world = world * affine.matrix
          end
          if transform = entity[Scene::Components::Transform]?
            world = world * transform.matrix
          end
          path_stack.push(entity)
          modal = entity if enabled && entity[Modal]?
          content_width = box.width - insets.horizontal
          content_height = box.height - insets.vertical
          edit = entity[Editable]?.try(&.field)
          selected = entity[Selected]?
          range = entity[RangeControl]?
          progress = entity[ProgressIndicator]?
          decoration = entity[BoxStyle]?
          decoration = motion.decoration(decoration, style.background, theme) if motion
          field = edit.try do |editable|
            focused = entity[Interactive]?.try(&.state.focused?) || false
            editable.frame({content_width, 1_f32}.max, {content_height, 1_f32}.max, insets.left, focused, insets.top)
          end
          region = Region.new(entity, world, box.width, box.height, parent_region, clips, enabled, field,
            decoration.try(&.corners) || BoxStyle::SQUARE)
          entries << region
          if entity[Bounds]?
            observed_bounds[entity] = Frame.clipped_bounds(region, width, height)
          end
          collect_attention(entity, region, true, width, height, elements, badges, decorated)
          if (semantics = entity[Semantics]?) && (bounds = Frame.clipped_bounds(region, width, height))
            label = semantics.label || entity[Caption]?.try(&.label.text) || entity[RichCaption]?.try(&.label.plain_text)
            focused = region.interaction.try(&.focused?) || false
            value = edit.try(&.buffer.text) || entity[TextInputHost]?.try(&.handler.value_text) || entity[KeyInputHost]?.try(&.handler.value_text) || selected.try(&.value(entity)) || range.try(&.value(entity).to_s) || progress.try(&.value(entity))
            if semantics.role.tab? && (checked = entity[Checked]?)
              value = checked.value ? "On" : "Off"
            end
            accessibility << AccessibilityNode.new(entity, semantics.role, label, value, bounds, enabled, focused, semantics.test_id)
          end
          scroll = entity[Scroll]?
          child_clips = clips
          if style.clip? || scroll || edit
            clip_region = region
            corners = decoration ? decoration.corners : BoxStyle::SQUARE
            rounded_clip = style.rounded_clip? && corners != BoxStyle::SQUARE && box.width > 0 && box.height > 0
            if decoration && corners != BoxStyle::SQUARE && !style.rounded_clip?
              clip_region = Region.new(entity, world, box.width, box.height, parent_region, clips, enabled)
            end
            clip_key = {box.width, box.height, rounded_clip ? corners : BoxStyle::SQUARE, rounded_clip}
            existing_clip = @clips[entity]?
            if existing_clip && @clip_keys[entity]? == clip_key &&
               entity[Graphics::Components::Clip]?.try(&.primitive.same?(existing_clip))
              # Reuse unchanged clip primitive without allocating or mutating ECS.
            else
              clip = if rounded_clip && decoration
                       Vector::Shape.new(decoration.shape(box.width, box.height), Garnet::Color::WHITE).as(Graphics::Primitive)
                     else
                       Graphics::RectangleClip.new(box.width, box.height).as(Graphics::Primitive)
                     end
              entity << Graphics::Components::Clip.new(clip)
              @clips[entity] = clip
              @clip_keys[entity] = clip_key
            end
            child_clips = Array(Region).new(clips.size + 1)
            child_clips.concat(clips)
            child_clips << clip_region
          end
          backdrop = entity[CenterOverlay]?.try(&.backdrop)
          paint = entity[ContentPaint]?
          art = entity[Picture]?.try(&.drawing)
          rich = entity[RichCaption]?.try(&.label)
          label = entity[Caption]?.try(&.label)
          icon = entity[Icon]?
          foreground = entity[Foreground]?.try(&.color)
          cacheable = backdrop.nil? && paint.nil?
          paint_start = Time.instant if trace
          reused = false
          picture = if cacheable
                      selected_state = if sel = selected
                                         checked = sel.checked?(entity)
                                         sel.switch? ? (checked ? 4_i8 : 3_i8) : (checked ? 2_i8 : 1_i8)
                                       else
                                         0_i8
                                       end
                      range_fraction = range ? range.fraction(entity) : -1_f32
                      progress_fraction = progress ? progress.fraction(entity) : -1_f32
                      field_hash = field ? field.cache_hash : 0_u64
                      pic_key = PictureCacheKey.new(
                        box.width, box.height, insets, direction, style.background, decoration, @theme.object_id,
                        art ? art.object_id : 0_u64,
                        rich ? rich.object_id : 0_u64,
                        label ? label.object_id : 0_u64,
                        foreground,
                        icon ? icon.path.object_id : 0_u64,
                        icon ? icon.paint : nil,
                        selected_state,
                        range_fraction,
                        progress_fraction,
                        field_hash,
                      )
                      if (cached_pic = @pictures[entity]?) && cached_pic[0] == pic_key
                        reused = true
                        cached_pic[1]
                      else
                        recorded = if decoration.nil? && style.background.nil? && art.nil? && rich.nil? && label.nil? && icon.nil? &&
                                      selected.nil? && range.nil? && progress.nil? && field.nil?
                                     EMPTY_DRAWING
                                   else
                                     Graphics::Drawing.record do |canvas|
                                       if decoration
                                         decoration.paint(canvas, box.width, box.height, theme, style.background)
                                       elsif color = style.background
                                         if box.width > 0 && box.height > 0
                                           canvas.save do
                                             canvas.scale(box.width, box.height)
                                             canvas.draw_mesh(Graphics::Drawing::QUAD,
                                               Graphics::Material.new(Graphics::TextureRegion.new(Graphics::Drawing.white), tint: color))
                                           end
                                         end
                                       end
                                       if content_width > 0 && box.height > 0 && (art || rich || label || icon || selected || range || progress || field)
                                         canvas.translate(insets.left, insets.top)
                                         canvas.draw(art) if art
                                         indicator_width = selected.try { |control| control.draw(canvas, entity, content_width, content_height, theme) } || 0_f32
                                         canvas.translate(indicator_width, 0_f32) if indicator_width > 0 && direction.ltr?
                                         if range
                                           range.draw(canvas, entity, content_width, content_height)
                                         elsif progress
                                           progress.draw(canvas, entity, content_width, content_height, theme)
                                         elsif field
                                           field.draw(canvas)
                                         elsif rich
                                           color = foreground.try { |token| theme.resolve(token).as(Garnet::Color) } || rich.color
                                           link_color = theme.color?(:primary) || Garnet::Color.new(0.25_f32, 0.55_f32, 0.95_f32, 1_f32)
                                           canvas.draw(rich.drawing({content_width - indicator_width, 1_f32}.max, color, link_color, msdf_atlas: @msdf_atlas))
                                         elsif label
                                           color = foreground.try { |token| theme.resolve(token).as(Garnet::Color) } || label.color
                                           sh = label.shadow.try { |token| theme.resolve(token).as(Garnet::Color) }
                                           canvas.draw(label.drawing({content_width - indicator_width, 1_f32}.max, color, msdf_atlas: @msdf_atlas, shadow: sh))
                                         elsif icon
                                           icon.draw(canvas, content_width, content_height, theme)
                                         end
                                       end
                                     end
                                   end
                        @pictures[entity] = {pic_key, recorded}
                        recorded
                      end
                    else
                      @pictures.delete(entity)
                      Graphics::Drawing.record do |canvas|
                        if backdrop && width > 0 && height > 0
                          canvas.fill(Vector::Path.build { |pen| pen.rect(-box.x, -box.y, width, height) }, backdrop)
                        end
                        if decoration
                          decoration.paint(canvas, box.width, box.height, theme, style.background)
                        elsif color = style.background
                          if box.width > 0 && box.height > 0
                            canvas.save do
                              canvas.scale(box.width, box.height)
                              canvas.draw_mesh(Graphics::Drawing::QUAD,
                                Graphics::Material.new(Graphics::TextureRegion.new(Graphics::Drawing.white), tint: color))
                            end
                          end
                        end
                        if content_width > 0 && box.height > 0
                          canvas.translate(insets.left, insets.top)
                          canvas.draw(art) if art
                          if paint
                            canvas.save { paint.draw.call(canvas, content_width, content_height) }
                          end
                          indicator_width = selected.try { |control| control.draw(canvas, entity, content_width, content_height, theme) } || 0_f32
                          canvas.translate(indicator_width, 0_f32) if indicator_width > 0 && direction.ltr?
                          if range
                            range.draw(canvas, entity, content_width, content_height)
                          elsif progress
                            progress.draw(canvas, entity, content_width, content_height, theme)
                          elsif field
                            field.draw(canvas)
                          elsif rich
                            color = foreground.try { |token| theme.resolve(token).as(Garnet::Color) } || rich.color
                            link_color = theme.color?(:primary) || Garnet::Color.new(0.25_f32, 0.55_f32, 0.95_f32, 1_f32)
                            canvas.draw(rich.drawing({content_width - indicator_width, 1_f32}.max, color, link_color, msdf_atlas: @msdf_atlas))
                          elsif label
                            color = foreground.try { |token| theme.resolve(token).as(Garnet::Color) } || label.color
                            sh = label.shadow.try { |token| theme.resolve(token).as(Garnet::Color) }
                            canvas.draw(label.drawing({content_width - indicator_width, 1_f32}.max, color, msdf_atlas: @msdf_atlas, shadow: sh))
                          elsif icon
                            icon.draw(canvas, content_width, content_height, theme)
                          end
                        end
                      end
                    end
          if trace && paint_start
            status = if picture.same?(EMPTY_DRAWING)
                       LayoutTrace::Picture::Empty
                     elsif reused
                       LayoutTrace::Picture::Cached
                     else
                       LayoutTrace::Picture::Recorded
                     end
            trace.painted(entity, paint_start, status)
          end
          unless published && published.drawing.same?(picture)
            entity << Graphics::Components::Picture.new(picture)
          end
          unless published && published.placement == placement && published.visible && published.drawing.same?(picture)
            entity << Published.new(placement, true, picture)
          end
          offset = 0_f32
          if scroll
            limit = scroll_extent(entity, boxes)
            scroll_limits[entity] = limit
            offset = scroll.position.offset.clamp(0_f32, limit)
            scroll.position.offset = offset
          end
          has_z = false
          ordered = false
          entity.children.each do |child|
            next if child.dead?
            has_z ||= !!child[Scene::Components::Z]?
            ordered ||= !!child[ReadingOrder]?
            break if has_z && ordered
          end
          if has_z || ordered
            children = entity.children.each_with_index.to_a.reject { |pair| pair[0].dead? }
            children.sort_by! { |pair| {-(pair[0][Scene::Components::Z]?.try(&.z) || 0_f32), pair[1]} } if has_z
            spans = [] of Tuple(Int32, Int32, Int32) if ordered
            children.each do |child, _|
              first = accessibility.size
              publish.call(child, region, world, child_clips, true, enabled, offset, direction)
              if spans && accessibility.size > first
                spans << {child[ReadingOrder]?.try(&.value) || 0, first, accessibility.size - first}
              end
            end
            order_accessibility(accessibility, spans) if spans && spans.size > 1
          else
            entity.children.each do |child|
              next if child.dead?
              publish.call(child, region, world, child_clips, true, enabled, offset, direction)
            end
          end
          path_stack.pop
        end
        nil
      end
      publish.call(entity, nil, Garnet::Math::Mat4.identity, EMPTY_REGIONS, true, true, 0_f32, writing_direction)
      @last_entries_size = entries.size
      @last_accessibility_size = accessibility.size
      @last_elements_size = elements.size
      @last_badges_size = badges.size
      interactions = @owned_scratch
      interactions.clear
      entries.each { |region| region.interaction.try { |state| interactions << state } }
      @owned.each { |state| state.close unless interactions.includes?(state) }
      @owned, @owned_scratch = interactions, @owned
      @owned_scratch.clear
      scopes = @advance_scopes
      scopes.clear
      active.each { |member| member[Retained]?.try { |retained| scopes << retained.scope } }
      @scopes.each { |scope| scope.close unless scopes.includes?(scope) }
      @scopes, @advance_scopes = scopes, @scopes
      @advance_scopes.clear
      @clips.reject! { |entity, _| !active.includes?(entity) }
      @clip_keys.reject! { |entity, _| !active.includes?(entity) }
      @pictures.reject! { |entity, _| !active.includes?(entity) }
      active.clear
      @path_stack.clear
      if top = modal
        allowed = entries.select { |region| region.raw_path.includes?(top) }.map(&.entity).to_set
        accessibility.select! { |entry| allowed.includes?(entry.entity) }
      end
      drawing = @scene.extract(entity)
      overlay = decorate(decorated)
      if overlay
        drawing = Graphics::Drawing.adopt([Graphics::PictureOp.new(drawing).as(Graphics::DrawingOp), Graphics::PictureOp.new(overlay)])
      end
      frame = Frame.new(entity, drawing, entries, boxes, width, height, scroll_limits, accessibility, modal, overlay, elements, badges)
      @frame = frame
      (@bounds - observed_bounds.keys).each { |observer| Bounds.record(observer, nil) }
      observed_bounds.each { |observer, rect| Bounds.record(observer, rect) }
      @bounds = observed_bounds.keys
      frame
    end

    # Break ties by the original start offset. Each contiguous span contains
    # the already ordered descendants of one child, even for unnamed groups.
    private def order_accessibility(nodes, spans)
      first = spans.first[1]
      original = nodes[first..]
      cursor = first
      spans.sort!.each do |_, offset, count|
        count.times do |index|
          nodes[cursor] = original[offset - first + index]
          cursor += 1
        end
      end
    end

    # Brings what *entity* derives from its components up to date before
    # layout reads it: bindings, `Shown`, `LabelText`, `Show` and `ListOf`,
    # then its `BeforeLayout` callback. Each step costs a lookup when the
    # node lacks the component, and compares revisions or values otherwise.
    private def derive(entity : Entity, trace : LayoutTrace?) : Array(LayoutTrace::BindingTiming)?
      if binding = entity[Bind]?
        timings = [] of LayoutTrace::BindingTiming if trace
        binding.sync(entity, timings)
      end
      if (shown = entity[Shown]?) && (style = entity[Style]?) && style.layout.display? != shown.value
        entity << style.with_display(shown.value)
      end
      if (text = entity[LabelText]?) && (caption = entity[Caption]?) && caption.label.text != text.value
        label = caption.label
        entity << Caption.new(label.with_text(text.value))
      end
      entity[SplitPane]?.try(&.apply(entity))
      entity[Show]?.try(&.reconcile(entity))
      entity[ListOf]?.try(&.reconcile(entity))
      timings
    end

    # *entity*'s layout, with its `Spacing` in place.
    private def layout_of(entity : Entity, style : Style, motion = entity[Motion]?.try(&.player)) : Layout::Style
      base = entity[Spacing]?.try(&.apply(style.layout)) || style.layout
      motion.try(&.spacing).try(&.apply(base)) || base
    end

    # Notes *entity*'s element id, fingerprint and badge for the attention
    # system, and its decorations for `#decorate`.
    private def collect_attention(entity : Entity, region : Region, visible : Bool, width : Float32, height : Float32,
                                  elements : Array(Tuple(Entity, String, UInt64?, Layout::Rect)),
                                  badges : Array(Tuple(Entity, Badge, UInt64)), decorated : Array(Tuple(Entity, Layout::Rect))) : Nil
      badge = entity[Badge]?
      badges << {entity, badge, badge.fingerprint.call} if badge
      element = entity[Garnet::Name]?
      decorates = entity[Glow]? || entity[Dot]?
      return unless element || decorates
      return unless visible && (bounds = Frame.clipped_bounds(region, width, height))
      if element
        fingerprint : UInt64? = nil
        if explicit = entity[Fingerprint]?
          fingerprint = explicit.value
        elsif bind = entity[Bind]?
          fingerprint = bind.fingerprint
          if bind.user_written?
            bind.clear_user_written
            @attention.acknowledge(element.value)
          end
        end
        elements << {entity, element.value, fingerprint, bounds}
      end
      decorated << {entity, bounds} if decorates
    end

    # Draws the `Glow` and `Dot` decorations of visible elements over the UI.
    private def decorate(decorated : Array(Tuple(Entity, Layout::Rect))) : Graphics::Drawing?
      @fading = false
      return if decorated.empty?
      Graphics::Drawing.record do |canvas|
        decorated.each do |(entity, rect)|
          if glow = entity[Glow]?
            strength = 1_f32
            if fades = glow.fades_with
              @fading = true
              progress = entity[Garnet::Expiry]?.try(&.progress(fades)) || 0.0
              strength = ((1.0 - progress) ** 2).to_f32
            end
            outline = Vector::Path.build do |pen|
              pen.round_rect(rect.x + 1, rect.y + 1, {rect.width - 2, 0_f32}.max, {rect.height - 2, 0_f32}.max, glow.radius)
            end
            canvas.fill(outline, glow.color.with_alpha(glow.color.alpha * glow.tint * strength))
            canvas.stroke(outline, glow.color.with_alpha(glow.color.alpha * strength), Vector::Stroke.new(width: glow.width.to_f64))
          end
          if dot = entity[Dot]?
            center_x, center_y = rect.x + rect.width - dot.radius - dot.inset, rect.y + dot.radius + dot.inset
            canvas.fill(Vector::Path.build { |pen| pen.circle(center_x, center_y, dot.radius) }, dot.color)
          end
        end
      end
    end

    # Layout owns the scene placement, visibility and picture of UI nodes and
    # rewrites them every frame, so a value the game set would silently
    # vanish: raise instead, naming what to use.
    private def check_outputs(entity : Entity) : Nil
      published = entity[Published]?
      if (placement = entity[Scene::Components::Placement]?) && placement != published.try(&.placement)
        raise ArgumentError.new("UI layout owns the Placement of UI nodes: position them with Layout::Style " \
                                "(absolute: true, x:, y:) or offset them with a Transform")
      end
      if (visibility = entity[Scene::Components::Visibility]?) && visibility.visible? != published.try(&.visible)
        raise ArgumentError.new("UI layout owns the Visibility of UI nodes: hide them with Style visible: false " \
                                "or Layout::Style display: false")
      end
      if (picture = entity[Graphics::Components::Picture]?) && !published.try(&.drawing.same?(picture.drawing))
        raise ArgumentError.new("UI layout owns the Picture of UI nodes: draw on them with UI::Picture " \
                                "(Widgets.picture) or UI::ContentPaint")
      end
    end

    # Retires this root and closes its retained scopes and interaction state.
    def close
      return if @closed
      @owned.each &.close
      @scopes.each &.close
      pending = [entity]
      seen = Set(Entity).new
      until pending.empty?
        current = pending.pop
        next unless seen.add?(current)
        pending.concat(current.children)
      end
      seen.each do |entity|
        entity[Interactive]?.try(&.state.close)
        entity[Retained]?.try(&.scope.close)
      end
      @owned.clear
      @scopes.clear
      @bounds.each { |observer| Bounds.record(observer, nil) }
      @bounds.clear
      @clips.clear
      @clip_keys.clear
      @pictures.clear
      @active_scratch.clear
      @grid_viewports.clear
      @grid_children.clear
      @path_stack.clear
      @layout_tree.close
      @closed = true
    end

    # Reports whether `#close` has run.
    def closed? : Bool
      @closed
    end
  end
end
