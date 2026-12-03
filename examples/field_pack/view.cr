require "garnet-ui"

module Garnet::Examples::FieldPack
  alias U = Garnet::UI
  alias L = Garnet::Layout

  record Item, id : Int32, name : String, category : String, note : String

  class View
    private STOCK = [
      {"Sailcloth Pouch", "Gear", "Keeps provisions dry crossing the shallows."},
      {"Tideglass Charm", "Relic", "Glows softly when the tide is turning."},
      {"Orchard Cider", "Provision", "A sealed bottle from the Alderwick harvest."},
      {"Rope Coil", "Gear", "Braided hemp for climbing and securing cargo."},
      {"Moon Fern", "Material", "Gathered in the shade beside the forest road."},
      {"Lantern Oil", "Provision", "A spare flask for the walk back to the quay."},
      {"Copper Whistle", "Gear", "Carries a signal above the sound of surf."},
      {"Shell Fragment", "Material", "A pearly fragment from the gullstrand."},
    ]
    ITEM_COUNT      = 2048
    private ROW_LABEL_LIMIT =   64

    getter entity : Entity
    getter traveler : U::TextField
    getter search : U::TextField
    # The item in the quick slot, if any.
    getter pinned : Item? = nil
    @pinned_revision = 0_u64
    @selected : Item
    @selected_revision = 0_u64
    @items : Array(Item)
    @dialog : Entity
    @theme : Entity
    @row_labels = {} of Int32 => U::Label

    def initialize(@family : Garnet::Text::FontFamily)
      @items = Array(Item).new(ITEM_COUNT) do |index|
        name, category, note = STOCK[index % STOCK.size]
        id = index + 1
        Item.new(id, "#{name} #{id.to_s.rjust(4, '0')}", category, note)
      end
      @selected = @items.first
      @search = U::TextField.new("", @family, 16_f32, max_bytes: 256)
      @traveler = U::TextField.new("Avery", @family, 17_f32, max_bytes: 128)
      @entity = panel(L::Style.new(padding: 22_f32, gap: 13_f32), :background)
      @dialog, @theme = build_settings

      header = panel(L::Style.new(direction: :row, align: :center))
      heading = label("Field Pack", 28_f32)
      heading << U::Style.new(layout: L::Style.new(grow: 1_f32))
      header << heading
      header << action("Settings  ·  F2", "settings") { show_settings }
      entity << header

      search_row = panel(L::Style.new(direction: :row, align: :center, gap: 10_f32))
      search_row << label("Find item", 15_f32, :muted)
      search_row << field(@search, "Find item", "search", grow: 1_f32)
      search_row << action("Clear", "clear") { @search.buffer.replace_all("") }
      entity << search_row

      columns = panel(L::Style.new(direction: :row, gap: 15_f32, align: :stretch))
      results = panel(L::Style.new(basis: L::Length.points(0), grow: 3_f32, gap: 7_f32, padding: 12_f32), :surface)
      buffer = @search.buffer
      # One child per query: a new query replaces the result column.
      results << U::ListOf.new(-> { [buffer.text] }, key: ->(query : String) { query }, revision: -> { buffer.revision }) do |entry, _|
        needle = entry.value.strip.downcase
        matches = needle.empty? ? @items : @items.select { |item| item.name.downcase.includes?(needle) || item.category.downcase.includes?(needle) }
        column = panel(L::Style.new(gap: 8_f32))
        column << label(matches.size == 1 ? "1 item" : "#{matches.size} items", 13_f32, :muted)
        if matches.empty?
          column << label("No matching items", 15_f32)
        else
          list = U::Widgets.virtual_list(matches.size, 35_f32, 286_f32) { |slot| item_slot(matches, slot) }
          list << U::BoxStyle.new(fill: :background, radius: 5_f32)
          column << list
        end
        column
      end
      columns << results

      details = panel(L::Style.new(basis: L::Length.points(0), grow: 2_f32, gap: 10_f32, padding: 15_f32), :surface)
      selection = -> { @selected_revision }
      content = panel(L::Style.new(gap: 8_f32))
      content << label(14_f32, :muted, selection) { @selected.category }
      content << label(23_f32, :foreground, selection) { @selected.name }
      content << label(16_f32, :foreground, selection) { @selected.note }
      details << content
      details << action("Pin to quick slot", "pin") { pin(@selected) }
      details << label(14_f32, :muted, -> { @pinned_revision }) do
        @pinned.try { |item| "Quick slot · #{item.name}" } || "Quick slot is empty"
      end
      columns << details
      entity << columns

      names = traveler.buffer
      entity << label(15_f32, :muted, -> { names.revision }) do
        "Traveler · #{names.text.empty? ? "Unnamed" : names.text}"
      end
    end

    # Whether the settings dialog is open.
    def settings? : Bool
      @dialog[U::Shown].shown?
    end

    # Whether the high-contrast switch is on.
    def high_contrast? : Bool
      @theme[U::Checked].checked?
    end

    def show_settings : Nil
      @dialog << U::Shown.new(true)
    end

    private def pin(item : Item) : Nil
      @pinned = item
      @pinned_revision &+= 1
    end

    private def select_item(item : Item) : Nil
      return if item == @selected
      @selected = item
      @selected_revision &+= 1
    end

    private def build_settings : Tuple(Entity, Entity)
      dialog = U::Widgets.dialog(entity, 420_f32, 268_f32, label: "Settings")
      content = panel(L::Style.new(padding: 18_f32, gap: 9_f32))
      content << label("Settings", 25_f32)
      content << label("Traveler name", 14_f32, :muted)
      content << field(traveler, "Traveler name", "traveler")
      theme = U::Widgets.switch(U::Label.new("High contrast", @family, 16_f32))
      theme << U::Foreground.new(:foreground)
      theme << U::Semantics.new(:switch, "High contrast", test_id: "theme")
      content << theme
      content << action("Done", "done") { dialog << U::Shown.new(false) }
      dialog << content
      {dialog, theme}
    end

    # One reused row of the virtual list: it shows the item at the slot's
    # `RowIndex`, highlighted while selected.
    private def item_slot(items : Array(Item), slot : Entity) : Entity
      button = action("", "", height: 34_f32) { select_item(items[slot[U::RowIndex].value]) }
      button << U::Bind.apply(-> { {slot[U::RowIndex].value, @selected.id} }) do |node, (index, selected)|
        item = items[index]
        node << U::Caption.new(row_label(item))
        node << U::Semantics.new(:button, item.name, test_id: "item-#{item.id}")
        node << U::BoxStyle.new(fill: selected == item.id ? :accent : :background, radius: 4_f32)
      end
      button
    end

    # Keep shaped text attached to the item when a different row slot displays it.
    private def row_label(item : Item) : U::Label
      @row_labels.fetch(item.id) do
        @row_labels.shift if @row_labels.size >= ROW_LABEL_LIMIT
        @row_labels[item.id] = U::Label.new(item.name, @family, 15_f32)
      end
    end

    private def field(text, name, id, *, grow = 0_f32) : Entity
      widget = U::Widgets.text_field(text, U::Style.new(layout: L::Style.new(height: L::Length.points(39), padding: 7_f32, grow: grow)))
      widget << U::Semantics.new(:text_field, name, test_id: id)
      widget << U::BoxStyle.new(fill: :background, border: U::Border.new(1_f32, :border), radius: 5_f32)
      widget
    end

    private def action(text, id, *, height = 36_f32, &call : ->) : Entity
      button = U::Widgets.button(U::Label.new(text, @family, 15_f32),
        U::Style.new(layout: L::Style.new(height: L::Length.points(height), padding: 7_f32, shrink: 0_f32)))
      button << U::Foreground.new(:foreground)
      button << U::BoxStyle.new(fill: :accent, radius: 5_f32)
      button << U::Semantics.new(:button, text, test_id: id)
      button[U::Interactive].state.on(:click) { |event| event.defer { call.call } }
      button
    end

    private def panel(layout, fill = nil) : Entity
      node = U::Widgets.panel(U::Style.new(layout: layout))
      node << U::BoxStyle.new(fill: fill, radius: 7_f32) if fill
      node
    end

    private def label(text, size, color = :foreground) : Entity
      node = U::Widgets.label(U::Label.new(text, @family, size))
      node << U::Foreground.new(color)
      node
    end

    private def label(size, color, revision : Proc(UInt64), &text : -> String) : Entity
      node = U::Widgets.label(@family, size, revision: revision, &text)
      node << U::Foreground.new(color)
      node
    end
  end
end
