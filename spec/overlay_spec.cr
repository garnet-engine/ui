require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"

alias OverlayUI = Garnet::UI

describe "UI overlay routing" do
  it "dismisses only the top dialog and restores the opener's focus" do
    root = OverlayUI::Widgets.panel
    driver = OverlayUI::TestDriver.new(root, 160_f32, 120_f32)
    opener = OverlayUI::Widgets.button(style: OverlayUI::Style.new(layout: Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(20))))
    opener << OverlayUI::Semantics.new(:button, test_id: "open")
    root << opener
    first = Garnet::Signals::State(Bool).new(false)
    second = Garnet::Signals::State(Bool).new(false)
    OverlayUI::Widgets.dialog(root, first, 130_f32, 90_f32, label: "Settings")
    OverlayUI::Widgets.dialog(root, second, 100_f32, 60_f32, label: "Confirm", alert: true)
    opener[OverlayUI::Interactive].state.on(:click) { |event| event.defer { first.set(true); nil } }
    driver.click(test_id: "open")
    driver.frame.find(role: :dialog, label: "Settings").size.should eq(1)
    second.set(true)
    driver.refresh
    driver.escape.should be_true
    second.get.should be_false
    first.get.should be_true
    driver.escape.should be_true
    first.get.should be_false
    opener[OverlayUI::Interactive].state.focused.get.should be_true
  ensure
    driver.try &.close
  end

  it "keeps the portal out of its anchor's flex layout and dismisses on an outside press" do
    root = OverlayUI::Widgets.panel
    layout = Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(18))
    anchor = OverlayUI::Widgets.button(style: OverlayUI::Style.new(layout: layout))
    root << anchor
    shown = Garnet::Signals::State(Bool).new(true)
    popup = OverlayUI::Widgets.popover(root, anchor, shown, 32_f32, 30_f32)
    driver = OverlayUI::TestDriver.new(root, 160_f32, 120_f32)
    driver.frame.box(popup).y.should eq(22_f32)
    driver.pointer_click(100_f32, 100_f32)
    shown.get.should be_false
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
  OverlayUI::Widgets.portal(root, floating, Garnet::Signals::State(Bool).new(true))
  driver = OverlayUI::TestDriver.new(root, 100_f32, 100_f32)
  driver.frame.box(under).height.should eq(100_f32)
ensure
  driver.try &.close
end
