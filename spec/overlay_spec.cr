require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias OverlayUI = Garnet::UI

describe "UI overlay routing" do
  it "dismisses only the top dialog and restores the opener's focus" do
    root = OverlayUI::Widgets.panel
    driver = OverlayUI::TestDriver.new(root, 160_f32, 120_f32)
    opener = OverlayUI::Widgets.button(style: OverlayUI::Style.new(layout: Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(20))))
    opener << OverlayUI::Semantics.new(:button, test_id: "open")
    root << opener
    first = OverlayUI::Widgets.dialog(root, 130_f32, 90_f32, label: "Settings")
    second = OverlayUI::Widgets.dialog(root, 100_f32, 60_f32, label: "Confirm", alert: true)
    opener[OverlayUI::Interactive].state.on(:click) { |event| event.defer { first << OverlayUI::Shown.new(true); nil } }
    driver.click(test_id: "open")
    driver.frame.find(role: :dialog, label: "Settings").size.should eq(1)
    second << OverlayUI::Shown.new(true)
    driver.refresh
    driver.escape.should be_true
    second[OverlayUI::Shown].value.should be_false
    first[OverlayUI::Shown].value.should be_true
    driver.escape.should be_true
    first[OverlayUI::Shown].value.should be_false
    opener[OverlayUI::Interactive].state.focused?.should be_true
  ensure
    driver.try &.close
  end

  it "keeps the portal out of its anchor's flex layout and dismisses on an outside press" do
    root = OverlayUI::Widgets.panel
    layout = Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(18))
    anchor = OverlayUI::Widgets.button(style: OverlayUI::Style.new(layout: layout))
    root << anchor
    popup = OverlayUI::Widgets.popover(root, anchor, 32_f32, 30_f32)
    popup << OverlayUI::Shown.new(true)
    driver = OverlayUI::TestDriver.new(root, 160_f32, 120_f32)
    driver.frame.box(popup).y.should eq(22_f32)
    driver.pointer_click(100_f32, 100_f32)
    popup[OverlayUI::Shown].value.should be_false
    driver.frame.box(anchor).height.should eq(18_f32)
  ensure
    driver.try &.close
  end
end

it "flips side placement and aligns an overlay against the anchor's end" do
  root = OverlayUI::Widgets.panel
  dimension = Garnet::Layout::Length
  anchor = OverlayUI::Widgets.button(style: OverlayUI::Style.new(layout: Garnet::Layout::Style.new(
    absolute: true, x: 127_f32, y: 45_f32, width: dimension.points(20_f32), height: dimension.points(30_f32))))
  root << anchor
  popup = OverlayUI::Widgets.popover(anchor, 40_f32, 16_f32, side: :right, align: :end)
  root << popup
  driver = OverlayUI::TestDriver.new(root, 160_f32, 120_f32)
  box = driver.frame.box(popup)
  box.x.should eq(83_f32)
  box.y.should eq(59_f32)
ensure
  driver.try &.close
end

it "promotes a normal widget to an absolute root portal" do
  root = OverlayUI::Widgets.panel
  under = OverlayUI::Widgets.panel(OverlayUI::Style.new(layout: Garnet::Layout::Style.new(grow: 1_f32)))
  root << under
  floating = OverlayUI::Widgets.panel(OverlayUI::Style.new(
    layout: Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(40_f32))))
  OverlayUI::Widgets.portal(root, floating)
  driver = OverlayUI::TestDriver.new(root, 100_f32, 100_f32)
  driver.frame.box(under).height.should eq(100_f32)
ensure
  driver.try &.close
end

it "auto-sizes a popover with nil height from wrapped label content and updates on reflow" do
  root = OverlayUI::Widgets.panel
  anchor = OverlayUI::Widgets.panel(OverlayUI::Style.new(
    layout: Garnet::Layout::Style.new(
      width: Garnet::Layout::Length.points(100_f32),
      height: Garnet::Layout::Length.points(30_f32),
    )))
  root << anchor
  pop = OverlayUI::Widgets.portal(root, OverlayUI::Widgets.popover(anchor, 160_f32))
  pop << OverlayUI::Style.new(layout: Garnet::Layout::Style.new(
    width: Garnet::Layout::Length.points(160_f32),
    padding: 8_f32,
    gap: 4_f32,
    direction: Garnet::Layout::Direction::Column,
    absolute: true,
  ))
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  lbl = OverlayUI::Widgets.label(OverlayUI::Label.new("One line", family, 12_f32, Garnet::Color::WHITE))
  pop << lbl

  driver = OverlayUI::TestDriver.new(root, 400_f32, 300_f32)
  h1 = driver.frame.box(pop).height
  h1.should be > 20_f32

  lbl << OverlayUI::Caption.new(OverlayUI::Label.new(
    "Line one\nLine two\nLine three\nAnd a much longer line that wraps inside the popover width",
    family, 12_f32, Garnet::Color::WHITE,
  ))
  driver.refresh
  h2 = driver.frame.box(pop).height
  h2.should be > h1 * 2_f32
ensure
  driver.try &.close
end

describe "Mirrored overlays" do
  it "anchors start to a nested RTL control on the first frame and after a direction change" do
    root = OverlayUI::Widgets.panel
    row = Garnet::Layout::Style.new(direction: :row, width: 200, height: 30)
    group = OverlayUI::Widgets.panel(OverlayUI::Style.new(row.with_writing_direction(:rtl)))
    button = OverlayUI::Widgets.button(style: OverlayUI::Style.new(Garnet::Layout::Style.new(width: 40)))
    root << group
    group << button
    popup = OverlayUI::Widgets.popover(root, button, 90_f32, 40_f32)
    popup << OverlayUI::Shown.new(true)
    driver = OverlayUI::TestDriver.new(root, 300_f32, 160_f32)
    driver.frame.box(popup).x.should eq(110)
    group << OverlayUI::Style.new(row)
    driver.refresh.box(popup).x.should eq(0)
  ensure
    driver.try &.close
  end
end
