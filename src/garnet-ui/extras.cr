module Garnet::UI
  record TableColumn(T), title : String, text : Proc(T, String), compare : Proc(T, T, Int32)? = nil,
    header : RichLabel? = nil, rich_text : Proc(T, RichLabel)? = nil do
    def self.rich(title : RichLabel, compare : Proc(T, T, Int32)? = nil, &render : T -> RichLabel) : self
      new(title.plain_text, ->(row : T) { render.call(row).plain_text }, compare, title, render)
    end
  end

  class TreeItem
    getter id : Symbol, title : Label, children : Indexable(TreeItem)

    def initialize(@id, @title, children : Enumerable(TreeItem) = [] of TreeItem)
      @children = children.to_a
    end
  end

  # A tree row with children; the children container's `Shown` says
  # whether the branch is open.
  struct TreeBranch < Garnet::Component
    getter children : Entity

    def initialize(@children : Entity)
    end

    def open? : Bool
      @children[Shown]?.try(&.value) || false
    end

    # Opens or closes the branch.
    def open(value : Bool) : Nil
      @children << Shown.new(value)
    end
  end

  # Keyboard navigation hook attached to a command palette's search field so
  # arrows, page keys, Tab/Shift+Tab, and Enter drive the result list while
  # typing continues to filter.
  struct CommandPaletteControl < Garnet::Component
    getter on_move : Proc(Int32, Bool, Nil)
    getter on_activate : Proc(Nil)

    def initialize(@on_move, @on_activate)
    end

    def move(delta : Int32, *, wrap : Bool = true) : Nil
      @on_move.call(delta, wrap)
    end

    def activate : Nil
      @on_activate.call
    end
  end

  private class CommandPaletteState
    ROW_HEIGHT = 28_f32
    ROW_GAP    =  2_f32
    ROW_STEP   = ROW_HEIGHT + ROW_GAP

    private record Entry, entity : Entity, action : MenuAction, needle : String

    @entries : Array(Entry)
    @visible : Array(Entry)
    @selected : Int32? = nil
    @last_revision : UInt64 = UInt64::MAX

    def initialize(@dialog : Entity, @results : Entity, @buffer : TextBuffer,
                   actions : Indexable(MenuAction), @fallback_height : Float32)
      @entries = actions.map do |action|
        item_style = Style.new(
          layout: Layout::Style.new(height: Layout::Length.points(ROW_HEIGHT), padding: 4_f32, shrink: 0_f32, min_width: 0_f32),
          clip: true,
          enabled: action.enabled,
        )
        item = Widgets.button(action.label, item_style)
        item << MenuItem.new
        item << Semantics.new(:menu_item)
        item[Interactive].state.on(:click) do |event|
          event.defer do
            @dialog << Shown.new(false)
            action.run.call
          end
        end
        @results << item
        Entry.new(item, action, action.label.text.downcase)
      end
      @visible = [] of Entry
      sync(reset_scroll: true)
    end

    def reset : Nil
      @buffer.replace_all("")
      @last_revision = UInt64::MAX
      sync(reset_scroll: true)
    end

    def sync(*, reset_scroll : Bool = false) : Nil
      rev = @buffer.revision
      return if rev == @last_revision && !reset_scroll
      @last_revision = rev
      tokens = @buffer.text.downcase.split
      @visible.clear
      @entries.each do |entry|
        matches = tokens.all? { |token| entry.needle.includes?(token) }
        entry.entity << entry.entity[Style].with_display(matches)
        @visible << entry if matches
      end
      @selected = @visible.index(&.action.enabled) || (@visible.empty? ? nil : 0)
      @results[Scroll].position.offset = 0_f32
      apply_selection
    end

    def move(delta : Int32, wrap : Bool) : Nil
      sync
      return if @visible.empty?
      step = delta >= 0 ? 1 : -1
      count = delta.abs
      current = @selected || (step > 0 ? -1 : @visible.size)
      if count == 1
        @selected = step_enabled(current, step, wrap)
      else
        target = (current + delta).clamp(0, @visible.size - 1)
        @selected = nearest_enabled(target, step)
      end
      apply_selection
      scroll_selected_into_view
    end

    def activate : Nil
      sync
      idx = @selected || return
      entry = @visible[idx]? || return
      return unless entry.action.enabled
      @dialog << Shown.new(false)
      entry.action.run.call
    end

    private def step_enabled(start : Int32, step : Int32, wrap : Bool) : Int32?
      size = @visible.size
      idx = start
      size.times do
        candidate = idx + step
        if wrap
          candidate %= size
        elsif candidate < 0 || candidate >= size
          break
        end
        return candidate if @visible[candidate].action.enabled
        idx = candidate
      end
      @selected
    end

    private def nearest_enabled(target : Int32, step : Int32) : Int32?
      return target if @visible[target].action.enabled
      step_enabled(target, step, false) || step_enabled(target, -step, false) || @selected
    end

    private def apply_selection : Nil
      active = @selected.try { |idx| @visible[idx]?.try(&.entity) }
      @entries.each { |entry| StateSystem.mark(entry.entity, Current, entry.entity.same?(active)) }
    end

    private def scroll_selected_into_view : Nil
      idx = @selected || return
      top = idx * ROW_STEP
      bottom = top + ROW_HEIGHT
      view_h = @results[Bounds]?.try(&.rect).try(&.height) || @fallback_height
      return unless view_h > 0_f32
      scroll = @results[Scroll].position
      if top < scroll.offset
        scroll.offset = top
      elsif bottom > scroll.offset + view_h
        scroll.offset = bottom - view_h
      end
    end
  end

  module Widgets
    # A dialog that filters *actions* by the words typed in its search
    # field. Open it by writing `Shown.new(true)` to the returned dialog;
    # running an action closes it. Supports keyboard navigation with Up/Down,
    # PageUp/PageDown, Tab/Shift+Tab, Enter, and Escape.
    def self.command_palette(root : Entity, actions : Indexable(MenuAction),
                             family : Text::FontFamily, *, width = 400_f32, height = 310_f32) : Entity
      node = dialog(root, width, height, label: "Command palette")
      node << Style.new(layout: Layout::Style.new(
        width: Layout::Length.points(width),
        height: Layout::Length.points(height),
        absolute: true,
        padding: 8_f32,
        gap: 6_f32,
      ))
      field = TextField.new("", family)
      search = text_field(field, Style.new(
        layout: Layout::Style.new(height: Layout::Length.points(36_f32), padding: 8_f32, shrink: 0_f32),
        clip: true,
      ))
      search << Semantics.new(:text_field, "Search commands")
      results = scroll_view(Layout::Style.new(
        grow: 1_f32,
        min_height: 0_f32,
        min_width: 0_f32,
        basis: Layout::Length.points(0_f32),
        gap: CommandPaletteState::ROW_GAP,
      ))
      results << Bounds.new
      node << search
      node << results
      buffer = field.buffer
      fallback_height = {height - 58_f32, CommandPaletteState::ROW_HEIGHT}.max
      state = CommandPaletteState.new(node, results, buffer, actions, fallback_height)
      search << CommandPaletteControl.new(
        ->(delta : Int32, wrap : Bool) { state.move(delta, wrap) },
        -> { state.activate },
      )
      UI.bind(results, Bind.apply(-> { buffer.text }, -> { buffer.revision }) do |_, _|
        state.sync
      end)
      UI.bind(search, Bind.apply(-> { node[Shown]?.try(&.value) || false }) do |_, visible|
        state.reset if visible
      end)
      node
    end

    # Omit height to flow a small table inside another scroll view. In that
    # case row_height is a minimum and each row fits its tallest wrapped cell.
    def self.data_table(rows : Indexable(T), columns : Indexable(TableColumn(T)), family : Text::FontFamily,
                        *, height : Float32? = nil, row_height = 26_f32, on_link : Proc(String, Nil)? = nil) : Entity forall T
      if columns.empty? || !row_height.finite? || row_height <= 0 || (height && height <= row_height)
        raise ArgumentError.new("A data table requires columns and room for its rows")
      end
      table = panel(Style.new(layout: Layout::Style.new(shrink: 0, min_width: 0)))
      table << Semantics.new(:table)
      headings = panel(Style.new(layout: Layout::Style.new(direction: :row, shrink: 0_f32)))
      table << headings
      source = rows.to_a.dup
      ordered = source
      order_revision = 0_u64
      sort_index = nil.as(Int32?)
      ascending = true
      cell_style = Style.new(layout: Layout::Style.new(grow: 1, basis: 0, min_width: 0,
        min_height: row_height, height: height ? row_height : nil, padding: 3), clip: true)
      columns.each_with_index do |column, index|
        header = button(style: cell_style)
        if title = column.header
          header << RichCaption.new(title, on_link)
        else
          header << Caption.new(Label.new(column.title, family, 15_f32))
        end
        header << TableHeader.new
        header << Semantics.new(:column_header)
        header[Interactive].state.on(:click) do |event|
          next if header[RichCaption]?.try(&.follow_link(event))
          event.defer do
            ascending = sort_index == index ? !ascending : true
            sort_index = index
            ordered = sorted_rows(source, column, ascending)
            order_revision &+= 1
            nil
          end
        end
        headings << header
      end
      build_row = ->(index : Proc(Int32)) do
        row = panel(Style.new(layout: Layout::Style.new(direction: :row, shrink: 0)))
        row << Semantics.new(:row)
        columns.each do |column|
          cell = panel(cell_style)
          cell << Semantics.new(:cell)
          cell << TableCell.new
          if render = column.rich_text
            enable_rich_links(cell, on_link)
            cell << Bind.apply(-> { render.call(ordered[index.call]) },
              -> { (order_revision << 32) | index.call.to_u64 }) do |target, label|
              target << RichCaption.new(label, on_link)
            end
          else
            cell << Caption.new(Label.new("", family, 14_f32))
            cell << Bind.text { column.text.call(ordered[index.call]) }
          end
          row << cell
        end
        row
      end
      if height
        table << virtual_list(source.size, row_height, height - row_height) do |slot|
          build_row.call(-> { slot[RowIndex].value })
        end
      else
        source.size.times { |index| table << build_row.call(-> { index }) }
      end
      table
    end

    private def self.sorted_rows(source : Array(T), column : TableColumn(T), ascending : Bool) : Array(T) forall T
      order = column.compare
      sorted = source.each_with_index.to_a.sort do |(a, ai), (b, bi)|
        sign = order ? order.call(a, b) : column.text.call(a) <=> column.text.call(b)
        sign.zero? ? (ai <=> bi) : (ascending ? sign : (0 <=> sign))
      end
      sorted.map(&.[0])
    end

    # Independent toggles; each item's `Checked` starts from *selected* (indices).
    def self.toggle_group(labels : Indexable(Label), *, selected : Enumerable(Int32) = [] of Int32,
                          style : Style = Style.new) : Entity
      root = panel(style)
      on = selected.to_set
      labels.each_with_index do |label, index|
        item = button(label, control_style)
        item << Semantics.new(:checkbox)
        item << Selected.new
        item << Checked.new(on.includes?(index))
        item[Interactive].state.on(:click) do |event|
          event.defer { item << Checked.new(!(item[Checked]?.try(&.value) || false)); nil }
        end
        root << item
      end
      root
    end

    # Sections whose bodies show while their heading is the root's `Choice`
    # (*active* initially; nil for none). Clicking an open heading closes it.
    def self.accordion(labels : Indexable(Label), contents : Indexable(Entity), *, active : Int32? = nil,
                       style : Style = Style.new) : Entity
      raise ArgumentError.new("Accordion requires matching section headings and bodies") unless labels.size == contents.size
      root = panel(style)
      root << Choice.new(active)
      labels.each_with_index do |title, index|
        heading = button(title, control_style)
        heading << Selected.new
        heading << Bind.compute(Checked) { root[Choice]?.try(&.value) == index }
        heading[Interactive].state.on(:click) do |event|
          event.defer { root << Choice.new(root[Choice]?.try(&.value) == index ? nil : index); nil }
        end
        content = contents[index]
        UI.bind(content, Bind.compute(Shown) { root[Choice]?.try(&.value) == index })
        root << heading
        root << content
      end
      root
    end

    # A tree whose `SelectedId` is the selected item's id (*selected* initially).
    def self.tree(items : Enumerable(TreeItem), *, selected : Symbol? = nil, style : Style = Style.new) : Entity
      root = panel(style)
      root << Semantics.new(:tree)
      root << SelectedId.new(selected)
      items.each { |item| root << tree_row(item, root) }
      root
    end

    private def self.tree_row(item : TreeItem, tree : Entity) : Entity
      root = panel
      button = button(item.title, control_style)
      button << Semantics.new(:tree_item)
      button << Selected.new
      button << Bind.compute(Checked) { tree[SelectedId]?.try(&.value) == item.id }
      root << button
      children = nil.as(Entity?)
      button[Interactive].state.on(:click) do |event|
        event.defer do
          tree << SelectedId.new(item.id)
          children.try { |branch| branch << Shown.new(!(branch[Shown]?.try(&.value) || false)) }
          nil
        end
      end
      unless item.children.empty?
        branch = panel(Style.new(layout: Layout::Style.new(margin: 6_f32)))
        branch << Shown.new(false)
        item.children.each { |child| branch << tree_row(child, tree) }
        button << TreeBranch.new(branch)
        root << branch
        children = branch
      end
      root
    end
  end
end
