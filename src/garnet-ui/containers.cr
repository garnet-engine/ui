module Garnet::UI
  private struct VirtualRows < Garnet::Component
    def initialize(@slots : Array(Tuple(Entity, Signals::State(Int32))), @count : Int32, @row_height : Float32, @height : Float32,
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
      Signals.batch do
        @slots.each_with_index do |(row, index), slot|
          value = first + slot
          style = row[Style]
          if value < @count
            if value != index.get || !style.layout.display?
              top = offsets ? offsets[value] : value * @row_height
              layout = style.layout.with_position(y: top).with_display(true)
              if offsets
                layout = layout.with_height(Layout::Length.points(offsets[value + 1] - top))
              end
              row << style.with_layout(layout)
              index.set(value)
            end
          elsif style.layout.display?
            row << style.with_display(false)
          end
        end
      end
    end
  end

  struct SplitDivider < Garnet::Component
    getter? vertical : Bool

    def initialize(@ratio : Signals::State(Float32), @minimum : Float32, @maximum : Float32, @vertical : Bool)
    end

    def set(value : Float32) : Nil
      @ratio.set(value.clamp(@minimum, @maximum)) if value.finite?
    end

    def adjust(direction : Int32) : Nil
      set(@ratio.get + direction * 0.025_f32)
    end
  end

  module Widgets
    # Fixed-height rows reuse slots. The index signal is updated before layout.
    def self.virtual_list(count : Int32, row_height : Float32, height : Float32,
                          &build : Signals::Readable(Int32) -> Entity) : Entity
      unless count >= 0 && row_height.finite? && row_height > 0 && height.finite? && height > 0 &&
             (count * row_height).finite?
        raise ArgumentError.new("Expected a nonnegative item count and positive finite virtual list dimensions")
      end
      visible_count = {(height / row_height).ceil.to_f64 + 1, count.to_f64}.min.to_i32
      build_virtual_list(count, row_height, height, visible_count, nil, build)
    end

    # Precomputed row heights index the existing slots by their prefix offsets.
    def self.virtual_list(row_heights : Indexable(Float32), height : Float32,
                          &build : Signals::Readable(Int32) -> Entity) : Entity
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
      slots = Array(Tuple(Entity, Signals::State(Int32))).new
      visible_count.times do |index|
        value = Signals::State(Int32).new(index)
        top = offsets ? offsets[index] : index * row_height
        row_size = offsets ? offsets[index + 1] - top : row_height
        row = panel(Style.new(layout: Layout::Style.new(width: Layout::Length.percent(100_f32),
          height: Layout::Length.points(row_size), absolute: true, y: top, shrink: 0_f32), clip: true))
        row << build.call(value)
        root << row
        slots << {row, value}
      end
      root << VirtualRows.new(slots, count, row_height, height, offsets)
      root
    end

    def self.split_pane(first : Entity, second : Entity, ratio : Signals::State(Float32),
                        *, vertical = false, resizable = true, divider = 6_f32, minimum = 0.1_f32, maximum = 0.9_f32,
                        collapsed_first : Signals::Readable(Bool)? = nil,
                        collapsed_second : Signals::Readable(Bool)? = nil, collapsed_extent = 30_f32,
                        layout : Layout::Style = Layout::Style.new) : Entity
      unless {divider, minimum, maximum, ratio.get, collapsed_extent}.all?(&.finite?) &&
             divider > 0 && collapsed_extent >= 0 && 0 <= minimum < maximum <= 1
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
      handle << BoxStyle.new(fill: :border)
      root << a
      root << handle
      root << b
      scope = Scope.new
      root << Retained.new(scope)
      hide_when_collapsed = collapsed_extent == 0_f32
      rail = Layout::Style.new(min_width: 0_f32, min_height: 0_f32, basis: Layout::Length.points(collapsed_extent), shrink: 0_f32)
      split = Signals::Computed(Tuple(Float32, Bool, Bool)).new do
        {ratio.get, collapsed_first.try(&.get) || false, collapsed_second.try(&.get) || false}
      end
      scope.bind(split) do |(value, first_closed, second_closed)|
        basis = Layout::Length.percent(value.finite? ? value.clamp(minimum, maximum) * 100_f32 : minimum * 100_f32)
        proportional = Layout::Style.new(min_width: 0_f32, min_height: 0_f32, basis: basis, shrink: 0_f32)
        a_layout = first_closed ? rail : (second_closed ? flexible : proportional)
        b_layout = second_closed ? rail : flexible
        a << a[Style].with_layout(a_layout).with_display(!(hide_when_collapsed && first_closed))
        b << b[Style].with_layout(b_layout).with_display(!(hide_when_collapsed && second_closed))
        handle << handle[Style].with_display(!first_closed && !second_closed)
      end
      return root unless resizable
      control = SplitDivider.new(ratio, minimum, maximum, vertical)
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
        if interaction.pressed.get && (point = event.local_position)
          bounds = root[Box].rect
          handle_box = handle[Box].rect
          offset, span = vertical ? {handle_box.y + point[1], bounds.height} : {handle_box.x + point[0], bounds.width}
          event.defer { control.set((offset - grab) / span) } if span > 0
        end
      end
      root
    end
  end
end
