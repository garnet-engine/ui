require "spec"
require "../src/garnet-ui/plugin"
require "../src/garnet-ui/testing"

private alias I = Garnet::Input
private alias U = Garnet::UI
private alias L = Garnet::Layout

private class RecordingCanvas
  include U::KeyInputHandler

  getter strokes = [] of U::KeyStroke
  getter typed = [] of String
  getter pasted = [] of String
  property? accepts_text = false
  property claim : Array(I::Key) = [I::Key::Delete]

  def handle_key(stroke : U::KeyStroke) : Bool
    strokes << stroke
    claim.includes?(stroke.key)
  end

  def insert_text(value : String) : Bool
    typed << value
    true
  end

  def copy_selection(&write : String ->) : Bool
    write.call("copied")
    true
  end

  def paste_text(value : String) : Bool
    pasted << value
    true
  end

  def value_text : String?
    "3 items"
  end
end

private class FakeTextInput
  include U::TextInputHandler

  def insert_text(value : String) : Bool
    true
  end

  def handle_command(command : U::TextCommand, extend_selection : Bool) : Bool
    false
  end

  def copy_selection(&_write : String ->) : Bool
    false
  end

  def cut_selection(&_write : String ->) : Bool
    false
  end
end

private class MemoryClipboard < I::Clipboard
  @value : String? = nil

  def text : String?
    @value
  end

  def text=(value : String) : Nil
    @value = value
  end
end

private def sized(width, height) : U::Style
  U::Style.new(layout: L::Style.new(width: L::Length.points(width), height: L::Length.points(height)))
end

private def canvas_entity(handler : U::KeyInputHandler) : Garnet::Entity
  canvas = U::Widgets.panel(sized(200, 100))
  canvas << U::Interactive.new
  canvas << U::KeyInputHost.new(handler)
  canvas << U::Semantics.new(:image, "Canvas", test_id: "canvas")
  canvas
end

private def plugin_world(handler : U::KeyInputHandler)
  world = Garnet::World.new
  input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
  panel = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10_f32)))
  canvas = canvas_entity(handler)
  panel << canvas
  world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
  ui = world.add_plugin(U::Plugin.new(panel))
  clipboard = MemoryClipboard.new
  input.devices.clipboard = clipboard
  world.frame(0_f32)
  {world, input.devices, ui, canvas, clipboard}
end

describe U do
  it "tracks a modifier key's own press and release" do
    mods = U.track_modifiers(I::Modifiers::None, I::Key::LeftShift, :press)
    mods.should eq(I::Modifiers::Shift)
    mods = U.track_modifiers(mods | I::Modifiers::Alt, I::Key::RightShift, :release)
    mods.should eq(I::Modifiers::Alt)
    U.track_modifiers(I::Modifiers::Control, I::Key::A, :press).should eq(I::Modifiers::Control)
  end

  it "names the platform command modifier" do
    {% if flag?(:darwin) %}
      U.primary_modifier.should eq(I::Modifiers::Super)
    {% else %}
      U.primary_modifier.should eq(I::Modifiers::Control)
    {% end %}
    U::KeyStroke.new(I::Key::S, :press, U.primary_modifier | I::Modifiers::Shift).primary?.should be_true
    U::KeyStroke.new(I::Key::S, :press, I::Modifiers::Alt).primary?.should be_false
  end
end

describe U::Event do
  it "carries the modifiers held during pointer input through UI::Plugin" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    panel = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10_f32)))
    button = U::Widgets.button(style: sized(100, 50))
    panel << button
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
    world.add_plugin(U::Plugin.new(panel))
    seen = [] of Tuple(U::EventKind, I::Modifiers, Bool, Bool)
    state = button[U::Interactive].state
    {U::EventKind::PointerDown, U::EventKind::PointerMove, U::EventKind::PointerUp, U::EventKind::Click}.each do |kind|
      state.on(kind) { |event| seen << {event.kind, event.modifiers, event.shift?, event.alt?} }
    end
    world.frame(0_f32)
    devices = input.devices
    devices.key(:left_shift, :press)
    devices.mouse_move(30, 30)
    devices.mouse_button(:left, :press, I::Modifiers::Shift)
    world.frame(0_f32)
    devices.key(:left_alt, :press, I::Modifiers::Shift)
    devices.mouse_move(40, 30)
    world.frame(0_f32)
    devices.key(:left_shift, :release, I::Modifiers::Shift | I::Modifiers::Alt)
    devices.mouse_button(:left, :release, I::Modifiers::Alt)
    world.frame(0_f32)
    down = seen.find!(&.[0].pointer_down?)
    down[1].should eq(I::Modifiers::Shift)
    down[2].should be_true
    seen.select(&.[0].pointer_move?).map(&.[1]).should contain(I::Modifiers::Shift | I::Modifiers::Alt)
    up = seen.find!(&.[0].click?)
    up[2].should be_false
    up[3].should be_true
  end

  it "clears modifiers when the window loses focus" do
    _world, devices, ui, _canvas, _clipboard = plugin_world(RecordingCanvas.new)
    world = _world
    devices.key(:left_control, :press)
    world.frame(0_f32)
    ui.router.modifiers.should eq(I::Modifiers::Control)
    devices.focus(false)
    world.frame(0_f32)
    ui.router.modifiers.should eq(I::Modifiers::None)
  end
