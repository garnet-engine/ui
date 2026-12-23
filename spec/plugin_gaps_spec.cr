require "spec"
require "../src/garnet-ui/plugin"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private alias I = Garnet::Input
private alias U = Garnet::UI
private alias L = Garnet::Layout

private record Answered, id : Int32

private def button_style
  U::Style.new(layout: L::Style.new(width: 80, height: 40))
end

# A world with a button and a modal dialog holding one more button.
private def modal_world(navigation : U::Plugin::Navigation = U::Plugin::Navigation::Focused)
  world = Garnet::World.new
  input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
  input.map.button(:answer, [I::Key::Num1.control, I::Key::E.control])
  root = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10)))
  root << U::Widgets.button(style: button_style)
  dialog = U::Widgets.dialog(root, 200_f32, 120_f32, label: "Question", open: true, dismiss_outside: false)
  inside = U::Widgets.button(style: button_style)
  dialog << inside
  world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
  ui = world.add_plugin(U::Plugin.new(root, navigation: navigation))
  world.frame(0_f32)
  world.frame(0_f32)
  {world, input.devices, ui, inside}
end

describe "UI::Plugin modal capture" do
  it "lets a modal keep only its navigation keys and passes the rest to gameplay" do
    world, devices, ui, _ = modal_world
    actions = world.resource(I::Actions)
    ui.router.modal?.should be_true
    devices.key(:num1, :press)
    world.frame(0_f32)
    actions.pressed?(:answer).should be_true
    devices.key(:num1, :release)
    devices.key(:e, :press)
    world.frame(0_f32)
    devices.keyboard.held?(I::Key::E).should be_true

    {I::Key::Tab, I::Key::Down, I::Key::Space, I::Key::Escape}.each do |key|
      devices.key(key, :press)
      world.frame(0_f32)
      devices.keyboard.held?(key).should be_false
      devices.key(key, :release)
      world.frame(0_f32)
    end
    world.close
  end

  it "leaves arrow keys to gameplay with navigation: :none, even in a modal" do
    world, devices, ui, _ = modal_world(:none)
    actions = world.resource(I::Actions)
    ui.router.focused?.should be_true # the modal took focus
    devices.key(:right, :press)
    world.frame(0_f32)
    actions.held?(:menu_right).should be_true
    devices.key(:tab, :press)
    world.frame(0_f32)
    devices.keyboard.held?(I::Key::Tab).should be_false
    world.close
  end

  it "keeps arrow keys for gameplay after a click focuses a button with navigation: :none" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    root = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10)))
    button = U::Widgets.button(style: button_style)
    root << button
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
    ui = world.add_plugin(U::Plugin.new(root, navigation: :none))
    world.frame(0_f32)
    input.devices.mouse_move(20, 20)
    input.devices.mouse_button(:left, :press)
    world.frame(0_f32)
    input.devices.mouse_button(:left, :release)
    world.frame(0_f32)
    ui.router.focused?.should be_true
    input.devices.key(:left, :press)
    world.frame(0_f32)
    world.resource(I::Actions).held?(:menu_left).should be_true
    world.close
  end
end

describe "UI::Plugin Tab and D-pad" do
  it "passes Tab to gameplay when nothing can take focus" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    input.map.button(:back, [I::Key::Tab.control])
    root = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10)))
    button = U::Widgets.button(style: button_style)
    button << U::Interactive.new(U::Interaction.new(focusable: false))
    root << button
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
    world.add_plugin(U::Plugin.new(root))
    world.frame(0_f32)
    input.devices.key(:tab, :press)
    world.frame(0_f32)
    world.resource(I::Actions).pressed?(:back).should be_true
    world.close
  end

  it "leaves the D-pad to gameplay with navigation: :none" do
    world, devices, ui, _ = modal_world(:none)
    neutral = I::GamepadSample::NEUTRAL
    devices.poll_gamepads({0 => neutral})
    world.frame(0_f32)
    devices.poll_gamepads({0 => I::GamepadSample.new(1_u16 << I::GamepadButton::DpadDown.value, neutral.axes)})
    world.frame(0_f32)
    world.resource(I::Actions).held?(:menu_down).should be_true
    world.close
  end
