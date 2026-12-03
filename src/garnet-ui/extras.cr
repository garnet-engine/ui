module Garnet::UI
  record TableColumn(T), title : String, text : Proc(T, String), compare : Proc(T, T, Int32)? = nil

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

  module Widgets
    # A dialog that filters *actions* by the words typed in its search
    # field. Open it by writing `Shown.new(true)` to the returned dialog;
    # running an action closes it.
    def self.command_palette(root : Entity, actions : Indexable(MenuAction),
                             family : Text::FontFamily, *, width = 400_f32, height = 310_f32) : Entity
      node = dialog(root, width, height, label: "Command palette")
      field = TextField.new("", family)
      search = text_field(field)
      search << Semantics.new(:text_field, "Search commands")
      results = scroll_view(Layout::Style.new(grow: 1_f32, basis: Layout::Length.points(0_f32)))
      node << search
      node << results
      items = actions.map do |action|
        item = button(action.label, control_style.with_enabled(action.enabled))
        item << MenuItem.new
        item << Semantics.new(:menu_item)
        item[Interactive].state.on(:click) do |event|
          event.defer do
            node << Shown.new(false)
            action.run.call
          end
        end
        results << item
        {item, action.label.text.downcase}
      end
      buffer = field.buffer
      UI.bind(results, Bind.apply(-> { buffer.text }, -> { buffer.revision }) do |list, text|
        tokens = text.downcase.split
        items.each { |(item, title)| item << item[Style].with_display(tokens.all? { |token| title.includes?(token) }) }
        list[Scroll].position.offset = 0_f32
      end)
      UI.bind(search, Bind.apply(-> { node[Shown]?.try(&.value) || false }) do |_, visible|
        buffer.replace_all("") if visible
      end)
      node
    end

    def self.data_table(rows : Indexable(T), columns : Indexable(TableColumn(T)), family : Text::FontFamily,
                        *, height : Float32, row_height = 26_f32) : Entity forall T
      raise ArgumentError.new("A data table requires columns and room for its rows") unless columns.size > 0 && height > row_height
      table = panel
      table << Semantics.new(:table)
      headings = panel(Style.new(layout: Layout::Style.new(direction: :row, shrink: 0_f32)))
      table << headings
      source = rows.to_a.dup
      ordered = source
      order_revision = 0_u64
      sort_index = nil.as(Int32?)
      ascending = true
      cell_style = Style.new(layout: Layout::Style.new(grow: 1_f32, basis: Layout::Length.points(0_f32),
        height: Layout::Length.points(row_height), padding: 3_f32), clip: true)
      columns.each_with_index do |column, index|
        header = button(Label.new(column.title, family, 15_f32), cell_style)
        header << TableHeader.new
        header << Semantics.new(:column_header)
        header[Interactive].state.on(:click) do |event|
          event.defer do
            ascending = sort_index == index ? !ascending : true
            sort_index = index
            order = column.compare
            sorted = source.each_with_index.to_a.sort do |(a, ai), (b, bi)|
              sign = order ? order.call(a, b) : column.text.call(a) <=> column.text.call(b)
              if sign.zero?
                ai <=> bi
              else
                ascending ? sign : (0 <=> sign)
              end
            end
            ordered = sorted.map(&.[0])
            order_revision &+= 1
            nil
          end
        end
        headings << header
      end
      body = virtual_list(source.size, row_height, height - row_height) do |slot|
        row = panel(Style.new(layout: Layout::Style.new(direction: :row)))
        row << Semantics.new(:row)
        columns.each do |column|
          cell = panel(cell_style)
          cell << Semantics.new(:cell)
          cell << TableCell.new
          cell << Caption.new(Label.new("", family, 14_f32))
          cell << Bind.text { column.text.call(ordered[slot[RowIndex].value]) }
          row << cell
        end
        row
      end
      table << body
      table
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
