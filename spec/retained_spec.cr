require "spec"
require "../src/garnet-ui"

alias RetainedUI = Garnet::UI

it "activates a presented semantic control by entity" do
  clicked = 0
  root = RetainedUI::Widgets.panel
  button = RetainedUI::Widgets.button
  button[RetainedUI::Interactive].state.on(:click) { |_| clicked += 1 }
  root << button
  view = RetainedUI::Root.new(root)
  router = RetainedUI::Router.new
  router.present(view.layout(80_f32, 80_f32))
  router.activate(button).should be_true
  clicked.should eq(1)
  router.activate(RetainedUI::Widgets.button).should be_false
ensure
  router.try &.close
  view.try &.close
end

it "updates a checkbox through the presented router and exposes its live value" do
  selected = Garnet::Signals::State(Bool).new(false)
  root = RetainedUI::Widgets.panel
  checkbox = RetainedUI::Widgets.checkbox(selected)
  root << checkbox
  view = RetainedUI::Root.new(root)
  router = RetainedUI::Router.new
  router.present(view.layout(80_f32, 80_f32))
  router.tab
  router.activate
  selected.get.should be_true
  view.layout(80_f32, 80_f32).accessibility.find(&.role.checkbox?).not_nil!.value.should eq("On")
ensure
  router.try &.close
  view.try &.close
end

it "mounts reactive components once and releases their subscriptions when detached" do
  world = Garnet::World.new
  root = RetainedUI::Widgets.panel
  world.adopt(root)
  state = Garnet::Signals::State(Int32).new(1)
  observed = [] of Int32
  panel = RetainedUI::Components.mount(root) do |scope|
    scope.bind(state) { |value| observed << value }
    RetainedUI::Widgets.panel
  end
  view = RetainedUI::Root.new(root)
  view.layout(80_f32, 80_f32)
  state.set(2)
  world.destroy(panel)
  view.layout(80_f32, 80_f32)
  state.set(3)
  observed.should eq([1, 2])
ensure
  view.try &.close
end

it "positions an anchored overlay from solved bounds and flips it to fit the viewport" do
  l = Garnet::Layout::Style
  points = Garnet::Layout::Length
  root = RetainedUI::Widgets.panel
  target = RetainedUI::Widgets.button(style: RetainedUI::Style.new(layout: l.new(
    width: points.points(12), height: points.points(12), absolute: true, x: 68_f32, y: 60_f32)))
  root << target
  overlay = RetainedUI::Widgets.panel(RetainedUI::Style.new(layout: l.new(
    width: points.points(35), height: points.points(24), absolute: true)))
  overlay << RetainedUI::Anchor.new(target, gap: 4_f32)
  root << overlay
  view = RetainedUI::Root.new(root)
  frame = view.layout(80_f32, 80_f32)
  frame.box(overlay).x.should eq(45_f32)
  frame.box(overlay).y.should eq(32_f32)
ensure
  view.try &.close
end

it "reuses and reorders retained rows by a stable key" do
  world = Garnet::World.new
  root = RetainedUI::Widgets.panel
  world.adopt(root)
  ids = Garnet::Signals::State(Array(String)).new(["first", "second"])
  rows = RetainedUI::Components.for_each(root, ids, key: ->(id : String) { id }) do |_scope, _item|
    RetainedUI::Widgets.panel
  end
  first, second = rows.children.to_a
  ids.set(["second", "third", "first"])
  rows.children[0].same?(second).should be_true
  rows.children[2].same?(first).should be_true
  ids.set(["second"])
  first.dead?.should be_true
  rows.children.size.should eq(1)
ensure
  RetainedUI::Root.new(root.not_nil!).close if root
end

it "scopes keyboard focus to the top modal until it is removed" do
  world = Garnet::World.new
  root = RetainedUI::Widgets.panel
  left = RetainedUI::Widgets.button
  dialog = RetainedUI::Widgets.panel
  right = RetainedUI::Widgets.button
  dialog << RetainedUI::Modal.new
  dialog << right
  root << left
  root << dialog
  world.adopt(root)
  view = RetainedUI::Root.new(root)
  router = RetainedUI::Router.new
  router.present(view.layout(80_f32, 80_f32))
  router.tab
  right[RetainedUI::Interactive].state.focused.get.should be_true
  router.tab
  left[RetainedUI::Interactive].state.focused.get.should be_false
  world.destroy(dialog)
  router.present(view.layout(80_f32, 80_f32))
  router.tab
  left[RetainedUI::Interactive].state.focused.get.should be_true
ensure
  router.try &.close
  view.try &.close
end
