require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias WidgetUI = Garnet::UI

private def widget_family
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

describe "UI widget builders" do
  it "breaks overlong rich text on grapheme boundaries only when requested" do
    family = widget_family
    text = "ve\u0301ry_long_identifier"
    style = Garnet::Text::SpanStyle.new(link: "target")
    original = WidgetUI::RichLabel.new([Garnet::Text::RichSpan.new(text, style)], family, 15)
    original.paragraph(80_f32).width.should be > 80
    wrapped = original.with_word_breaks
    short = wrapped.paragraph(80_f32)
    short.width.should be <= 80
    short.lines.flat_map(&.runs).map(&.span.text).join.should eq(text)
    short.lines.flat_map(&.runs).map(&.span.text).should contain("e\u0301")
    short.link_regions.map(&.[0]).uniq!.should eq(["target"])
    wrapped.paragraph(400_f32).lines.first.runs.size.should eq(1)
    wrapped.paragraph(80_f32).should be(short)
  end

  it "keeps ordinary multiline Enter and routes Shift+Enter through the field's editing history" do
    root = WidgetUI::Widgets.panel
    field = WidgetUI::TextField.new("one", widget_family, multiline: true)
    input = WidgetUI::Widgets.text_field(field)
    root << input
    driver = WidgetUI::TestDriver.new(root, 240, 140)
    driver.key(:tab)
    driver.key(:enter)
    field.buffer.text.should eq("one\n")
    driver.press(:enter, :shift).should be_true
    field.buffer.text.should eq("one\n\n")
    driver.router.text_command(:undo).should be_true
    field.buffer.text.should eq("one\n")
  ensure
    driver.try &.close
  end

  it "defers an opt-in Enter submission and leaves composition, Shift+Enter and pasted newlines alone" do
    root = WidgetUI::Widgets.panel
    field = WidgetUI::TextField.new("", widget_family, multiline: true)
    input = WidgetUI::Widgets.text_field(field)
    root << input
    driver = WidgetUI::TestDriver.new(root, 240, 140)
    sent = [] of String
    router = driver.router
    input << WidgetUI::SubmitOnEnter.new do
      sent << field.buffer.text
      router.blur
    end
    driver.key(:tab)
    driver.type("one\ntwo")
    driver.press(:enter, :shift).should be_true
    router.text_preedit("仮")
    driver.press(:enter).should be_true
    field.buffer.composition.should eq("仮")
    sent.should be_empty
    driver.type("仮")
    router.idle_input_key.should_not be_nil
    driver.key(:enter)
    sent.should eq(["one\ntwo\n仮"])
    router.editing_text?.should be_false
  ensure
    driver.try &.close
  end

  it "selects a menu item using only keyboard input" do
    root = WidgetUI::Widgets.panel
    family = widget_family
    labels = ["Low", "High"].map { |text| WidgetUI::Label.new(text, family) }
    trigger = WidgetUI::Widgets.select(root, labels, selected: 0)
    root << trigger
    driver = WidgetUI::TestDriver.new(root, 140_f32, 120_f32)
    driver.key(:tab)
    driver.key(:enter)
    driver.key(:down)
    driver.key(:enter)
    trigger[WidgetUI::Choice].value.should eq(1)
    driver.frame.find(role: :combo_box, label: "High").size.should eq(1)
    driver.frame.find(role: :menu).should be_empty
  ensure
    driver.try &.close
  end

  it "uses scope time for a delayed tooltip and a timed toast" do
    root = WidgetUI::Widgets.panel
    anchor = WidgetUI::Widgets.button(WidgetUI::Label.new("Tip", widget_family))
    root << anchor
    WidgetUI::Widgets.tooltip(root, anchor, WidgetUI::Label.new("Help", widget_family), delay: 100.milliseconds)
    WidgetUI::Widgets.toast(root, WidgetUI::Label.new("Saved", widget_family), duration: 120.milliseconds)
    driver = WidgetUI::TestDriver.new(root, 200_f32, 150_f32)
    driver.router.move(10_f32, 5_f32)
    driver.tick(99.milliseconds)
    driver.frame.find(role: :tooltip).should be_empty
    driver.frame.find(role: :status).size.should eq(1)
    driver.tick(1.millisecond)
    driver.frame.find(role: :tooltip).size.should eq(1)
    driver.tick(20.milliseconds)
    driver.frame.find(role: :status).should be_empty
  ensure
    driver.try &.close
  end

  it "commits and clamps edited numeric values" do
    root = WidgetUI::Widgets.panel
    input = WidgetUI::Widgets.number_input(2_f32, widget_family, minimum: 0_f32, maximum: 10_f32)
    root << input
    root << WidgetUI::Widgets.button(WidgetUI::Label.new("Next", widget_family))
    driver = WidgetUI::TestDriver.new(root, 140_f32, 120_f32)
    driver.key(:tab)
    driver.router.text_command(:select_all)
    driver.type("30").should be_true
    driver.key(:enter)
    input[WidgetUI::Amount].value.should eq(10_f32)
    driver.frame.accessibility.find(&.role.spin_button?).not_nil!.value.should eq("10.0")
  ensure
    driver.try &.close
  end
