module Garnet::UI
  record AccessibilityNode, entity : Entity, role : Role, label : String?, value : String?, bounds : Layout::Rect, enabled : Bool, focused : Bool,
    test_id : String? = nil

  # A transformed rectangle, shared by hit testing and ancestor clipping.
  class Region
    getter entity : Entity, matrix : Garnet::Math::Mat4, width : Float32, height : Float32
    @path : Array(Entity)
    @clips : Array(Region)
    getter? eligible : Bool
    protected getter interaction : Interaction?
    protected getter text_field : TextFieldFrame?

    def initialize(@entity, @matrix, @width, @height, path : Array(Entity), clips : Array(Region), @eligible, @text_field = nil,
                   corners : Corners = BoxStyle::SQUARE)
      @corners = BoxStyle.fit_corners(corners, @width, @height)
      @path = path.dup
      @clips = clips.dup
      @interaction = @entity[Interactive]?.try(&.state)
    end

    def path : Array(Entity)
      @path.dup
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
    protected getter root : Entity
    protected getter modal : Entity?
    # The `Attention` decorations drawn over the UI, already part of `#drawing`.
    # The `Glow` and `Dot` decorations drawn over the UI, already part of `#drawing`.
    getter decorations : Graphics::Drawing?
    # The visible elements with an `Garnet::Name`: entity, id, fingerprint and bounds.
    getter elements : Array(Tuple(Entity, String, UInt64?, Layout::Rect))
    # Every element with a `Badge` (visible or not), with its current fingerprint.
    getter badges : Array(Tuple(Entity, Badge, UInt64))

    def initialize(@root, @drawing, @entries, @boxes : Hash(Entity, Layout::Rect), @width, @height,
                   @scroll_limits = {} of Entity => Float32, @accessibility = [] of AccessibilityNode,
                   @modal : Entity? = nil, @decorations : Graphics::Drawing? = nil,
                   @elements = [] of Tuple(Entity, String, UInt64?, Layout::Rect),
                   @badges = [] of Tuple(Entity, Badge, UInt64))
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
      region.clips.each do |clip|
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

    protected def valid?(region : Region) : Bool
      return false unless live_path?(region)
      state = region.entity[Interactive]?.try(&.state)
      edit = region.entity[Editable]?.try(&.field)
      !!state && state.same?(region.interaction) && !state.closed? && edit.same?(region.text_field.try(&.field))
    end

    private def live_path?(region : Region) : Bool
      path = region.path
      return false unless region.eligible? && path.first.same?(root)
      if modal = @modal
        return false unless path.includes?(modal)
      end
      path.each_with_index do |entity, index|
        style = entity[Style]?
        return false if entity.dead? || !style || !style.visible? || !style.enabled? || !style.layout.display?
        if index > 0
          parent = path[index - 1]
          if entity.world
            return false unless entity.parent.same?(parent)
          else
            return false unless parent.children.includes?(entity)
          end
        end
      end
      true
    end

    protected def dismissible : Region?
      entries.reverse_each.find { |region| live_path?(region) && region.entity[Dismissible]? }
    end

    protected def scroll_path(x : Float32, y : Float32) : Array(Entity)
      return [] of Entity unless x >= 0 && x < width && y >= 0 && y < height
      entries.reverse_each do |region|
        if region.contains?(x, y) && region.clips.all?(&.contains?(x, y)) && live_path?(region)
          return region.path
        end
      end
      [] of Entity
    end

    protected def hit(x : Float32, y : Float32) : Region?
      return nil unless x >= 0 && x < width && y >= 0 && y < height
      entries.reverse_each do |region|
        return region if region.contains?(x, y) && region.clips.all?(&.contains?(x, y)) && valid?(region)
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
    getter entity : Entity
    property theme : Theme
    # Optional shared MSDF glyph atlas (or per-font cache) used to render
    # `Label` and `RichLabel` captions on the GPU instead of CPU vector glyph
    # tessellation.
    property msdf_atlas : Text::MsdfAtlas | MsdfAtlasCache | Nil
    # What elements looked like when last seen; see `Attention`.
    getter attention = Attention.new
    # The frame laid out most recently.
    getter frame : Frame?
    @fading = false
    @owned = [] of Interaction
    @scopes = [] of Scope
    @clips = {} of Entity => Graphics::Primitive
    @bounds = [] of Entity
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
                   @msdf_atlas : Text::MsdfAtlas | MsdfAtlasCache | Nil = nil,
                   *, msdf_text : Bool = false)
      @msdf_atlas = MsdfAtlasCache.new if msdf_text && @msdf_atlas.nil?
    end

    # Reports whether retained scopes found in the last layout or advance have clock work.
    def needs_frame? : Bool
      @scopes.any?(&.needs_frame?) || @fading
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
        pending = [entity]
        seen = Set(Entity).new
        scopes = [] of Scope
        until pending.empty?
          node = pending.pop
          next if node.dead? || !seen.add?(node)
          node[Retained]?.try { |retained| scopes << retained.scope }
          node.children.reverse_each { |child| pending << child }
        end
        (@scopes - scopes).each &.close
        @scopes = scopes
        scopes.each &.advance(delta)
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
    def layout(width : Float32, height : Float32, *, pixel_scale = 0_f32) : Frame
      raise ClosedError.new("UI root is closed") if @closed
      active = Set(Entity).new
      @layout_tree.begin_sync
      sync_node = uninitialized Proc(Entity, Int32, Nil)
      sync_node = ->(entity : Entity, depth : Int32) do
        raise ArgumentError.new("UI depth/node limit exceeded") if depth > 64 || active.size >= 10_000
        raise ArgumentError.new("UI hierarchy cycle or multiple parents") unless active.add?(entity)
        derive(entity)
        style = entity[Style]? || raise ArgumentError.new("Every UI descendant requires a UI Style")
        if entity[Graphics::Components::Mask]? || entity[Graphics::Components::Viewport]? || entity[Graphics::Components::Surface]? || entity[Graphics::Components::Pattern]?
          raise ArgumentError.new("UI input through masks/viewports is not supported")
        end
        if entity[Graphics::Components::Clip]? && !style.clip? && !entity[Scroll]? && !entity[Editable]?
          clip = entity[Graphics::Components::Clip]
          if @clips[entity]?.try(&.same?(clip.primitive))
            entity.delete(Graphics::Components::Clip)
            @clips.delete(entity)
          else
            raise ArgumentError.new("UI owns rectangle Clip components")
          end
        end
        if rows = entity[VirtualRows]?
          rows.update(entity[Scroll].position)
        end
        if live = entity[LiveRows]?
          live.update(entity, entity[Scroll].position)
        end
        entity[BeforeLayout]?.try(&.callback.call)
        live_children = entity.children.reject(&.dead?)
        live_children.each { |child| sync_node.call(child, depth + 1) }
        measure = nil.as(Proc(Layout::Constraints, Layout::Size)?)
        measure_key = nil.as(UInt64?)
        if rich = entity[RichCaption]?.try(&.label)
          measure = ->(constraints : Layout::Constraints) { rich.measure(constraints) }
          measure_key = rich.object_id
        elsif label = entity[Caption]?.try(&.label)
          measure = ->(constraints : Layout::Constraints) { label.measure(constraints) }
          measure_key = label.object_id
        end
        @layout_tree.sync(entity, layout_of(entity, style), live_children, measure, measure_key)
        nil
      end
      sync_node.call(entity, 0)
      @layout_tree.prune(active)
      boxes = @layout_tree.calculate(entity, width, height, pixel_scale: pixel_scale)
      hidden_overlays = place_overlays(boxes, width, height)
      entries = [] of Region
      accessibility = [] of AccessibilityNode
      scroll_limits = {} of Entity => Float32
      observed_bounds = {} of Entity => Layout::Rect?
      elements = [] of Tuple(Entity, String, UInt64?, Layout::Rect)
      badges = [] of Tuple(Entity, Badge, UInt64)
      decorated = [] of Tuple(Entity, Layout::Rect)
      modal = nil.as(Entity?)
      publish = uninitialized Proc(Entity, Garnet::Math::Mat4, Array(Entity), Array(Region), Bool, Bool, Float32, Nil)
      publish = ->(entity : Entity, parent : Garnet::Math::Mat4, path : Array(Entity), clips : Array(Region), visible : Bool, enabled : Bool, parent_scroll : Float32) do
        style = entity[Style]
        box = boxes[entity]
        visible = visible && style.visible? && style.layout.display? && !entity.dead? && !hidden_overlays.includes?(entity)
        enabled = enabled && style.enabled?
        check_outputs(entity)
        entity << Box.new(box)
        placement = Scene::Components::Placement.new(box.x, box.y - parent_scroll)
        entity << placement
        entity << Scene::Components::Visibility.new(visible)
        world = parent * placement.matrix *
                (entity[Scene::Components::Affine]?.try(&.matrix) || Garnet::Math::Mat4.identity) *
                (entity[Scene::Components::Transform]?.try(&.matrix) || Garnet::Math::Mat4.identity)
        path = path + [entity]
        modal = entity if visible && enabled && entity[Modal]?
        inset = layout_of(entity, style).padding + style.layout.border
        content_width = box.width - 2 * inset
        edit = entity[Editable]?.try(&.field)
        selected = entity[Selected]?
        range = entity[RangeControl]?
        progress = entity[ProgressIndicator]?
        decoration = entity[BoxStyle]?
        field = edit.try do |editable|
          focused = entity[Interactive]?.try(&.state.focused?) || false
          editable.frame({content_width, 1_f32}.max, {box.height - 2 * inset, 1_f32}.max, inset, focused)
        end
        region = Region.new(entity, world, box.width, box.height, path, clips, visible && enabled, field, decoration.try(&.corners) || BoxStyle::SQUARE)
        entries << region
        if entity[Bounds]?
          observed_bounds[entity] = visible ? Frame.clipped_bounds(region, width, height) : nil
        end
        collect_attention(entity, region, visible, width, height, elements, badges, decorated)
        if visible && (semantics = entity[Semantics]?) && (bounds = Frame.clipped_bounds(region, width, height))
          label = semantics.label || entity[Caption]?.try(&.label.text) || entity[RichCaption]?.try(&.label.plain_text)
          focused = region.interaction.try(&.focused?) || false
          value = edit.try(&.buffer.text) || entity[TextInputHost]?.try(&.handler.value_text) || entity[KeyInputHost]?.try(&.handler.value_text) || selected.try(&.value(entity)) || range.try(&.value(entity).to_s) || progress.try(&.value(entity))
          accessibility << AccessibilityNode.new(entity, semantics.role, label, value, bounds, enabled, focused, semantics.test_id)
        end
        scroll = entity[Scroll]?
        if style.clip? || scroll || edit
          clip = Graphics::RectangleClip.new(box.width, box.height).as(Graphics::Primitive)
          clip_region = region
          if decoration && decoration.corners != BoxStyle::SQUARE
            if style.rounded_clip?
              clip = Vector::Shape.new(decoration.shape(box.width, box.height), Garnet::Color::WHITE) if box.width > 0 && box.height > 0
            else
              clip_region = Region.new(entity, world, box.width, box.height, path, clips, visible && enabled)
            end
          end
          entity << Graphics::Components::Clip.new(clip)
          @clips[entity] = clip
          clips = clips + [clip_region]
        end
        picture = Graphics::Drawing.record do |canvas|
          if (backdrop = entity[CenterOverlay]?.try(&.backdrop)) && width > 0 && height > 0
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
            canvas.translate(inset, inset)
            if visible && (art = entity[Picture]?.try(&.drawing))
              canvas.draw(art)
            end
            if visible && (paint = entity[ContentPaint]?)
              canvas.save { paint.draw.call(canvas, content_width, box.height - 2 * inset) }
            end
            indicator_width = selected.try { |control| control.draw(canvas, entity, content_width, box.height - 2*inset, theme) } || 0_f32
            canvas.translate(indicator_width, 0_f32) if indicator_width > 0
            if range
              range.draw(canvas, entity, content_width, box.height - 2*inset)
            elsif progress
              progress.draw(canvas, entity, content_width, box.height - 2*inset, theme)
            elsif field
              field.draw(canvas)
            elsif rich = entity[RichCaption]?.try(&.label)
              color = entity[Foreground]?.try { |foreground| theme.resolve(foreground.color).as(Garnet::Color) } || rich.color
              link_color = theme.color?(:primary) || Garnet::Color.new(0.25_f32, 0.55_f32, 0.95_f32, 1_f32)
              canvas.draw(rich.drawing({content_width - indicator_width, 1_f32}.max, color, link_color, msdf_atlas: @msdf_atlas))
            elsif label = entity[Caption]?.try(&.label)
              color = entity[Foreground]?.try { |foreground| theme.resolve(foreground.color).as(Garnet::Color) } || label.color
              canvas.draw(label.drawing({content_width - indicator_width, 1_f32}.max, color, msdf_atlas: @msdf_atlas))
            elsif icon = entity[Icon]?
              icon.draw(canvas, content_width, box.height - 2*inset, theme)
            end
          end
        end
        entity << Graphics::Components::Picture.new(picture)
        entity << Published.new(placement, visible, picture)
        children = entity.children.each_with_index.to_a.reject { |pair| pair[0].dead? }
        offset = 0_f32
        if scroll
          limit = scroll_extent(entity, boxes)
          scroll_limits[entity] = limit
          offset = scroll.position.offset.clamp(0_f32, limit)
          scroll.position.offset = offset
        end
        children.sort_by { |pair| {-(pair[0][Scene::Components::Z]?.try(&.z) || 0_f32), pair[1]} }.each do |pair|
          publish.call(pair[0], world, path, clips, visible, enabled, offset)
        end
        nil
      end
      publish.call(entity, Garnet::Math::Mat4.identity, [] of Entity, [] of Region, true, true, 0_f32)
      interactions = entries.compact_map(&.interaction)
      (@owned - interactions).each &.close
      @owned = interactions
      scopes = active.compact_map { |member| member[Retained]?.try(&.scope) }
      (@scopes - scopes).each &.close
      @scopes = scopes
      @clips.reject! { |entity, _| !active.includes?(entity) }
      if top = modal
        allowed = entries.select { |region| region.path.includes?(top) }.map(&.entity).to_set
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

    # Brings what *entity* derives from its components up to date before
    # layout reads it: bindings, `Shown`, `LabelText`, `Show` and `ListOf`,
    # then its `BeforeLayout` callback. Each step costs a lookup when the
    # node lacks the component, and compares revisions or values otherwise.
    private def derive(entity : Entity) : Nil
      entity[Bind]?.try(&.sync(entity))
      if (shown = entity[Shown]?) && (style = entity[Style]?) && style.layout.display? != shown.value
        entity << style.with_display(shown.value)
      end
      if (text = entity[LabelText]?) && (caption = entity[Caption]?) && caption.label.text != text.value
        label = caption.label
        entity << Caption.new(Label.new(text.value, label.family, label.size, label.color))
      end
      entity[SplitPane]?.try(&.apply(entity))
      entity[Show]?.try(&.reconcile(entity))
      entity[ListOf]?.try(&.reconcile(entity))
    end

    # *entity*'s layout, with its `Spacing` in place.
    private def layout_of(entity : Entity, style : Style) : Layout::Style
      entity[Spacing]?.try(&.apply(style.layout)) || style.layout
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
        fingerprint = entity[Bind]?.try(&.fingerprint) || entity[Fingerprint]?.try(&.value)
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
      @layout_tree.close
      @closed = true
    end

    # Reports whether `#close` has run.
    def closed? : Bool
      @closed
    end
  end
end
