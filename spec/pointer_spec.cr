require "spec"
require "../src/garnet-ui/plugin"

private alias I = Garnet::Input

private def canvas_world
  world = Garnet::World.new
  input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
  panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(padding: 10_f32)))
  canvas = Garnet::UI::Widgets.button(style: Garnet::UI::Style.new(
    layout: Garnet::Layout::Style.new(width: Garnet::Layout::Length.points(200), height: Garnet::Layout::Length.points(100))))
  panel << canvas
  world.add_resource(Garnet::Scene::Screen.new(400, 300, 2))
  world.add_plugin(Garnet::UI::Plugin.new(panel))
  seen = [] of Tuple(Garnet::UI::EventKind, I::PointerInfo)
  state = canvas[Garnet::UI::Interactive].state
  {Garnet::UI::EventKind::PointerDown, Garnet::UI::EventKind::PointerMove, Garnet::UI::EventKind::PointerUp}.each do |kind|
    state.on(kind) { |event| seen << {event.kind, event.pointer} }
  end
  {world, input.devices, seen}
end

describe Garnet::UI::Event do
  it "carries pen pressure and tilt from input events to widget listeners" do
    world, devices, seen = canvas_world
    world.frame(0_f32)
    pen = I::PointerInfo.pen(0.3, 20, -10)
    devices.mouse_move(50, 50, pen.copy_with(pressure: 0_f32))
    devices.mouse_button(:left, :press, pointer: pen)
    world.frame(0_f32)
    devices.mouse_move(60, 50, pen.copy_with(pressure: 0.9_f32))
    world.frame(0_f32)
    devices.mouse_button(:left, :release, pointer: pen.copy_with(pressure: 0_f32))
    world.frame(0_f32)
    down = seen.find! { |(kind, _)| kind.pointer_down? }[1]
    down.should eq(pen)
    moves = seen.select { |(kind, _)| kind.pointer_move? }.map { |(_, info)| info.pressure }
    moves.should contain(0.9_f32)
    up = seen.find! { |(kind, _)| kind.pointer_up? }[1]
    up.pressure.should eq(0_f32)
    up.type.pen?.should be_true
    world.close
  end

  it "gives a mouse pressure 1 while pressed and a touch stylus its own force" do
    world, devices, seen = canvas_world
    world.frame(0_f32)
    devices.mouse_move(50, 50)
    devices.mouse_button(:left, :press)
    world.frame(0_f32)
    devices.mouse_button(:left, :release)
    world.frame(0_f32)
    seen.find! { |(kind, _)| kind.pointer_down? }[1].should eq(I::PointerInfo.new(:mouse, 1_f32))
    seen.find! { |(kind, _)| kind.pointer_up? }[1].pressure.should eq(0_f32)
    seen.clear

    pencil = I::PointerInfo.pen(0.6, 5, 5)
    devices.touch(9, :begin, 50, 50, pencil)
    world.frame(0_f32)
    devices.touch(9, :end, 50, 50, pencil.copy_with(pressure: 0_f32))
    world.frame(0_f32)
    seen.find! { |(kind, _)| kind.pointer_down? }[1].should eq(pencil)
    seen.find! { |(kind, _)| kind.pointer_up? }[1].pressure.should eq(0_f32)
    world.close
  end

  it "exposes pointer fields on events routed without the plugin" do
    router = Garnet::UI::Router.new
    router.pointer.should eq(I::PointerInfo::MOUSE)
    router.move(1, 1, I::PointerInfo.pen(0.5, eraser: true))
    router.pointer.type.eraser?.should be_true
    router.touch(3, :begin, 2, 2)
    router.pointer.should eq(I::PointerInfo::TOUCH)
  end
end