end

it "filters and runs a palette command by semantic selector" do
  root = WidgetUI::Widgets.panel
  family = widget_family
  called = [] of Symbol
  commands = [
    WidgetUI::MenuAction.new(WidgetUI::Label.new("Open Project", family), -> { called << :open; nil }),
    WidgetUI::MenuAction.new(WidgetUI::Label.new("Save Project", family), -> { called << :save; nil }),
  ]
  palette = WidgetUI::Widgets.command_palette(root, commands, family, width: 220_f32, height: 150_f32)
  palette << WidgetUI::Shown.new(true)
  driver = WidgetUI::TestDriver.new(root, 240_f32, 180_f32)
  driver.type("save").should be_true
  driver.frame.find(role: :menu_item).size.should eq(1)
  driver.click(role: :menu_item, label: "Save Project")
  called.should eq([:save])
  palette[WidgetUI::Shown].shown?.should be_false
ensure
  driver.try &.close
end

it "keeps command palette items inside modal bounds and supports keyboard navigation" do
  root = WidgetUI::Widgets.panel
  family = widget_family
  called = [] of Int32
  commands = (0...20).map do |idx|
    WidgetUI::MenuAction.new(
      WidgetUI::Label.new("Command #{idx} — Long description to verify clipping", family),
      -> { called << idx; nil },
      enabled: idx != 1,
    )
  end
  palette = WidgetUI::Widgets.command_palette(root, commands, family, width: 260_f32, height: 180_f32)
  palette << WidgetUI::Shown.new(true)
  driver = WidgetUI::TestDriver.new(root, 400_f32, 300_f32)

  dialog_node = driver.frame.accessibility.find!(&.role.dialog?)
  scroll_node = driver.frame.accessibility.find!(&.role.scroll_view?)
  dialog_bottom = dialog_node.bounds.y + dialog_node.bounds.height
  scroll_bottom = scroll_node.bounds.y + scroll_node.bounds.height
  scroll_bottom.should be <= dialog_bottom + 0.5_f32

  # Every clipped menu item stays strictly within the dialog bounds.
  driver.frame.accessibility.select(&.role.menu_item?).each do |item|
    (item.bounds.y + item.bounds.height).should be <= dialog_bottom + 0.5_f32
    (item.bounds.x + item.bounds.width).should be <= (dialog_node.bounds.x + dialog_node.bounds.width + 0.5_f32)
  end

  # Down skips disabled item #1 (0 -> 2), then walks down and scrolls the list into view.
  driver.key(:down)
  scroll_before = scroll_node.entity[WidgetUI::Scroll].position.offset
  10.times { driver.key(:down) }
  scroll_node.entity[WidgetUI::Scroll].position.offset.should be > scroll_before
  driver.key(:enter)
  called.should eq([12])
  palette[WidgetUI::Shown].shown?.should be_false

  # Reopening resets search & selection; typing + Enter runs the top matching command.
  palette << WidgetUI::Shown.new(true)
  driver.refresh
  driver.type("command 15").should be_true
  driver.key(:enter)
  called.should eq([12, 15])
  palette[WidgetUI::Shown].shown?.should be_false

  # Reopening + Up wraps to last enabled command; Escape dismisses without running.
  palette << WidgetUI::Shown.new(true)
  driver.refresh
  driver.key(:up)
  driver.key(:escape)
  called.should eq([12, 15])
  palette[WidgetUI::Shown].shown?.should be_false