end

describe "UI click handlers and the world" do
  it "reaches the world from click events, emits events and presses actions" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    input.map.button(:pulse, [I::Key::Q.control])
    root = U::Widgets.panel(U::Style.new(layout: L::Style.new(direction: :row, padding: 10, gap: 10)))
    first, second, third = U::Widgets.button(style: button_style), U::Widgets.button(style: button_style), U::Widgets.button(style: button_style)
    {first, second, third}.each { |button| root << button }
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 1))
    world.add_plugin(U::Plugin.new(root))
    first[U::Interactive].state.on(:click) { |event| event.world.emit(Answered.new(1)) }
    second[U::Interactive].state.on_click_emit(Answered.new(2))
    third[U::Interactive].state.on_click_press(:pulse)
    answered = [] of Int32
    pulses = 0
    world.schedule.add(:update) do |w, _|
      w.events(Answered) { |event| answered << event.id }
      pulses += 1 if w.resource(I::Actions).pressed?(:pulse)
    end
    world.frame(0_f32)
    {20, 110, 200}.each do |x|
      input.devices.mouse_move(x, 30)
      input.devices.mouse_button(:left, :press)
      world.frame(0_f32)
      input.devices.mouse_button(:left, :release)
      world.frame(0_f32)
    end
    world.frame(0_f32)
    answered.should eq([1, 2])
    pulses.should eq(1)
    world.close
  end

  it "raises for a world-less event on a detached UI" do
    router = U::Router.new
    node = U::Widgets.button(style: button_style)
    root = U::Root.new(node)
    node[U::Interactive].state.on(:click) do |event|
      event.world?.should be_nil
      expect_raises(U::Error) { event.world }
    end
    router.present(root.layout(100_f32, 100_f32))
    router.move(10_f32, 10_f32)
    router.down
    router.up
  end
end

describe "UI layout output ownership" do
  it "raises when the game sets Placement, Visibility or the scene Picture on a UI node" do
    makers = [
      ->(node : Garnet::Entity) { node << Garnet::Scene::Components::Placement.new(4, 4); nil },
      ->(node : Garnet::Entity) { node << Garnet::Scene::Components::Visibility.new(false); nil },
      ->(node : Garnet::Entity) { node << Garnet::Graphics::Components::Picture.new(Garnet::Graphics::Drawing.record { }); nil },
    ]
    makers.each do |make|
      panel = U::Widgets.panel
      child = U::Widgets.panel(U::Style.new(layout: L::Style.new(width: 10, height: 10)))
      panel << child
      root = U::Root.new(panel)
      root.layout(100_f32, 100_f32)
      root.layout(100_f32, 100_f32) # its own outputs are fine
      make.call(child)
      expect_raises(ArgumentError, /UI layout owns/) { root.layout(100_f32, 100_f32) }
    end
  end

  it "draws a UI::Picture in the content box and follows replacements" do
    art = Garnet::Graphics::Drawing.record { }
    node = U::Widgets.picture(art, U::Style.new(layout: L::Style.new(width: 40, height: 30, padding: 5)))
    root = U::Root.new(node)
    root.layout(100_f32, 100_f32)
    nested = ->(entity : Garnet::Entity) do
      entity[Garnet::Graphics::Components::Picture].drawing.to_a.compact_map(&.as?(Garnet::Graphics::PictureOp))
    end
    ops = nested.call(node)
    ops.map(&.content).should eq([art])
    ops.first.transform.translation_2d.should eq({5_f32, 5_f32})
    other = Garnet::Graphics::Drawing.record { }
    node << U::Picture.new(other)
    root.layout(100_f32, 100_f32)
    nested.call(node).map(&.content).should eq([other])
  end
end

