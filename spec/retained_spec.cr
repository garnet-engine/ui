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
  root = RetainedUI::Widgets.panel
  checkbox = RetainedUI::Widgets.checkbox
  root << checkbox
  view = RetainedUI::Root.new(root)
  router = RetainedUI::Router.new
  router.present(view.layout(80_f32, 80_f32))
  router.tab
  router.activate
  checkbox[RetainedUI::Checked].value.should be_true
  view.layout(80_f32, 80_f32).accessibility.find(&.role.checkbox?).not_nil!.value.should eq("On")
ensure
  router.try &.close
  view.try &.close
end

it "syncs a node's bindings in layout until the node is destroyed" do
  world = Garnet::World.new
  root = RetainedUI::Widgets.panel
  world.adopt(root)
  state = 1
  observed = [] of Int32
  panel = RetainedUI::Components.mount(root) { RetainedUI::Widgets.panel }
  panel << RetainedUI::Bind.apply(-> { state }) { |_, value| observed << value }
  view = RetainedUI::Root.new(root)
  view.layout(80_f32, 80_f32)
  state = 2
  observed.should eq([1]) # pulled, not pushed: nothing runs until the next layout
  view.layout(80_f32, 80_f32)
  world.destroy(panel)
  view.layout(80_f32, 80_f32)
  state = 3
  view.layout(80_f32, 80_f32)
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
  right[RetainedUI::Interactive].state.focused?.should be_true
  router.tab
  left[RetainedUI::Interactive].state.focused?.should be_false
  world.destroy(dialog)
  router.present(view.layout(80_f32, 80_f32))
  router.tab
  left[RetainedUI::Interactive].state.focused?.should be_true
ensure
  router.try &.close
  view.try &.close
end

it "prunes router hover and focus when world-attached entities are detached or destroyed" do
  world = Garnet::World.new
  root = RetainedUI::Widgets.panel
  child = RetainedUI::Widgets.panel
  grandchild = RetainedUI::Widgets.button(style: RetainedUI::Style.new(
    layout: Garnet::Layout::Style.new(width: Garnet::Layout::Length.points(40), height: Garnet::Layout::Length.points(40))))
  child << grandchild
  root << child
  world.adopt(root)
  view = RetainedUI::Root.new(root)
  router = RetainedUI::Router.new
  router.present(view.layout(80_f32, 80_f32))
  state = grandchild[RetainedUI::Interactive].state
  router.move(10_f32, 10_f32)
  router.tab
  state.hovered?.should be_true
  state.focused?.should be_true
  # Still attached across frames: hover and focus persist.
  router.present(view.layout(80_f32, 80_f32))
  state.hovered?.should be_true
  state.focused?.should be_true
  # Destroying the ancestor prunes hover and focus on the next present.
  world.destroy(child)
  router.present(view.layout(80_f32, 80_f32))
  state.hovered?.should be_false
  state.focused?.should be_false
ensure
  router.try &.close
  view.try &.close
end