ensure
  driver.try &.close
end

it "lets a table wrap rich cells to the width of its parent and sorts the rendered rows" do
  family = widget_family
  root = WidgetUI::Widgets.panel
  title = WidgetUI::RichLabel.new([Garnet::Text::RichSpan.new("Port", Garnet::Text::SpanStyle.new(bold: true))], family, 14)
  labels = ["Warm waters at Port Solis", "Baloa"].map do |text|
    WidgetUI::RichLabel.new([Garnet::Text::RichSpan.new(text)], family, 14, align: :end)
  end
  column = WidgetUI::TableColumn(WidgetUI::RichLabel).rich(title) { |label| label }
  root << WidgetUI::Widgets.data_table(labels, [column], family)
  driver = WidgetUI::TestDriver.new(root, 106, 300)
  header = driver.frame.find(role: :column_header, label: "Port").first
  header[WidgetUI::RichCaption].label.should be(title)
  cell = driver.frame.find(role: :cell).first
  cell[WidgetUI::RichCaption].label.should be(labels.first)
  small = driver.frame.box(cell).height
  small.should be > 26
  driver.root.layout(300_f32, 300_f32).box(cell).height.should be < small
  driver.click(role: :column_header, label: "Port")
  driver.frame.find(role: :cell).first[WidgetUI::RichCaption].label.should be(labels.last)
ensure
  driver.try &.close
end

it "hit-tests the current rich cell after sorting and ignores space outside the link" do
  family = widget_family
  root = WidgetUI::Widgets.panel
  links = [] of String
  title = WidgetUI::RichLabel.new([Garnet::Text::RichSpan.new("File", Garnet::Text::SpanStyle.new(link: "index"))], family, 14)
  column = WidgetUI::TableColumn(String).rich(title) do |name|
    style = Garnet::Text::SpanStyle.new(link: name)
    WidgetUI::RichLabel.new([Garnet::Text::RichSpan.new(name, style)], family, 14)
  end
  root << WidgetUI::Widgets.data_table(["boat", "anchor"], [column], family,
    on_link: ->(target : String) { links << target; nil })
  driver = WidgetUI::TestDriver.new(root, 210, 180)
  heading = driver.frame.accessibility.find!(&.role.column_header?).bounds
  driver.pointer_click(heading.x + 7, heading.y + 8)
  cell = driver.frame.find(role: :cell).first
  box = driver.frame.accessibility.find! { |item| item.entity == cell }.bounds
  driver.pointer_click(box.x + 7, box.y + 8)
  driver.click(role: :column_header, label: "File")
  driver.pointer_click(box.x + 7, box.y + 8)
  driver.pointer_click(box.x + 155, box.y + 8)
  links.should eq(["index", "boat", "anchor"])
ensure
  driver.try &.close
end

it "sorts a virtualized table when its header is activated" do
  root = WidgetUI::Widgets.panel
  family = widget_family
  columns = [WidgetUI::TableColumn(String).new("Name", ->(name : String) { name })]
  root << WidgetUI::Widgets.data_table(["Cedar", "Aspen", "Birch"], columns, family, height: 92_f32)
  driver = WidgetUI::TestDriver.new(root, 240_f32, 130_f32)
  driver.click(role: :column_header, label: "Name")
  values = driver.frame.accessibility.select(&.role.cell?).map(&.label)
  values.should eq(["Aspen", "Birch", "Cedar"])
ensure
  driver.try &.close
end

it "publishes a progress widget's value and invokes breadcrumb events" do
  root = WidgetUI::Widgets.panel
  family = widget_family
  root << WidgetUI::Widgets.progress(0.5_f32, label: "Import")
  called = false
  trail = WidgetUI::Widgets.breadcrumb([
    WidgetUI::MenuAction.new(WidgetUI::Label.new("Library", family), -> { called = true; nil }),
  ])
  root << trail
  driver = WidgetUI::TestDriver.new(root, 240_f32, 120_f32)
  driver.frame.accessibility.find(&.role.progress_bar?).not_nil!.value.should eq("50%")
  driver.click(role: :button, label: "Library")
  called.should be_true
ensure
  driver.try &.close
end
