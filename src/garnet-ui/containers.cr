module Garnet::UI
  private struct VirtualRows < Garnet::Component
    def initialize(@slots : Array(Entity), @count : Int32, @row_height : Float32, @height : Float32,
                   @offsets : Array(Float32)? = nil)
    end

    protected def update(position : ScrollPosition) : Nil
      offsets = @offsets
      extent = offsets ? offsets.last : @count * @row_height
      offset = position.offset.clamp(0_f32, {extent - @height, 0_f32}.max)
      first = if offsets
                (offsets.bsearch_index { |row| row > offset } || 1) - 1
              else
                (offset / @row_height).floor.to_i32
              end
      @slots.each_with_index do |row, slot|
        value = first + slot
        style = row[Style]
        if value < @count
          if value != row[RowIndex].value || !style.layout.display?
            top = offsets ? offsets[value] : value * @row_height
            layout = style.layout.with_position(y: top).with_display(true)
            if offsets
              layout = layout.with_height(Layout::Length.points(offsets[value + 1] - top))
            end
            row << style.with_layout(layout)
            row << RowIndex.new(value)
          end
        elsif style.layout.display?
          row << style.with_display(false)
        end
      end
    end
  end

  # :nodoc:
  # The slots of a `Widgets.virtual_list` whose row count comes from a
  # source and whose height follows its container: before each layout it
  # reads the count, resizes the scrolled extent, adds slots when the
  # list grew taller, and points each slot at the row it now shows.
  struct LiveRows < Garnet::Component
    # :nodoc:
    class State
      getter slots = [] of Entity
      property extent = -1_f32
    end

    @state = State.new

    def initialize(@extent : Entity, @count : Proc(Int32), @row_height : Float32, @initial : Int32,
                   @build : Proc(Entity, Entity), @offsets : Proc(Array(Float32))? = nil,
                   @fit : Proc(Float32, ScrollPosition, Bool)? = nil)
    end

    protected def responsive? : Bool
      !@fit.nil?
    end

    # The slot rows, in order; each shows the row in its `RowIndex`.
    def slots : Array(Entity)
      @state.slots
    end

    protected def update(list : Entity, position : ScrollPosition, box = list[Box]?.try(&.rect)) : Nil
      if box && @fit.try(&.call(box.width, position))
        @state.slots.each { |row| list.delete(row); row.kill! }
        @state.slots.clear
      end
      count = {@count.call, 0}.max
      pad = list[Style]?.try(&.layout.padding) || 0_f32
      offsets = @offsets.try(&.call)
      extent = (offsets ? offsets.last : count * @row_height) + pad
      if extent != @state.extent
        @state.extent = extent
        @extent << @extent[Style].with_layout(@extent[Style].layout.with_height(Layout::Length.points(extent)))
      end
      height = box.try(&.height) || 0_f32
      width = box.try(&.width) || 0_f32
      top = (position.offset.clamp(0_f32, {extent + pad - height, 0_f32}.max) - pad).clamp(0_f32, extent)
      first, wanted = visible_range(offsets, top, height, pad, count)
      while @state.slots.size < wanted
        list << slot(list, @state.slots.size)
      end
      place(first, count, pad, width, offsets)
    end

    private def visible_range(offsets, top, height, pad, count)
      if offsets
        first = (offsets.bsearch_index { |y| y > top } || offsets.size) - 1
        last = offsets.bsearch_index { |y| y >= top + height } || count
        return {first, height > 0 ? {last - first + 1, count}.min : {@initial, count}.min}
      end
      wanted = height > 0 ? ((height + {pad, 0_f32}.max) / @row_height).ceil.to_i32 + 1 : @initial
      {(top / @row_height).floor.to_i32, wanted}
    end

    private def place(first, count, pad, width, offsets)
      slot_width = pad > 0_f32 && width > pad * 2_f32 ? Layout::Length.points(width - pad * 2_f32) : Layout::Length.percent(100_f32)
      @state.slots.each_with_index do |row, index|
        value = first + index
        style = row[Style]
        if value < count
          target_y = pad + (offsets ? offsets[value] : value * @row_height)
          row_height = offsets ? offsets[value + 1] - offsets[value] : @row_height
          if value != row[RowIndex].value || !style.layout.display? ||
             style.layout.x != pad || style.layout.y != target_y || style.layout.width != slot_width || style.layout.height != Layout::Length.points(row_height)
            row << Style.new(
              layout: Layout::Style.new(
                width: slot_width,
                height: Layout::Length.points(row_height),
                absolute: true,
                x: pad,
                y: target_y,
                shrink: 0_f32,
                display: true,
              ),
              clip: true,
            )
            row << RowIndex.new(value)
          end
        elsif style.layout.display?
          row << style.with_display(false)
        end
      end
    end

    private def slot(list : Entity, index : Int32) : Entity
      row = Widgets.panel(Style.new(layout: Layout::Style.new(width: Layout::Length.percent(100_f32),
        height: Layout::Length.points(@row_height), absolute: true, y: index * @row_height, shrink: 0_f32,
        display: false), clip: true))
      row << RowIndex.new(-1)
      row << @build.call(row)
      @state.slots << row
      row
    end
  end

  # :nodoc:
  # Computes the intrinsic minimum extent of a UI subtree along an axis.
  #
  # By default, a container's minimum extent along an axis is constrained by
  # the minimum computed extent of its visible in-flow contents plus its own
  # padding and border. Configuring an explicit `min_width` (horizontal) or
  # `min_height` (vertical) in points on a container overrides this floor
  # along that axis (e.g., `min_height: 0` on a vertical scroll view, or a
  # smaller explicit minimum on a clippable container).
  module MinExtent
    UNCONSTRAINED = Layout::Constraints.new(nil, nil, false, false)

    def self.compute(entity : Entity, vertical : Bool, *, on_parent_main : Bool = true, inherited : Layout::WritingDirection = Layout::WritingDirection::LTR) : Float32
      return 0_f32 if entity.dead?
      style = entity[Style]? || return 0_f32
      return 0_f32 unless style.layout.display?
      return 0_f32 if entity[Shown]?.try(&.value) == false
      layout = entity[Spacing]?.try(&.apply(style.layout)) || style.layout
      direction = layout.writing_direction || inherited
      insets = ContentInsets.resolve(layout, direction)
      inset = vertical ? insets.vertical : insets.horizontal
      max_len = vertical ? layout.max_height : layout.max_width

      if split = entity[SplitPane]?
        raw = split.minimum_extent(vertical) + inset
        return clamp_max(raw, max_len)
      end

      chrome_wrapper = !entity[DockRegion]?.nil? || !entity[DockSlot]?.nil?
      min_len = vertical ? layout.min_height : layout.min_width
      fixed_len = vertical ? layout.height : layout.width
      content, has_content = measure_content(entity, layout, vertical, direction)

      resolve_axis(content, has_content, inset, min_len, fixed_len, max_len, layout.shrink, chrome_wrapper, on_parent_main)
    end

    def self.resolve_axis(content : Float32, has_content : Bool, inset : Float32,
                          min_len : Layout::Length?, fixed_len : Layout::Length?, max_len : Layout::Length?,
                          shrink : Float32, chrome_wrapper : Bool, on_parent_main : Bool) : Float32
      if !chrome_wrapper && min_len
        return min_len.percent? ? 0_f32 : min_len.value
      end

      raw = if fixed_len && !fixed_len.percent?
              fixed_val = fixed_len.value
              if !has_content || !on_parent_main || shrink == 0_f32
                fixed_val
              else
                {fixed_val, content + inset}.min
              end
            else
              content + inset
            end

      clamp_max(raw, max_len)
    end

    def self.outer(entity : Entity, vertical : Bool, *, on_parent_main : Bool = true, inherited : Layout::WritingDirection = Layout::WritingDirection::LTR) : Float32
      inner = compute(entity, vertical, on_parent_main: on_parent_main, inherited: inherited)
      style = entity[Style]? || return inner
      layout = entity[Spacing]?.try(&.apply(style.layout)) || style.layout
      inner + margin_extent(layout, vertical, inherited)
    end

    def self.margin_extent(layout : Layout::Style, vertical : Bool, inherited : Layout::WritingDirection = Layout::WritingDirection::LTR) : Float32
      a, b = if vertical
               {layout.margin_top, layout.margin_bottom}
             elsif (layout.writing_direction || inherited).rtl?
               {layout.margin_end || layout.margin_left, layout.margin_start || layout.margin_right}
             else
               {layout.margin_start || layout.margin_left, layout.margin_end || layout.margin_right}
             end
      (a.unit.points? ? a.value : 0_f32) + (b.unit.points? ? b.value : 0_f32)
    end

    def self.leaf_content(entity : Entity, layout : Layout::Style, vertical : Bool) : Tuple(Float32, Bool)
      indicator = 0_f32
      has_leaf = false
      if selected = entity[Selected]?
        has_leaf = true
        indicator = if vertical
                      16_f32
                    else
                      (selected.switch? ? 16_f32 * 1.8_f32 : 16_f32) + 6_f32
                    end
      end

      if rich = entity[RichCaption]?.try(&.label)
        val = if vertical
                {rich.measure(UNCONSTRAINED).height, indicator}.max
              else
                w = nowrap?(entity, layout) ? rich.measure(UNCONSTRAINED).width : rich.min_word_width
                w + indicator
              end
        return {val, true}
      end

      if label = entity[Caption]?.try(&.label)
        val = if vertical
                {label.measure(UNCONSTRAINED).height, indicator}.max
              else
                w = nowrap?(entity, layout) ? label.measure(UNCONSTRAINED).width : label.min_word_width
                w + indicator
              end
        return {val, true}
      end

      {indicator, has_leaf}
    end

    def self.clamp_max(value : Float32, max_len : Layout::Length?) : Float32
      return value if !max_len || max_len.percent?
      {value, max_len.value}.min
    end

    private def self.measure_content(entity : Entity, layout : Layout::Style, vertical : Bool, direction : Layout::WritingDirection) : Tuple(Float32, Bool)
      horizontal_dir = layout.direction.row? || layout.direction.row_reverse?
      is_main_axis = (vertical && !horizontal_dir) || (!vertical && horizontal_dir)
      child_count = 0
      total = 0_f32
      max_child = 0_f32

      entity.children.each do |child|
        next if child.dead?
        child_style = child[Style]? || next
        next unless child_style.layout.display?
        next if child[Shown]?.try(&.value) == false
        next if child_style.layout.absolute?
        child_count += 1
        ext = outer(child, vertical, on_parent_main: is_main_axis, inherited: direction)
        total += ext
        max_child = ext if ext > max_child
      end

      if child_count > 0
        if is_main_axis && !layout.wrap?
          {total + layout.gap * (child_count - 1), true}
        else
          {max_child, true}
        end
      else
        leaf_content(entity, layout, vertical)
      end
    end

    private def self.nowrap?(entity : Entity, layout : Layout::Style) : Bool
      return true if layout.shrink == 0_f32
      return true if entity[Selected]?
      if role = entity[Semantics]?.try(&.role)
        case role
        when .button?, .checkbox?, .switch?, .radio?, .tab?, .menu_item?, .combo_box?, .column_header?
          return true
        end
      end
      false
    end
  end

  # Which side of a `Widgets.split_pane` has layout priority when no explicit
  # split ratio (`Amount`) is set. The priority side grows to fill remaining
  # space (`grow: 1, basis: 0`), while the other side takes the minimum space
  # Yoga computes for its content (`grow: 0, basis: auto`).
  enum SplitPriority
    None
    First
    Second
  end

  # A priority split's non-priority pane size in logical points (e.g. a
  # sidebar's persisted width or a bottom drawer's persisted height). The
  # priority pane takes the remaining space when opening or resizing.
  struct SplitExtent < Garnet::Component
    getter value : Float32

    def initialize(value : Number)
      @value = value.to_f32
    end
  end

  struct SplitDivider < Garnet::Component
    getter? vertical : Bool

    def initialize(@pane : Entity, @minimum : Float32, @maximum : Float32, @vertical : Bool,
                   @first : Entity? = nil, @priority : SplitPriority = SplitPriority::None,
                   @non_priority : Entity? = nil, @divider : Float32 = 6_f32)
    end

    # Writes the pane's `Amount`, clamped to the split bounds.
    def set(value : Float32) : Nil
      return unless value.finite?
      lo, hi = effective_bounds
      @pane << Amount.new(value.clamp(lo, hi))
    end

    def resize(pixels : Float32) : Nil
      return unless pixels.finite?
      max_px = pane_span * max_non_priority_ratio
      min_px = @vertical ? 48_f32 : 0_f32
      upper = {max_px, min_px}.max
      clamped = pixels.clamp(min_px, upper)
      @pane.delete(Amount) if @pane[Amount]?
      @pane << SplitExtent.new(clamped)
    end

    private def max_non_priority_ratio : Float32
      (@priority.first? ? (1_f32 - @minimum) : @maximum).clamp(0.05_f32, 0.9_f32)
    end

    def adjust(direction : Int32) : Nil
      unless @priority.none?
        measured = measured_non_priority_extent
        stored = @pane[SplitExtent]?.try(&.value)
        base = if !@vertical && stored
                 {stored, measured}.max
               else
                 stored || measured
               end
        delta = (@priority.first? ? -direction : direction) * 16_f32
        resize(base + delta)
        return
      end
      current = @pane[Amount]?.try(&.value) || measured_ratio
      set(current + direction * 0.025_f32)
    end

    private def effective_bounds : Tuple(Float32, Float32)
      if pane = @pane[SplitPane]?
        box = @pane[Box]?.try(&.rect)
        span = box ? (@vertical ? box.height : box.width) : 0_f32
        pane.effective_bounds(@pane, span)
      else
        {@minimum, @maximum}
      end
    end

    private def pane_span : Float32
      if pane_box = @pane[Box]?.try(&.rect)
        span = @vertical ? pane_box.height : pane_box.width
        return span if span > 0_f32
      end
      1000_f32
    end

    private def measured_non_priority_extent : Float32
      if box = @non_priority.try(&.[Box]?.try(&.rect))
        return @vertical ? box.height : box.width
      end
      200_f32
    end

    private def measured_ratio : Float32
      if (pane_box = @pane[Box]?.try(&.rect)) && (first_box = @first.try(&.[Box]?.try(&.rect)))
        span = @vertical ? pane_box.height : pane_box.width
        extent = @vertical ? first_box.height : first_box.width
        return (extent / span).clamp(@minimum, @maximum) if span > 0_f32
      end
      0.5_f32
    end
  end

  # :nodoc:
  # How a `Widgets.split_pane` lays out its sides, derived before layout
  # from the pane's `Amount` / `SplitExtent`, its `SplitPriority`, and whether
  # either side's content is `Collapsed`. Styles are written only on change.
  struct SplitPane < Garnet::Component
    # :nodoc:
    class Applied
      property auto_state : Tuple(Float32?, Bool, Bool)? = nil
      property state : Tuple(Float32, Bool, Bool, Float32, Float32, Float32)? = nil
      property world_rev : UInt64? = nil
    end

    @applied = Applied.new

    def initialize(@first : Entity, @second : Entity, @a : Entity, @b : Entity, @handle : Entity,
                   @minimum : Float32, @maximum : Float32, @collapsed_extent : Float32,
                   @vertical : Bool = false, @priority : SplitPriority = SplitPriority::None,
                   @auto_max : Float32 = 0.4_f32, @divider : Float32 = 6_f32)
    end

    protected def minimum_extent(vertical : Bool) : Float32
      first_closed = !@first[Collapsed]?.nil?
      second_closed = !@second[Collapsed]?.nil?
      same_axis = (vertical == @vertical)
      min_a = first_closed ? (same_axis ? @collapsed_extent : 0_f32) : MinExtent.compute(@first, vertical, on_parent_main: same_axis)
      min_b = second_closed ? (same_axis ? @collapsed_extent : 0_f32) : MinExtent.compute(@second, vertical, on_parent_main: same_axis)
      if same_axis
        div = (!first_closed && !second_closed) ? @divider : 0_f32
        min_a + min_b + div
      else
        {min_a, min_b}.max
      end
    end

    protected def effective_bounds(pane : Entity, span : Float32) : Tuple(Float32, Float32)
      first_closed = !@first[Collapsed]?.nil?
      second_closed = !@second[Collapsed]?.nil?
      return {@minimum, @maximum} if first_closed || second_closed || !(span.finite? && span > 0_f32)
      min_a = MinExtent.compute(@first, @vertical, on_parent_main: true)
      min_b = MinExtent.compute(@second, @vertical, on_parent_main: true)
      bounds_for(min_a, min_b, span)
    end

    protected def apply(pane : Entity) : Nil
      amount = pane[Amount]?.try(&.value)
      if amount.nil? && !@priority.none?
        @applied.state = nil
        apply_priority(pane[SplitExtent]?.try(&.value))
        return
      end
      @applied.auto_state = nil
      value = amount || 0.5_f32
      first_closed = !@first[Collapsed]?.nil?
      second_closed = !@second[Collapsed]?.nil?
      box = pane[Box]?.try(&.rect)
      span = box ? (@vertical ? box.height : box.width) : 0_f32
      world = pane.world
      if world && (prev = @applied.state) && @applied.world_rev == world.revision &&
         prev[0] == value && prev[1] == first_closed && prev[2] == second_closed && prev[5] == span
        return
      end
      min_a = first_closed ? @collapsed_extent : MinExtent.compute(@first, @vertical, on_parent_main: true)
      min_b = second_closed ? @collapsed_extent : MinExtent.compute(@second, @vertical, on_parent_main: true)
      state = {value, first_closed, second_closed, min_a, min_b, span}
      if state == @applied.state
        @applied.world_rev = world.try(&.revision)
        return
      end
      @applied.state = state

      # The box still describes the previous frame. Let flex layout enforce
      # each side's minimum against the incoming size in this frame.
      clamped = value.finite? ? value.clamp(@minimum, @maximum) : @minimum

      applied_min_a, applied_min_b = if !first_closed && !second_closed
                                       usable = span > 0_f32 ? {span - @divider, 0_f32}.max : Float32::MAX
                                       if span > 0_f32 && min_a + min_b > usable && (min_a + min_b) > 0_f32
                                         scale = usable / (min_a + min_b)
                                         {min_a * scale, min_b * scale}
                                       else
                                         {min_a, min_b}
                                       end
                                     else
                                       {first_closed ? 0_f32 : min_a, second_closed ? 0_f32 : min_b}
                                     end

      a_min_w, a_min_h = @vertical ? {0_f32, applied_min_a} : {applied_min_a, 0_f32}
      b_min_w, b_min_h = @vertical ? {0_f32, applied_min_b} : {applied_min_b, 0_f32}

      flexible_a = Layout::Style.new(grow: 1_f32, min_width: a_min_w, min_height: a_min_h, basis: Layout::Length.points(0_f32))
      flexible_b = Layout::Style.new(grow: 1_f32, min_width: b_min_w, min_height: b_min_h, basis: Layout::Length.points(0_f32))
      rail = Layout::Style.new(min_width: 0_f32, min_height: 0_f32, basis: Layout::Length.points(@collapsed_extent), shrink: 0_f32)
      # Yoga caches a percentage flex basis in pixels on retained nodes.
      # A percentage dimension follows the current parent even if the only
      # change is a sibling opening or closing outside this entire split.
      share = Layout::Length.percent(clamped * 100_f32)
      proportional = Layout::Style.new(min_width: a_min_w, min_height: a_min_h, shrink: 1_f32,
        width: @vertical ? nil : share, height: @vertical ? share : nil)
      hide_when_collapsed = @collapsed_extent == 0_f32
      a_layout = first_closed ? rail : (second_closed ? flexible_a : proportional)
      b_layout = second_closed ? rail : flexible_b
      @a << @a[Style].with_layout(a_layout).with_display(!(hide_when_collapsed && first_closed))
      @b << @b[Style].with_layout(b_layout).with_display(!(hide_when_collapsed && second_closed))
      @handle << @handle[Style].with_display(!first_closed && !second_closed)
      @applied.world_rev = world.try(&.revision)
    end

    private def bounds_for(min_a : Float32, min_b : Float32, span : Float32) : Tuple(Float32, Float32)
      lo = {@minimum, (min_a / span).clamp(0_f32, 1_f32)}.max
      hi = {@maximum, ((span - @divider - min_b) / span).clamp(0_f32, 1_f32)}.min
      if lo > hi
        usable = {span - @divider, 0_f32}.max
        share = if min_a + min_b > 0_f32
                  (usable * (min_a / (min_a + min_b)) / span).clamp(@minimum, @maximum)
                else
                  {@minimum, @maximum}.min
                end
        {share, share}
      else
        {lo, hi}
      end
    end

    private def apply_priority(extent : Float32?) : Nil
      first_closed = !@first[Collapsed]?.nil?
      second_closed = !@second[Collapsed]?.nil?
      state = {extent, first_closed, second_closed}
      return if state == @applied.auto_state
      @applied.auto_state = state
      flexible = Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: Layout::Length.points(0_f32))
      rail = Layout::Style.new(min_width: 0_f32, min_height: 0_f32, basis: Layout::Length.points(@collapsed_extent), shrink: 0_f32)
      hide_when_collapsed = @collapsed_extent == 0_f32
      non_priority_layout = priority_side_layout(extent)
      if @priority.first?
        a_layout = first_closed ? rail : flexible
        b_layout = second_closed ? rail : (first_closed ? flexible : non_priority_layout)
      else
        a_layout = first_closed ? rail : (second_closed ? flexible : non_priority_layout)
        b_layout = second_closed ? rail : flexible
      end
      @a << @a[Style].with_layout(a_layout).with_display(!(hide_when_collapsed && first_closed))
      @b << @b[Style].with_layout(b_layout).with_display(!(hide_when_collapsed && second_closed))
      @handle << @handle[Style].with_display(!first_closed && !second_closed)
    end

    private def priority_side_layout(extent : Float32?) : Layout::Style
      max_ratio = (@priority.first? ? (1_f32 - @minimum) : @maximum)
      cap_ratio = (extent ? max_ratio : @auto_max).clamp(0.05_f32, 0.9_f32)
      cap = Layout::Length.percent(cap_ratio * 100_f32)
      if @vertical
        if extent && extent.finite? && extent > 0_f32
          Layout::Style.new(
            grow: 0_f32, shrink: 0_f32,
            min_width: 0_f32, min_height: Layout::Length.points(48_f32),
            max_height: cap,
            basis: Layout::Length.points(extent),
          )
        else
          Layout::Style.new(grow: 0_f32, shrink: 1_f32, min_width: 0_f32, min_height: 0_f32, max_height: cap)
        end
      else
        # Keep flex-basis auto and apply any persisted width as `min_width` with
        # `shrink: 0`: Yoga automatically enforces `max(content_min_width, extent)`
        # so the sidebar can never be crushed narrower than its contents.
        min_w = if extent && extent.finite? && extent > 0_f32
                  Layout::Length.points(extent)
                else
                  Layout::Length.points(0_f32)
                end
        Layout::Style.new(grow: 0_f32, shrink: 0_f32, min_width: min_w, min_height: 0_f32, max_width: cap)
      end
    end
  end

  module Widgets
    # Fixed-height rows reuse slots. The block builds each slot's content
    # once and receives the slot row, whose `RowIndex` the list updates
    # before layout as it scrolls; bind the content to it:
    #
    # ```
    # UI::Widgets.virtual_list(items.size, 24_f32, 200_f32) do |slot|
    #   row = UI::Widgets.label(UI::Label.new("", family))
    #   row << UI::Bind.text { items[slot[UI::RowIndex].value].name }
    #   row
    # end
    # ```
    def self.virtual_list(count : Int32, row_height : Float32, height : Float32,
                          &build : Entity -> Entity) : Entity
      unless count >= 0 && row_height.finite? && row_height > 0 && height.finite? && height > 0 &&
             (count * row_height).finite?
        raise ArgumentError.new("Expected a nonnegative item count and positive finite virtual list dimensions")
      end
      visible_count = {(height / row_height).ceil.to_f64 + 1, count.to_f64}.min.to_i32
      build_virtual_list(count, row_height, height, visible_count, nil, build)
    end

    # A virtual list whose row count is *count*'s result, read before every
    # layout, and whose height is whatever *layout* gives it (by default it
    # fills its container). It keeps one slot per visible row, adding
    # slots when it grows taller, and like the fixed-count list writes
    # each slot's `RowIndex` as it scrolls or the count changes. Bind slot
    # content to the index and to the revision of the data it shows:
    #
    # ```
    # UI::Widgets.virtual_list(-> { rows.size }, 24_f32) do |slot|
    #   row = UI::Widgets.label(UI::Label.new("", family))
    #   row << UI::Bind.text(-> { (slot[UI::RowIndex].value.to_u64 << 32) ^ rows_revision }) do
    #     rows[slot[UI::RowIndex].value]?.try(&.name) || ""
    #   end
    #   row
    # end
    # ```
    #
    # Until its first layout it builds *initial* slots. For a bounded vertical
    # viewport, *fit* can choose the row template from the measured width.
    # Return true to rebuild slots when the template changes.
    def self.virtual_list(count : Proc(Int32), row_height : Float32, *,
                          layout : Layout::Style = Layout::Style.new(grow: 1_f32, min_height: 0_f32,
                            basis: Layout::Length.points(0_f32)),
                          initial : Int32 = 16, offsets : Proc(Array(Float32))? = nil,
                          fit : Proc(Float32, ScrollPosition, Bool)? = nil, &build : Entity -> Entity) : Entity
      raise ArgumentError.new("Virtual list rows need a positive finite height") unless row_height.finite? && row_height > 0
      raise ArgumentError.new("A virtual list starts with at least one slot") unless initial > 0
      root = scroll_view(layout)
      extent = panel(Style.new(layout: Layout::Style.new(height: Layout::Length.points(0_f32), shrink: 0_f32)))
      root << extent
      root << LiveRows.new(extent, count, row_height, initial, build, offsets, fit)
      root
    end

    # Precomputed row heights index the existing slots by their prefix offsets.
    def self.virtual_list(row_heights : Indexable(Float32), height : Float32,
                          &build : Entity -> Entity) : Entity
      raise ArgumentError.new("Viewport height must be positive and finite") unless height.finite? && height > 0
      offsets = [0_f32]
      row_heights.each do |row_height|
        next_offset = offsets.last + row_height
        unless next_offset.finite? && next_offset > offsets.last
          raise ArgumentError.new("Row heights must be positive and distinctly representable")
        end
        offsets << next_offset
      end
      count = row_heights.size
      visible_count = finish = 0
      count.times do |first|
        limit = offsets[first + 1] + height
        while finish < count && offsets[finish] < limit
          finish += 1
        end
        visible_count = {visible_count, finish - first}.max
      end
      build_virtual_list(count, 1_f32, height, visible_count, offsets, build)
    end

    private def self.build_virtual_list(count, row_height, height, visible_count, offsets : Array(Float32)?, build)
      root = scroll_view(Layout::Style.new(height: Layout::Length.points(height), shrink: 0_f32))
      extent = offsets ? offsets.last : count * row_height
      root << panel(Style.new(layout: Layout::Style.new(height: Layout::Length.points(extent), shrink: 0_f32)))
      slots = Array(Entity).new
      visible_count.times do |index|
        top = offsets ? offsets[index] : index * row_height
        row_size = offsets ? offsets[index + 1] - top : row_height
        row = panel(Style.new(layout: Layout::Style.new(width: Layout::Length.percent(100_f32),
          height: Layout::Length.points(row_size), absolute: true, y: top, shrink: 0_f32), clip: true))
        row << RowIndex.new(index)
        row << build.call(row)
        root << row
        slots << row
      end
      root << VirtualRows.new(slots, count, row_height, height, offsets)
      root
    end

    # Two panes with a divider. The pane's `Amount` is the first side's
    # share (*ratio* initially); dragging the divider writes it, and so can
    # you. Pass `ratio: nil` with *priority* (`:first` or `:second`) to let
    # Yoga size the non-priority side to its minimum required space while the
    # priority side claims remaining space (capped at *auto_max*). Give either
    # side's content `Collapsed` to shrink it to a *collapsed_extent* rail
    # (hidden when that is 0).
    def self.split_pane(first : Entity, second : Entity, ratio : Float32? = 0.5_f32,
                        *, vertical = false, resizable = true, divider = 6_f32, minimum = 0.1_f32, maximum = 0.9_f32,
                        collapsed_extent = 30_f32, priority : SplitPriority = SplitPriority::None,
                        auto_max : Float32 = 0.4_f32, extent : Float32? = nil,
                        layout : Layout::Style = Layout::Style.new) : Entity
      unless {divider, minimum, maximum, collapsed_extent, auto_max}.all?(&.finite?) &&
             (ratio.nil? ? !priority.none? : ratio.finite?) &&
             (extent.nil? || (extent.finite? && extent >= 0_f32)) &&
             divider > 0 && collapsed_extent >= 0 && 0 <= minimum < maximum <= 1 && 0 < auto_max <= 1
        raise ArgumentError.new("Expected valid divider width and split bounds")
      end
      root = panel(Style.new(layout: layout.with_direction(vertical ? Layout::Direction::Column : Layout::Direction::Row)))
      a = panel(Style.new(layout: Layout::Style.new(min_width: 0_f32, min_height: 0_f32), clip: true))
      a << first
      flexible = Layout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: Layout::Length.points(0_f32))
      b = panel(Style.new(layout: flexible, clip: true))
      b << second
      handle_layout = Layout::Style.new(basis: Layout::Length.points(divider), shrink: 0_f32)
      handle_style = Style.new(layout: handle_layout)
      handle = resizable ? button(style: handle_style) : panel(handle_style)
      handle << SplitHandle.new
      root << a
      root << handle
      root << b
      root << Amount.new(ratio) if ratio && (priority.none? || extent.nil?)
      root << SplitExtent.new(extent) if extent && !priority.none?
      pane = SplitPane.new(first, second, a, b, handle, minimum, maximum, collapsed_extent,
        vertical: vertical, priority: priority, auto_max: auto_max, divider: divider)
      root << pane
      pane.apply(root)
      return root unless resizable
      non_priority = priority.first? ? b : (priority.second? ? a : nil)
      control = SplitDivider.new(root, minimum, maximum, vertical, a, priority, non_priority, divider)
      handle << control
      shape = vertical ? CursorShape::ResizeVertical : CursorShape::ResizeHorizontal
      handle << CursorHint.new(shape, shape)
      handle << Semantics.new(:separator)
      interaction = handle[Interactive].state
      grab = 0_f32
      interaction.on(:pointer_down) do |event|
        if point = event.local_position
          grab = vertical ? point[1] : point[0]
        end
      end
      interaction.on(:pointer_move) do |event|
        if interaction.pressed? && (point = event.local_position)
          bounds = root[Box].rect
          handle_box = handle[Box].rect
          offset, span = vertical ? {handle_box.y + point[1], bounds.height} : {handle_box.x + point[0], bounds.width}
          if span > 0
            if priority.none?
              event.defer { control.set((offset - grab) / span) }
            else
              desired = priority.second? ? (offset - grab) : (span - (offset - grab) - divider)
              event.defer { control.resize(desired) }
            end
          end
        end
      end
      root
    end
  end
end
