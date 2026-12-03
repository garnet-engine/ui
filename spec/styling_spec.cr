require "spec"
require "../src/garnet-ui"

alias StyledUI = Garnet::UI
alias StyledLayout = Garnet::Layout

it "clips hit testing at rounded corners and exposes presented bounds and semantics" do
  root = StyledUI::Widgets.panel
  button = StyledUI::Widgets.button(style: StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40), height: StyledLayout::Length.points(40)),
    clip: true))
  button << StyledUI::BoxStyle.new(fill: :accent, radius: 16_f32)
  button << StyledUI::Semantics.new(:button, "Accept", test_id: "accept")
  bounds = StyledUI::Bounds.new
  button << bounds
  root << button
  ui = StyledUI::Root.new(root, theme: StyledUI::Theme.new({:accent => Garnet::Color::WHITE}))
  router = StyledUI::Router.new
  clicks = 0
  button[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  frame = ui.layout(100_f32, 100_f32)
  frame.find(role: :button, test_id: "accept").should eq([button])
  button[StyledUI::Bounds].rect.not_nil!.width.should eq(40)
  router.present(frame)
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(0)
  router.move(20_f32, 20_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end

it "uses authored corner radii for both paint and pointer clipping" do
  root = StyledUI::Widgets.panel
  node = StyledUI::Widgets.button(style: StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40_f32), height: StyledLayout::Length.points(40_f32)),
    clip: true))
  node << StyledUI::BoxStyle.new(fill: Garnet::Color::WHITE, corners: {18_f32, 0_f32, 0_f32, 0_f32})
  child = StyledUI::Widgets.button(style: StyledUI::Style.new(layout: StyledLayout::Style.new(grow: 1_f32)))
  node << child
  root << node
  clicks = 0
  child[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  ui = StyledUI::Root.new(root)
  router = StyledUI::Router.new
  router.present(ui.layout(100_f32, 100_f32))
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(0)
  router.move(39_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end

it "can clip children to square bounds inside a rounded decoration" do
  root = StyledUI::Widgets.panel
  node = StyledUI::Widgets.panel(StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40_f32), height: StyledLayout::Length.points(40_f32)),
    clip: true, rounded_clip: false))
  node << StyledUI::BoxStyle.new(fill: Garnet::Color::WHITE, radius: 16_f32)
  child = StyledUI::Widgets.button(style: StyledUI::Style.new(layout: StyledLayout::Style.new(grow: 1_f32)))
  node << child
  root << node
  clicks = 0
  child[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  ui = StyledUI::Root.new(root)
  router = StyledUI::Router.new
  router.present(ui.layout(100_f32, 100_f32))
  node[Garnet::Graphics::Components::Clip].primitive.should be_a(Garnet::Graphics::RectangleClip)
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end
