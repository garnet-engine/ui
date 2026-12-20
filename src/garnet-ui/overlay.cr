module Garnet::UI
  enum AnchorSide
    Top
    Right
    Bottom
    Left
  end

  enum AnchorAlign
    Start
    Center
    End
  end

  struct Anchor < Garnet::Component
    getter target : Entity, gap : Float32, side : AnchorSide, align : AnchorAlign

    def initialize(@target, @gap = 4_f32, @side = AnchorSide::Bottom, @align = AnchorAlign::Start)
      raise ArgumentError.new("Anchor gap must be finite and nonnegative") unless gap.finite? && gap >= 0
    end

    protected def place(target : Layout::Rect, box : Layout::Rect, width : Float32, height : Float32, rtl = false) : Layout::Rect
      if side.top? || side.bottom?
        x = aligned(target.x, target.width, box.width, rtl)
        before = target.y - gap - box.height
        after = target.y + target.height + gap
        y = choose(before, after, box.height, height, side.top?)
      else
        y = aligned(target.y, target.height, box.height)
        before = target.x - gap - box.width
        after = target.x + target.width + gap
        x = choose(before, after, box.width, width, side.left?)
      end
      Layout::Rect.new(x.clamp(0_f32, {width - box.width, 0_f32}.max),
        y.clamp(0_f32, {height - box.height, 0_f32}.max), box.width, box.height)
    end

    private def aligned(start, span, size, reverse = false) : Float32
      case align
      in .start?  then reverse ? start + span - size : start
      in .center? then start + (span - size) / 2
      in .end?    then reverse ? start : start + span - size
      end
    end

    private def choose(before, after, length, span, prefer_before) : Float32
      if prefer_before
        before < 0 && after + length <= span ? after : before
      else
        after + length > span && before >= 0 ? before : after
      end
    end
  end

  struct Dismissible < Garnet::Component
    getter? outside : Bool
    @close : Proc(Nil)

    def initialize(@outside = true, &@close : ->)
    end

    def dismiss : Nil
      @close.call
    end
  end

  private struct CenterOverlay < Garnet::Component
    getter backdrop : Garnet::Color?

    def initialize(@backdrop)
    end
  end

  private struct NoticeOverlay < Garnet::Component
  end

  module Widgets
    # Floats *node* above *root*'s other children. Its `Shown` (if any)
    # shows and hides it.
    def self.portal(root : Entity, node : Entity) : Entity
      style = node[Style]
      node << style.with_layout(style.layout.as_absolute)
      node << Scene::Components::Z.new(-1_f32)
      node << Retained.new(Scope.new) unless node[Retained]?
      root << node
      node
    end

    # A popover anchored to *anchor*, closed (`Shown.new(false)`) until you
    # write `Shown.new(true)`; dismissing it writes `Shown.new(false)`.
    # When *height* is `nil`, the popover auto-sizes to its laid-out content.
    def self.popover(root : Entity, anchor : Entity, width : Float32, height : Float32? = nil,
                     *, modal = false, gap = 4_f32, side : AnchorSide = AnchorSide::Bottom, align : AnchorAlign = AnchorAlign::Start) : Entity
      node = popover(anchor, width, height, modal: modal, gap: gap, side: side, align: align)
      node << Shown.new(false)
      node << Dismissible.new { node << Shown.new(false); nil }
      portal(root, node)
    end

    # A centered dialog, closed until you write `Shown.new(true)` (or pass
    # *open*); dismissing it writes `Shown.new(false)`.
    def self.dialog(root : Entity, width : Float32, height : Float32? = nil,
                    *, label : String, open = false, alert = false, dismiss_outside = !alert,
                    backdrop : Garnet::Color? = Garnet::Color.new(0_f32, 0_f32, 0_f32, 0.40_f32)) : Entity
      layout = Layout::Style.new(
        width: Layout::Length.points(width),
        height: height.try { |value| Layout::Length.points(value) },
        absolute: true
      )
      node = panel(Style.new(layout: layout))
      node << CenterOverlay.new(backdrop)
      node << Modal.new
      node << Semantics.new(alert ? Role::AlertDialog : Role::Dialog, label)
      node << Dialog.new
      node << Shown.new(open)
      node << Dismissible.new(dismiss_outside) { node << Shown.new(false); nil }
      portal(root, node)
    end

    def self.popover(anchor : Entity, width : Float32, height : Float32? = nil, *, modal = false, gap = 4_f32,
                     side : AnchorSide = AnchorSide::Bottom, align : AnchorAlign = AnchorAlign::Start) : Entity
      layout = Layout::Style.new(
        width: Layout::Length.points(width),
        height: height.try { |value| Layout::Length.points(value) },
        absolute: true
      )
      node = panel(Style.new(layout: layout))
      node << Anchor.new(anchor, gap, side, align)
      node << Scene::Components::Z.new(-1_f32)
      node << Modal.new if modal
      node
    end
  end

  class Root
    # Root-level portals use the same solved layout and transforms as routing.
    private EMPTY_HIDDEN_OVERLAYS = Set(Entity).new

    private def place_overlays(boxes : Hash(Entity, Layout::Rect), width : Float32, height : Float32, writing_direction : Layout::WritingDirection) : Tuple(Hash(Entity, Layout::Rect), Set(Entity))
      notice_or_center : Array(Entity)? = nil
      has_anchor = false
      boxes.each_key do |node|
        style = node[Style]?
        next if style && (!style.layout.display? || !style.visible?)
        if node[NoticeOverlay]? || node[CenterOverlay]?
          (notice_or_center ||= [] of Entity) << node
        end
        has_anchor = true if !has_anchor && node[Anchor]?
      end
      return {boxes, EMPTY_HIDDEN_OVERLAYS} unless notice_or_center || has_anchor

      boxes = boxes.dup
      hidden = Set(Entity).new
      if list = notice_or_center
        notice_bottom = height - 8_f32
        list.reverse_each do |node|
          box = boxes[node]
          if node[NoticeOverlay]?
            boxes[node] = Layout::Rect.new({0_f32, width - box.width - 8_f32}.max,
              {0_f32, notice_bottom - box.height}.max, box.width, box.height)
            notice_bottom -= box.height + 6_f32
          elsif node[CenterOverlay]?
            boxes[node] = Layout::Rect.new({0_f32, (width - box.width)/2}.max,
              {0_f32, (height - box.height)/2}.max, box.width, box.height)
          end
        end
      end
      return {boxes, hidden} unless has_anchor
      overlays = [] of Entity
      boxes.each_key do |node|
        style = node[Style]?
        next if style && (!style.layout.display? || !style.visible?)
        overlays << node if node[Anchor]?
      end
      return {boxes, hidden} if overlays.empty?
      parents = {} of Entity => Entity
      boxes.each_key do |node|
        node.children.each { |child| parents[child] = node if boxes.has_key?(child) }
      end
      overlays.each do |node|
        unless parents[node]?.same?(entity) && node[Style].layout.absolute?
          raise ArgumentError.new("An anchored overlay must be an absolute child of the UI root")
        end
      end

      matrices = {entity => Garnet::Math::Mat4.identity}
      resolving = Set(Entity).new
      pose = uninitialized Proc(Entity, Garnet::Math::Mat4)
      pose = ->(node : Entity) do
        return matrices[node] if matrices.has_key?(node)
        raise ArgumentError.new("UI anchor dependency cycle") unless resolving.add?(node)
        parent = parents[node]
        box = boxes[node]
        if anchor = node[Anchor]?
          if target_box = boxes[anchor.target]?
            target = pose.call(anchor.target)
            corners = {target.transform(0_f32, 0_f32), target.transform(target_box.width, 0_f32),
                       target.transform(0_f32, target_box.height), target.transform(target_box.width, target_box.height)}
            left, right = corners.map(&.[0]).minmax
            top, bottom = corners.map(&.[1]).minmax
            bounds = Layout::Rect.new(left, top, right - left, bottom - top)
            # The anchor can be in a different writing direction from the
            # root portal. Resolve its current style before publishing boxes.
            owner = anchor.target
            while !owner[Style].layout.writing_direction && (ancestor = parents[owner]?)
              owner = ancestor
            end
            direction = owner[Style].layout.writing_direction || writing_direction
            box = anchor.place(bounds, box, width, height, direction.rtl?)
            boxes[node] = box
            hidden.add(node) if hidden.includes?(anchor.target) || !anchor.target[Style].visible? || !anchor.target[Style].layout.display?
          else
            hidden.add(node)
          end
        end
        offset = parent[Scroll]?.try { |scroll| scroll.position.offset.clamp(0_f32, scroll_extent(parent, boxes)) } || 0_f32
        local = Garnet::Math::Mat4.identity.translate(box.x, box.y - offset)
        local *= node[Scene::Components::Affine]?.try(&.matrix) || Garnet::Math::Mat4.identity
        local *= node[Scene::Components::Transform]?.try(&.matrix) || Garnet::Math::Mat4.identity
        resolving.delete(node)
        matrices[node] = pose.call(parent) * local
      end
      overlays.each { |node| pose.call(node) }
      {boxes, hidden}
    end

    private def scroll_extent(node : Entity, boxes : Hash(Entity, Layout::Rect)) : Float32
      bottom = 0_f32
      has_child = false
      node.children.each do |child|
        next if child.dead?
        child_style = child[Style]?
        next if child_style && !child_style.layout.display?
        next if child[Shown]?.try(&.value) == false
        next unless box = boxes[child]?
        has_child = true
        mb = child_style.try { |style| style.layout.margin_bottom.unit.points? ? style.layout.margin_bottom.value : 0_f32 } || 0_f32
        edge = box.y + box.height + mb
        bottom = edge if edge > bottom
      end
      return 0_f32 unless has_child
      inset = node[Style]?.try { |style| (style.layout.padding_bottom || style.layout.padding) + style.layout.border } || 0_f32
      {bottom + inset - boxes[node].height, 0_f32}.max
    end
  end
end