describe "Numeric UI and layout arguments" do
  it "accepts any number for label sizes and layout styles" do
    font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
    U::Label.new("Hi", family, 14).size.should eq(14_f32)
    style = L::Style.new(width: 140, height: L::Length.percent(50), padding: 8, gap: 2.5, grow: 1, x: 3, y: -2)
    style.width.should eq(L::Length.points(140))
    style.height.not_nil!.percent?.should be_true
    style.padding.should eq(8_f32)
    style.gap.should eq(2.5_f32)
    style.with_position(1, 2).x.should eq(1_f32)
    style.with_grow(2).grow.should eq(2_f32)
  end
end

describe "Exclusive screen input" do
  it "keeps gameplay quiet across Pause, Settings and Confirm and restores each invoking control" do
    world = Garnet::World.new
    input = world.add_plugin(I::Plugin.new(tick_mode: :frame))
    devices = input.devices
    input.map.button(:answer, [I::Key::E.control])
    world.add_resource(Garnet::Scene::Screen.new(400, 300, 1.25))
    font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
    saves = 0
    ctx = U::Declarative::MountContext.new(family, on_action: ->(action : String) { saves += 1 if action == "Save"; nil })
    doc = U::Declarative::Document.from_json({schema: U::Declarative::SCHEMA, root: {id: "pages", type: "stack", children: [
      {id: "pause", type: "column", children: [{id: "settings_button", type: "button", text: "Settings", navigate: "settings"}]},
      {id: "settings", type: "column", children: [{id: "review", type: "button", text: "Review", navigate: "confirm"}]},
      {id: "confirm", type: "column", modal: true, style: {width: 160, height: 100}, children: [
        {id: "save", type: "button", text: "Save", action: "Save", navigate: "back"},
      ]},
    ]}}.to_json)
    node, _ = doc.instantiate(ctx)
    stack = node[U::Declarative::Navigation].stack
    ui = world.add_plugin(U::Plugin.new(node))
    ui.exclusive_input = true
    neutral = I::GamepadSample::NEUTRAL
    devices.poll_gamepads({0 => neutral})
    2.times { world.frame(0_f32) }
    tap = ->(button : I::GamepadButton) {
      devices.poll_gamepads({0 => I::GamepadSample.new(1_u16 << button.value, neutral.axes)})
      world.frame(0_f32)
      devices.poll_gamepads({0 => neutral})
      world.frame(0_f32)
    }
    tap.call(I::GamepadButton::A)
    stack.current.should eq("settings")
    tap.call(I::GamepadButton::A)
    stack.current.should eq("confirm")
    devices.key(:e, :press)
    devices.mouse_move(399, 299)
    devices.mouse_button(:right, :press)
    devices.text("X")
    tap.call(I::GamepadButton::B)
    stack.current.should eq("settings")
    ui.router.focused_id.should eq("review")
    saves.should eq(0)
    devices.keyboard.held?(I::Key::E).should be_false
    devices.mouse.held?(I::MouseButton::Right).should be_false
    tap.call(I::GamepadButton::A)
    tap.call(I::GamepadButton::A)
    saves.should eq(1)
    devices.key(:escape, :press)
    devices.text("X")
    held = I::GamepadSample.new(1_u16 << I::GamepadButton::X.value, neutral.axes)
    devices.poll_gamepads({0 => held})
    world.frame(0_f32)
    stack.current.should eq("pause")
    devices.text.should be_empty
    ui.exclusive_input = false
    devices.poll_gamepads({0 => held})
    devices.key(:e, :repeat)
    world.frame(0_f32)
    ui.router.focused_id.should eq("settings_button")
    devices.gamepads[0].held?(:x).should be_false
    world.resource(I::Actions).held?(:answer).should be_false
    devices.key(:e, :release)
    devices.key(:e, :press)
    world.frame(0_f32)
    world.resource(I::Actions).pressed?(:answer).should be_true
  ensure
    world.try(&.close)
  end
end
