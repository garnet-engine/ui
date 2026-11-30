require "garnet-ui"

module Garnet::Examples::FieldPack
  alias U = Garnet::UI
  alias L = Garnet::Layout
  alias S = Garnet::Signals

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
    getter pinned = S::State(Item?).new(nil)
    getter high_contrast = S::State(Bool).new(false)
    getter settings = S::State(Bool).new(false)
    @selected : S::State(Item)
    @items : Array(Item)
    @row_labels = {} of Int32 => U::Label

    def initialize(@family : Garnet::Text::FontFamily)
      @items = Array(Item).new(ITEM_COUNT) do |index|
        name, category, note = STOCK[index % STOCK.size]
        id = index + 1
        Item.new(id, "#{name} #{id.to_s.rjust(4, '0')}", category, note)
      end
      @selected = S::State(Item).new(@items.first)
      @search = U::TextField.new("", @family, 16_f32, max_bytes: 256)
      @traveler = U::TextField.new("Avery", @family, 17_f32, max_bytes: 128)
      @entity = panel(L::Style.new(padding: 22_f32, gap: 13_f32), :background)

      header = panel(L::Style.new(direction: :row, align: :center))
      heading = label("Field Pack", 28_f32)
      heading << U::Style.new(layout: L::Style.new(grow: 1_f32))
      header << heading
      header << action("Settings  ·  F2", "settings") { settings.set(true) }
      entity << header

      search_row = panel(L::Style.new(direction: :row, align: :center, gap: 10_f32))
      search_row << label("Find item", 15_f32, :muted)
      search_row << field(@search, "Find item", "search", grow: 1_f32)
      search_row << action("Clear", "clear") { @search.buffer.replace_all("") }
      entity << search_row

      columns = panel(L::Style.new(direction: :row, gap: 15_f32, align: :stretch))
      results = panel(L::Style.new(basis: L::Length.points(0), grow: 3_f32, gap: 7_f32, padding: 12_f32), :surface)
      U::Components.dynamic(results, @search.buffer.changes) do |_, query|
        needle = query.strip.downcase
        matches = needle.empty? ? @items : @items.select { |item| item.name.downcase.includes?(needle) || item.category.downcase.includes?(needle) }
        column = panel(L::Style.new(gap: 8_f32))
        column << label(matches.size == 1 ? "1 item" : "#{matches.size} items", 13_f32, :muted)
        if matches.empty?
          column << label("No matching items", 15_f32)
        else
          list = U::Widgets.virtual_list(matches.size, 35_f32, 286_f32) { |index| item_slot(matches, index) }
          list << U::BoxStyle.new(fill: :background, radius: 5_f32)
          column << list
        end
        column
      end
      columns << results

      details = panel(L::Style.new(basis: L::Length.points(0), grow: 2_f32, gap: 10_f32, padding: 15_f32), :surface)
      U::Components.dynamic(details, @selected) do |_, item|
        content = panel(L::Style.new(gap: 8_f32))
        content << label(item.category, 14_f32, :muted)
        content << label(item.name, 23_f32)
        content << label(item.note, 16_f32)
        content
      end
      details << action("Pin to quick slot", "pin") { pinned.set(@selected.get) }
      U::Components.dynamic(details, pinned) do |_, item|
        label(item ? "Quick slot · #{item.name}" : "Quick slot is empty", 14_f32, :muted)
      end
      columns << details
      entity << columns

      U::Components.dynamic(entity, traveler.buffer.changes) do |_, name|
        label("Traveler · #{name.empty? ? "Unnamed" : name}", 15_f32, :muted)
      end
      build_settings
    end

    def show_settings : Nil
      settings.set(true)
    end

    private def build_settings : Nil
      dialog = U::Widgets.dialog(entity, settings, 420_f32, 268_f32, label: "Settings")
      content = panel(L::Style.new(padding: 18_f32, gap: 9_f32))
      content << label("Settings", 25_f32)
      content << label("Traveler name", 14_f32, :muted)
      content << field(traveler, "Traveler name", "traveler")
      theme = U::Widgets.switch(high_contrast, U::Label.new("High contrast", @family, 16_f32))
      theme << U::Foreground.new(:foreground)
      theme << U::Semantics.new(:switch, "High contrast", test_id: "theme")
      content << theme
      content << action("Done", "done") { settings.set(false) }
      dialog << content
    end

    private def item_slot(items : Array(Item), index : S::Readable(Int32)) : Entity
      slot = panel(L::Style.new)
      U::Components.mount(slot) do |scope|
        button = action("", "", height: 34_f32) { @selected.set(items[index.get]) }
        update = -> do
          item = items[index.get]
          selected = @selected.get.id == item.id
          button << U::Caption.new(row_label(item))
          button << U::Semantics.new(:button, item.name, test_id: "item-#{item.id}")
          button << U::BoxStyle.new(fill: selected ? :accent : :background, radius: 4_f32)
          nil
        end
        scope.bind(index) { update.call }
        scope.bind(@selected) { update.call }
        button
      end
      slot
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
  end
end
