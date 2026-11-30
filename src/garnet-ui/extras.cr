module Garnet::UI
  record TableColumn(T), title : String, text : Proc(T, String), compare : Proc(T, T, Int32)? = nil

  class TreeItem
    getter id : Symbol, title : Label, children : Indexable(TreeItem)

    def initialize(@id, @title, children : Enumerable(TreeItem) = [] of TreeItem)
      @children = children.to_a
    end
  end

  struct TreeBranch < Garnet::Component
    getter open : Signals::State(Bool)

    def initialize(@open)
    end
  end

  module Widgets
    def self.command_palette(root : Entity, shown : Signals::State(Bool), actions : Indexable(MenuAction),
                             family : Text::FontFamily, *, width = 400_f32, height = 310_f32) : Entity
      node = dialog(root, shown, width, height, label: "Command palette")
      field = TextField.new("", family)
      search = text_field(field)
      search << Semantics.new(:text_field, "Search commands")
      results = scroll_view(Layout::Style.new(grow: 1_f32, basis: Layout::Length.points(0_f32)))
      node << search
      node << results
      items = actions.map do |action|
        item = button(action.label, control_style.with_enabled(action.enabled))
        item << Foreground.new(:foreground)
        item << Semantics.new(:menu_item)
        item[Interactive].state.on(:click) do |event|
          event.defer do
            shown.set(false)
            action.run.call
          end
        end
        results << item
        {item, action.label.text.downcase}
      end
      scope = node[Retained].scope
      scope.bind(field.buffer.changes) do |text|
        tokens = text.downcase.split
        items.each { |(item, title)| item << item[Style].with_display(tokens.all? { |token| title.includes?(token) }) }
        results[Scroll].position.offset = 0_f32
      end
      scope.bind(shown) { |visible| field.buffer.replace_all("") if visible }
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
      ordered = Signals::State(Array(T)).new(source)
      sort_index = nil.as(Int32?)
      ascending = true
      cell_style = Style.new(layout: Layout::Style.new(grow: 1_f32, basis: Layout::Length.points(0_f32),
        height: Layout::Length.points(row_height), padding: 3_f32), clip: true)
      columns.each_with_index do |column, index|
        header = button(Label.new(column.title, family, 15_f32), cell_style)
        header << Foreground.new(:foreground)
        header << Semantics.new(:column_header)
        header << BoxStyle.new(fill: :accent)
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
            ordered.set(sorted.map(&.[0]))
            nil
          end
        end
        headings << header
      end
      body = virtual_list(source.size, row_height, height - row_height) do |index|
        row = panel(Style.new(layout: Layout::Style.new(direction: :row)))
        row << Semantics.new(:row)
        scope = Scope.new
        row << Retained.new(scope)
        record = Signals::Computed(T).new { ordered.get[index.get] }
        columns.each do |column|
          cell = panel(cell_style)
          cell << Semantics.new(:cell)
          cell << Foreground.new(:foreground)
          scope.bind(record) do |value|
            cell << Caption.new(Label.new(column.text.call(value), family, 14_f32))
          end
          row << cell
        end
        row
      end
      table << body
      table
    end

    def self.toggle_group(values : Indexable(T), labels : Indexable(Label), selected : Signals::State(Set(T)),
                          *, style : Style = Style.new) : Entity forall T
      raise ArgumentError.new("Toggle groups require matching values and labels") unless values.size == labels.size
      root = panel(style)
      values.each_with_index do |value, index|
        item = button(labels[index], control_style)
        item << Semantics.new(:checkbox)
        item << Selected.new(Signals::Computed(Bool).new { selected.get.includes?(value) })
        item[Interactive].state.on(:click) do |event|
          event.defer do
            current = selected.get.dup
            current.includes?(value) ? current.delete(value) : current.add(value)
            selected.set(current)
            nil
          end
        end
        root << item
      end
      root
    end

    def self.accordion(labels : Indexable(Label), contents : Indexable(Entity), active : Signals::State(Int32?),
                       *, style : Style = Style.new) : Entity
      raise ArgumentError.new("Accordion requires matching section headings and bodies") unless labels.size == contents.size
      root = panel(style)
      scope = Scope.new
      root << Retained.new(scope)
      labels.each_with_index do |title, index|
        heading = button(title, control_style)
        heading << Selected.new(Signals::Computed(Bool).new { active.get == index })
        heading[Interactive].state.on(:click) do |event|
          event.defer { active.set(active.get == index ? nil : index); nil }
        end
        content = contents[index]
        scope.bind(active) { |current| content << content[Style].with_display(current == index) }
        root << heading
        root << content
      end
      root
    end

    def self.tree(items : Enumerable(TreeItem), selected : Signals::State(Symbol?), *, style : Style = Style.new) : Entity
      root = panel(style)
      root << Semantics.new(:tree)
      items.each { |item| root << tree_row(item, selected) }
      root
    end

    private def self.tree_row(item : TreeItem, selected : Signals::State(Symbol?)) : Entity
      root = panel
      button = button(item.title, control_style)
      button << Semantics.new(:tree_item)
      button << Selected.new(Signals::Computed(Bool).new { selected.get == item.id })
      root << button
      opened = Signals::State(Bool).new(false)
      button[Interactive].state.on(:click) do |event|
        event.defer do
          selected.set(item.id)
          opened.set(!opened.get) unless item.children.empty?
          nil
        end
      end
      unless item.children.empty?
        button << TreeBranch.new(opened)
        children = panel(Style.new(layout: Layout::Style.new(margin: 6_f32)))
        item.children.each { |child| children << tree_row(child, selected) }
        root << children
        scope = Scope.new
        root << Retained.new(scope)
        scope.bind(opened) { |visible| children << children[Style].with_display(visible) }
      end
      root
    end
  end
end
