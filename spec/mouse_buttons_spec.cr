require "spec"
require "../src/garnet-ui/plugin"
require "../src/garnet-ui/testing"

private alias BtnUI = Garnet::UI
private alias BtnInput = Garnet::Input

# A 200×100 canvas beside a 100×100 button.
private def button_canvas
  root = BtnUI::Widgets.panel(BtnUI::Style.new(layout: Garnet::Layout::Style.new(width: 300, height: 100, direction: :row)))
  canvas = BtnUI::Widgets.button(style: BtnUI::Style.new(layout: Garnet::Layout::Style.new(width: 200, height: 100)))
  other = BtnUI::Widgets.button(style: BtnUI::Style.new(layout: Garnet::Layout::Style.new(width: 100, height: 100)))
  root << canvas
  root << other
  {root, canvas, other}
end

private def record_events(entity : Garnet::Entity, button : BtnInput::MouseButton?) : Array(String)
  seen = [] of String
  state = entity[BtnUI::Interactive].state
  {BtnUI::EventKind::PointerDown, BtnUI::EventKind::PointerMove, BtnUI::EventKind::PointerUp,
   BtnUI::EventKind::PointerCancel, BtnUI::EventKind::ContextMenu, BtnUI::EventKind::Click}.each do |kind|
    state.on(kind, button: button) do |event|
      seen << "#{kind.to_s.underscore}:#{event.button.to_s.downcase}#{event.shift? ? "+shift" : ""}@#{event.x.to_i},#{event.y.to_i}"
    end
  end
  seen
end

describe "UI mouse button routing" do
  it "routes right- and middle-button drags to listeners that ask for them, with capture" do
    root, canvas, other = button_canvas
    driver = BtnUI::TestDriver.new(root, 300, 100)
    every = record_events(canvas, nil)
    primary = record_events(canvas, BtnInput::MouseButton::Left)
    elsewhere = record_events(other, nil)
    router = driver.router

    router.move(50, 50)
    router.modifiers = BtnInput::Modifiers::Shift
    router.down(button: :middle)
    router.captured?(BtnInput::MouseButton::Middle).should be_true
    router.move(250, 60) # over the other button: still captured by the canvas
    router.up(button: :middle)
    router.modifiers = BtnInput::Modifiers::None

    every.should eq(["pointer_move:left@50,50", "pointer_down:middle+shift@50,50",
                     "pointer_move:middle+shift@250,60", "pointer_up:middle+shift@250,60"])
    # Default listeners see plain movement only, never another button's events.
    primary.should eq(["pointer_move:left@50,50"])
    elsewhere.should be_empty
    canvas[BtnUI::Interactive].state.pressed?.should be_false
    router.captured?(BtnInput::MouseButton::Middle).should be_false
    driver.close
  end

  it "opens a context menu on a right press unless a pointer-down listener prevents it" do
    root, canvas, _ = button_canvas
    driver = BtnUI::TestDriver.new(root, 300, 100)
    seen = record_events(canvas, BtnInput::MouseButton::Right)
    router = driver.router
    router.move(20, 20)
    router.down(button: :right)
    router.up(button: :right)
    seen.should eq(["pointer_down:right@20,20", "context_menu:left@20,20", "pointer_up:right@20,20"])

    seen.clear
    canvas[BtnUI::Interactive].state.on(:pointer_down, button: :right, &.prevent_default)
    router.down(button: :right)
    router.move(30, 25)
    router.up(button: :right)
    seen.should eq(["pointer_down:right@20,20", "pointer_move:right@30,25", "pointer_up:right@30,25"])
    driver.close
  end

  it "keeps primary presses, focus and clicks to the left button" do
    root, canvas, _ = button_canvas
    driver = BtnUI::TestDriver.new(root, 300, 100)
    clicks = 0
    canvas[BtnUI::Interactive].state.on(:click) { |_event| clicks += 1 }
    router = driver.router
    router.move(20, 20)
    router.down(button: :middle)
    canvas[BtnUI::Interactive].state.pressed?.should be_false
    canvas[BtnUI::Interactive].state.focused?.should be_false
    router.up(button: :middle)
    clicks.should eq(0)
    router.down
    router.up
    clicks.should eq(1)
    driver.close
  end

  it "cancels a held button's capture on blur and on Escape" do
    root, canvas, _ = button_canvas
    driver = BtnUI::TestDriver.new(root, 300, 100)
    seen = record_events(canvas, nil)
    router = driver.router
    router.move(20, 20)
    router.down(button: :right)
    router.blur
    seen.last.should eq("pointer_cancel:right@20,20")
    router.captured?(BtnInput::MouseButton::Right).should be_false

    router.move(20, 20)
    router.down(button: :middle)
    router.escape.should be_true
    seen.last.should eq("pointer_cancel:middle@20,20")
    driver.close
  end

  it "routes every button from Input::Devices through UI::Plugin" do
    world = Garnet::World.new
    input = world.add_plugin(BtnInput::Plugin.new(tick_mode: :frame))
    root, canvas, _ = button_canvas
    world.add_resource(Garnet::Scene::Screen.new(300, 100, 1))
    world.add_plugin(BtnUI::Plugin.new(root))
    seen = record_events(canvas, nil)
    devices = input.devices
    world.frame(0_f32)
    devices.mouse_move(40, 40)
    devices.mouse_button(:right, :press, modifiers: BtnInput::Modifiers::Shift)
    world.frame(0_f32)
    devices.mouse_move(60, 45)
    world.frame(0_f32)
    devices.mouse_button(:right, :release)
    world.frame(0_f32)
    seen.should contain("pointer_down:right+shift@40,40")
    seen.should contain("pointer_move:right+shift@60,45")
    seen.should contain("pointer_up:right@60,45")
    seen.should contain("context_menu:left+shift@40,40")
  end
end
