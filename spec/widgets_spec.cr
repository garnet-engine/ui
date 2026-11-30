require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias WidgetUI = Garnet::UI
alias WidgetSignals = Garnet::Signals

private def widget_family
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

describe "UI widget builders" do
  it "selects a menu item using only keyboard input" do
    root = WidgetUI::Widgets.panel
    model = WidgetSignals::State(Int32).new(1)
    family = widget_family
    labels = ["Low", "High"].map { |text| WidgetUI::Label.new(text, family) }
    root << WidgetUI::Widgets.select(root, [1, 2], labels, model)
    driver = WidgetUI::TestDriver.new(root, 140_f32, 120_f32)
    driver.key(:tab)
    driver.key(:enter)
    driver.key(:down)
    driver.key(:enter)
    model.get.should eq(2)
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
    value = WidgetSignals::State(Float32).new(2_f32)
    root << WidgetUI::Widgets.number_input(value, widget_family, minimum: 0_f32, maximum: 10_f32)
    root << WidgetUI::Widgets.button(WidgetUI::Label.new("Next", widget_family))
    driver = WidgetUI::TestDriver.new(root, 140_f32, 120_f32)
    driver.key(:tab)
    driver.router.text_command(:select_all)
    driver.type("30").should be_true
    driver.key(:enter)
    value.get.should eq(10_f32)
    driver.frame.accessibility.find(&.role.spin_button?).not_nil!.value.should eq("10.0")
  ensure
    driver.try &.close
  end
end

it "filters and runs a palette command by semantic selector" do
  root = WidgetUI::Widgets.panel
  open = WidgetSignals::State(Bool).new(true)
  family = widget_family
  called = [] of Symbol
  commands = [
    WidgetUI::MenuAction.new(WidgetUI::Label.new("Open Project", family), -> { called << :open; nil }),
    WidgetUI::MenuAction.new(WidgetUI::Label.new("Save Project", family), -> { called << :save; nil }),
  ]
  WidgetUI::Widgets.command_palette(root, open, commands, family, width: 220_f32, height: 150_f32)
  driver = WidgetUI::TestDriver.new(root, 240_f32, 180_f32)
  driver.type("save").should be_true
  driver.frame.find(role: :menu_item).size.should eq(1)
  driver.click(role: :menu_item, label: "Save Project")
  called.should eq([:save])
  open.get.should be_false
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
  completed = WidgetSignals::State(Float32).new(0.5_f32)
  root << WidgetUI::Widgets.progress(completed, label: "Import")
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
