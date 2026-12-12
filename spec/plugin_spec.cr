require "spec"
require "../src/garnet-ui/plugin"

private alias I = Garnet::Input

private def ui_world
  world = Garnet::World.new
  input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
  panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(padding: 10_f32)))
  button = Garnet::UI::Widgets.button(style: Garnet::UI::Style.new(
    layout: Garnet::Layout::Style.new(width: Garnet::Layout::Length.points(80), height: Garnet::Layout::Length.points(40))))
  panel << button
  world.add_resource(Garnet::Scene::Screen.new(400, 300, 2))
  world.add_plugin(Garnet::UI::Plugin.new(panel))
  clicks = [0]
  button[Garnet::UI::Interactive].state.on(:click) { |_| clicks[0] += 1 }
  {world, input.devices, clicks}
end

describe Garnet::UI::Plugin do
  it "lays out to the screen and submits at the UI layer" do
    world, _, _ = ui_world
    world.frame(0_f32)
    queue = world.resource(Garnet::Scene::RenderQueue)
    queue.entries.map(&.layer).should eq([Garnet::Scene::RenderQueue::UI])
    world.plugin(Garnet::UI::Plugin).frame.not_nil!.width.should eq(400)
    world.close
  end

  it "registers its Bounds screen-rectangle reader in its own world only" do
    world = Garnet::World.new
    world.add_plugin(I::Plugin.new(tick_mode: :frame))
    panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(
      width: Garnet::Layout::Length.points(120), height: Garnet::Layout::Length.points(60))))
    panel << Garnet::UI::Bounds.new
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 2))
    world.add_plugin(Garnet::UI::Plugin.new(panel))
    world.frame(0_f32)
    scene = Garnet::Scene.new
    rect = scene.screen_rect(panel, world).not_nil!
    {rect[2], rect[3]}.should eq({120_f32, 60_f32})
    other = Garnet::World.new
    scene.screen_rect(panel, other).should be_nil
    world.close
  end

  it "claims clicks on UI and passes the rest to gameplay" do
    world, devices, clicks = ui_world
    world.frame(0_f32)
    devices.mouse_move(20, 20)
    devices.mouse_button(:left, :press)
    world.frame(0_f32)
    devices.mouse.held?(I::MouseButton::Left).should be_false
    devices.mouse_button(:left, :release)
    world.frame(0_f32)
    clicks[0].should eq(1)
    devices.mouse_move(300, 200)
    devices.mouse_button(:left, :press)
    world.frame(0_f32)
    devices.mouse.held?(I::MouseButton::Left).should be_true
    clicks[0].should eq(1)
    world.close
  end

  it "uses focus keys first and leaves gameplay keys alone" do
    world, devices, clicks = ui_world
    actions = world.resource(I::Actions)
    world.frame(0_f32)
    devices.key(:enter, :press)
    world.frame(0_f32)
    actions.pressed?(:confirm).should be_true # nothing focused yet
    devices.key(:enter, :release)
    devices.key(:tab, :press)
    world.frame(0_f32)
    devices.key(:enter, :press)
    world.frame(0_f32)
    clicks[0].should eq(1)
    actions.pressed?(:confirm).should be_false
    devices.key(:d, :press)
    world.frame(0_f32)
    actions.held?(:menu_right).should be_true
    world.close
  end

  it "leaves arrow keys to gameplay until a control has focus" do
    world, devices, _ = ui_world
    actions = world.resource(I::Actions)
    world.frame(0_f32)
    devices.key(:right, :press)
    world.frame(0_f32)
    actions.held?(:menu_right).should be_true
    world.close
  end

  it "takes arrow keys for focus navigation in Always mode" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(padding: 10_f32)))
    panel << Garnet::UI::Widgets.button(style: Garnet::UI::Style.new(
      layout: Garnet::Layout::Style.new(width: Garnet::Layout::Length.points(80), height: Garnet::Layout::Length.points(40))))
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 2))
    ui = world.add_plugin(Garnet::UI::Plugin.new(panel, navigation: :always))
    world.frame(0_f32)
    input.devices.key(:right, :press)
    world.frame(0_f32)
    world.resource(I::Actions).held?(:menu_right).should be_false
    ui.router.focused?.should be_true
    world.close
  end

  it "activates through gamepad navigation before gameplay" do
    world, devices, clicks = ui_world
    neutral = I::GamepadSample::NEUTRAL
    a = I::GamepadSample.new(1_u16, neutral.axes)
    devices.poll_gamepads({0 => neutral})
    world.frame(0_f32)
    devices.key(:tab, :press)
    devices.poll_gamepads({0 => neutral})
    world.frame(0_f32)
    devices.poll_gamepads({0 => a})
    world.frame(0_f32)
    clicks[0].should eq(1)
    world.resource(I::Actions).held?(:confirm).should be_false
    world.close
  end

  it "enables MSDF text by default and accepts a shared MsdfAtlasCache" do
    panel = Garnet::UI::Widgets.panel
    default_plugin = Garnet::UI::Plugin.new(panel)
    default_plugin.root.msdf_atlas.should be_a(Garnet::UI::MsdfAtlasCache)

    shared = Garnet::UI::MsdfAtlasCache.new
    shared_plugin = Garnet::UI::Plugin.new(panel, msdf_atlas: shared)
    shared_plugin.root.msdf_atlas.should be(shared)

    vector_plugin = Garnet::UI::Plugin.new(panel, msdf_text: false)
    vector_plugin.root.msdf_atlas.should be_nil
  end
end