end

describe U::WheelHandler do
  it "hands the held modifiers to event handlers and keeps the positional form" do
    panel = U::Widgets.panel(U::Style.new(layout: L::Style.new(direction: :row)))
    zoomed = [] of Tuple(Float32, Bool)
    plain = [] of Float32
    first = U::Widgets.panel(sized(100, 100))
    first << U::WheelHandler.event { |wheel| zoomed << {wheel.delta_y, wheel.primary?}; {wheel.delta_x, wheel.delta_y} }
    second = U::Widgets.panel(sized(100, 100))
    second << U::WheelHandler.new { |_x, _y, _delta_x, delta_y| plain << delta_y; {0_f32, delta_y} }
    panel << first
    panel << second
    driver = U::TestDriver.new(panel, 300, 200)
    driver.router.modifiers = U.primary_modifier
    driver.router.wheel(50, 50, 12).should eq(12)
    driver.router.modifiers = I::Modifiers::None
    driver.router.wheel(50, 50, 6)
    driver.router.wheel(150, 50, 4).should eq(4)
    zoomed.should eq([{12_f32, true}, {6_f32, false}])
    plain.should eq([4_f32])
  end
end

describe U::KeyInputHandler do
  it "gets keys first while focused and lets unclaimed keys reach gameplay" do
    canvas = RecordingCanvas.new
    world, devices, ui, entity, _clipboard = plugin_world(canvas)
    ui.router.focus_entity(entity).should be_true
    ui.router.key_focused?.should be_true
    ui.router.editing_text?.should be_false
    ui.router.captures_keyboard?.should be_false

    devices.key(:delete, :press)
    devices.key(:k, :press, I::Modifiers::Shift)
    world.frame(0_f32)
    canvas.strokes.map(&.key).should eq([I::Key::Delete, I::Key::K])
    canvas.strokes.last.shift?.should be_true
    devices.keyboard.pressed?(I::Key::Delete).should be_false
    devices.keyboard.pressed?(I::Key::K).should be_true

    devices.key(:delete, :release)
    world.frame(0_f32)
    canvas.strokes.last.release?.should be_true
  end

  it "receives typed text only while it accepts text" do
    canvas = RecordingCanvas.new
    world, devices, ui, entity, _clipboard = plugin_world(canvas)
    ui.router.focus_entity(entity)
    devices.text("a")
    world.frame(0_f32)
    canvas.typed.should be_empty
    ui.router.text_input("b").should be_false

    canvas.accepts_text = true
    ui.router.editing_text?.should be_true
    ui.router.idle_input_key.should be_nil
    devices.text("c")
    devices.key(:j, :press)
    world.frame(0_f32)
    canvas.typed.should eq(["c"])
    # An unclaimed key stays with the UI while the widget edits text.
    devices.keyboard.pressed?(I::Key::J).should be_false
  end

  it "routes copy and paste shortcuts to the focused widget" do
    canvas = RecordingCanvas.new
    world, devices, ui, entity, clipboard = plugin_world(canvas)
    ui.router.focus_entity(entity)
    devices.key(:c, :press, U.primary_modifier)
    world.frame(0_f32)
    clipboard.text.should eq("copied")
    clipboard.text = "pasted"
    devices.key(:v, :press, U.primary_modifier)
    world.frame(0_f32)
    canvas.pasted.should eq(["pasted"])
    devices.keyboard.pressed?(I::Key::V).should be_false
  end

  it "leaves a focused text field inside the widget to text editing" do
    canvas = RecordingCanvas.new
    entity = canvas_entity(canvas)
    field = U::Widgets.panel(sized(80, 20))
    field << U::Interactive.new
    field << U::TextInputHost.new(FakeTextInput.new)
    entity << field
    driver = U::TestDriver.new(entity, 300, 200)
    driver.router.focus_entity(field).should be_true
    driver.router.key_focused?.should be_false
    driver.router.idle_input_key.should be_nil
    driver.press(I::Key::Delete).should be_false
    canvas.strokes.should be_empty
    driver.type("x").should be_true
  end

  it "bubbles keys from a focused child to an ancestor handler" do
    canvas = RecordingCanvas.new
    entity = canvas_entity(canvas)
    button = U::Widgets.button(style: sized(40, 20))
    entity << button
    driver = U::TestDriver.new(entity, 300, 200)
    driver.router.focus_entity(button)
    driver.press(I::Key::Delete, I::Modifiers::Alt).should be_true
    driver.press(I::Key::Q).should be_false
    canvas.strokes.map { |stroke| {stroke.key, stroke.transition} }.should eq([
      {I::Key::Delete, I::Transition::Press}, {I::Key::Delete, I::Transition::Release},
      {I::Key::Q, I::Transition::Press}, {I::Key::Q, I::Transition::Release},
    ])
    canvas.strokes.first.alt?.should be_true
  end

  it "reports the handler's value to accessibility" do
    canvas = RecordingCanvas.new
    driver = U::TestDriver.new(canvas_entity(canvas), 300, 200)
    driver.frame.accessibility.find! { |node| node.test_id == "canvas" }.value.should eq("3 items")
  end
