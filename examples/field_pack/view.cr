# The view alone, without a host. Its includers require garnet-ui first:
# desktop.cr as a game would, and spec/field_pack_spec.cr from this shard's
# own sources, so the spec never loads a second copy from lib/.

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
      @entity = U::Widgets.panel
      @dialog, @theme = build_settings
      buffer = @search.buffer
      selection = -> { @selected_revision }
      names = traveler.buffer
      U.build(@entity, @family, text_size: 15) do |gui|
        gui.apply(@entity, box: U::BoxStyle.new(fill: :background, radius: 7_f32), padding: 22, gap: 13)
        gui.row(align: :center) do
          gui.label("Field Pack", size: 28, foreground: :foreground, grow: 1)
          action(gui, "Settings  ·  F2", "settings") { show_settings }
        end
        gui.row(align: :center, gap: 10) do
          gui.label("Find item", foreground: :muted)
          field(gui, @search, "Find item", "search", grow: 1)
          action(gui, "Clear", "clear") { @search.buffer.replace_all("") }
        end
        gui.row(gap: 15, align: :stretch) do
          # One child per query: a new query replaces the result column.
          gui.list_of(-> { [buffer.text] }, key: ->(query : String) { query }, revision: -> { buffer.revision },
            basis: L::Length.points(0), grow: 3, gap: 7, padding: 12, box: SURFACE) do |entry, results|
            results_for(results, entry.value)
          end
          gui.column(basis: L::Length.points(0), grow: 2, gap: 10, padding: 15, box: SURFACE) do
            gui.column(gap: 8) do
              gui.label(size: 14, foreground: :muted, revision: selection) { @selected.category }
              gui.label(size: 23, foreground: :foreground, revision: selection) { @selected.name }
              gui.label(size: 16, foreground: :foreground, revision: selection) { @selected.note }
            end
            action(gui, "Pin to quick slot", "pin") { pin(@selected) }
            gui.label(size: 14, foreground: :muted, revision: -> { @pinned_revision }) do
              @pinned.try { |item| "Quick slot · #{item.name}" } || "Quick slot is empty"
            end
          end
        end
        gui.label(foreground: :muted, revision: -> { names.revision }) do
          "Traveler · #{names.text.empty? ? "Unnamed" : names.text}"
        end
      end
    end

    private SURFACE = U::BoxStyle.new(fill: :surface, radius: 7_f32)

    # The result column for *query*: a count and a virtual list of matches.
    private def results_for(gui : U::Builder, query : String) : Entity
      needle = query.strip.downcase
      matches = needle.empty? ? @items : @items.select { |item| item.name.downcase.includes?(needle) || item.category.downcase.includes?(needle) }
      gui.column(gap: 8) do
        gui.label(matches.size == 1 ? "1 item" : "#{matches.size} items", size: 13, foreground: :muted)
        if matches.empty?
          gui.label("No matching items", foreground: :foreground)
        else
          gui.add(U::Widgets.virtual_list(matches.size, 35_f32, 286_f32) { |slot| item_slot(matches, slot) },
            box: U::BoxStyle.new(fill: :background, radius: 5_f32))
        end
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
      theme = U::Widgets.switch(U::Label.new("High contrast", @family, 16_f32))
      U.build(dialog, @family, text_size: 16) do |gui|
        gui.column(padding: 18, gap: 9) do
          gui.label("Settings", size: 25, foreground: :foreground)
          gui.label("Traveler name", size: 14, foreground: :muted)
          field(gui, traveler, "Traveler name", "traveler")
          gui.add(theme, U::Semantics.new(:switch, "High contrast", test_id: "theme"), foreground: :foreground)
          action(gui, "Done", "done") { dialog << U::Shown.new(false) }
        end
      end
      {dialog, theme}
    end

    # One reused row of the virtual list: it shows the item at the slot's
    # `RowIndex`, highlighted while selected.
    private def item_slot(items : Array(Item), slot : Entity) : Entity
      button = U.build(@family) { |gui| action(gui, "", "", height: 34) { select_item(items[slot[U::RowIndex].value]) } }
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

    private def field(gui : U::Builder, text, name, id, *, grow = 0) : Entity
      gui.add(U::Widgets.text_field(text), U::Semantics.new(:text_field, name, test_id: id),
        box: U::BoxStyle.new(fill: :background, border: U::Border.new(1_f32, :border), radius: 5_f32),
        height: 39, padding: 7, grow: grow)
    end

    private def action(gui : U::Builder, text, id, *, height = 36, &call : ->) : Entity
      gui.button(text, U::Semantics.new(:button, text, test_id: id), foreground: :foreground,
        box: U::BoxStyle.new(fill: :accent, radius: 5_f32), height: height, padding: 7, shrink: 0) do |event|
        event.defer { call.call }
      end
    end
  end
end