end

describe U::BeforeLayout do
  it "lets a widget rebuild its semantic children before each layout" do
    revision = [0]
    built = [-1]
    calls = [0]
    canvas = U::Widgets.panel(sized(200, 100))
    canvas << U::BeforeLayout.new do
      calls[0] += 1
      next if built[0] == revision[0]
      built[0] = revision[0]
      canvas.children.to_a.each { |child| child.kill!; canvas.delete(child) }
      (revision[0] + 1).times do |index|
        node = U::Widgets.panel(sized(10, 10))
        node << U::Semantics.new(:button, "Item #{index}", test_id: "item-#{index}")
        canvas << node
      end
    end
    driver = U::TestDriver.new(canvas, 300, 200)
    driver.frame.accessibility.map(&.test_id).should eq(["item-0"])
    revision[0] = 2
    driver.refresh.accessibility.map(&.test_id).should eq(["item-0", "item-1", "item-2"])
    driver.refresh
    calls[0].should eq(3)
  end
end

describe U::FocusId do
  it "preserves keyboard focus across UI tree rebuilds by nearest FocusId" do
    root = U::Widgets.panel(sized(300, 200))
    handler1 = RecordingCanvas.new
    handler2 = RecordingCanvas.new

    mount_list = ->(h : RecordingCanvas) do
      root.children.to_a.each { |child| U::Components.unmount(root, child) }
      list = U::Widgets.panel(sized(200, 100))
      list << U::Interactive.new
      list << U::FocusId.new("sidebar-list")
      list << U::KeyInputHost.new(h)
      row = U::Widgets.button(style: sized(180, 28))
      list << row
      root << list
      {list, row}
    end

    _list1, row1 = mount_list.call(handler1)
    driver = U::TestDriver.new(root, 300, 200)
    driver.router.focus_entity(row1).should be_true
    driver.router.focused_id.should eq("sidebar-list")

    # Rebuild the tree (unmounting row1 and list1, creating new list2 with same FocusId)
    list2, _row2 = mount_list.call(handler2)
    driver.refresh
    driver.router.focused?.should be_true
    driver.router.focused_id.should eq("sidebar-list")
    list2[U::Interactive].state.focused?.should be_true

    # Subsequent keys route directly to the rebuilt region's KeyInputHost
    driver.press(I::Key::Delete).should be_true
    handler2.strokes.map(&.key).should contain(I::Key::Delete)

    # Explicit blur clears FocusId so subsequent rebuilds do not re-focus it
    driver.router.blur
    driver.router.focused?.should be_false
    driver.router.focused_id.should be_nil
    _list3, _row3 = mount_list.call(RecordingCanvas.new)
    driver.refresh
    driver.router.focused?.should be_false

    # focus_by_id focuses directly by FocusId
    driver.router.focus_by_id("sidebar-list").should be_true
    driver.router.focused_id.should eq("sidebar-list")
  end
end
