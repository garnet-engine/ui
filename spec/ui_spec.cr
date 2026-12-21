require "spec"
require "../src/garnet-ui"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias U = Garnet::UI
alias L = Garnet::Layout

private def ui_fixture
  root = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 10_f32, gap: 5_f32)))
  button = U::Widgets.button(style: U::Style.new(layout: L::Style.new(width: L::Length.points(80), height: L::Length.points(30))))
  root << button
  {U::Root.new(root), root, button, U::Router.new}
end

it "materializes layout without overwriting authored transforms and retains prior frames" do
  ui, root, button, router = ui_fixture
  button << Garnet::Scene::Components::Transform.new(x: 3_f32)
  first = ui.layout(200_f32, 100_f32)
  first.box(button).x.should eq(10)
  button[Garnet::Scene::Components::Transform].x.should eq(3)
  router.present(first)
  hits = 0
  button[U::Interactive].state.on(:click) { |_event| hits += 1 }
  router.move(14_f32, 12_f32)
  router.down
  router.up
  hits.should eq(1)
  first.box(button).width.should eq(80)
  ui.close
  router.close
end

it "routes capture target bubble with stable listener views and cancellation" do
  ui, root, button, router = ui_fixture
  root << U::Interactive.new(U::Interaction.new(focusable: false))
  order = [] of String
  root[U::Interactive].state.on(:click, capture: true) { |_e| order << "capture" }
  late = button[U::Interactive].state.on(:click) { |_e| order << "removed" }
  button[U::Interactive].state.on(:pointer_down) { |_e| late.close }
  button[U::Interactive].state.on(:click) do |_e|
    order << "target"
    root[U::Interactive].state.on(:click) { |_e| order << "new" }
  end
  root[U::Interactive].state.on(:click) { |_e| order << "bubble" }
  router.present(ui.layout(200_f32, 100_f32))
  router.move(15_f32, 15_f32)
  router.down
  router.up
  order.should eq(["capture", "target", "bubble"])
end

it "requires matching eligible down/up and cancels destroyed or detached owners" do
  ui, root, button, router = ui_fixture
  count = 0
  subscription = button[U::Interactive].state.on(:click) { |_e| count += 1 }
  router.present(ui.layout(200_f32, 100_f32))
  router.move(15_f32, 15_f32)
  router.down
  router.move(150_f32, 70_f32)
  router.up
  count.should eq(0)
  router.move(15_f32, 15_f32)
  router.down
  root.delete(button)
  router.up
  count.should eq(0)
  subscription.active?.should be_false
  button[U::Interactive].state.pressed?.should be_false
end

it "focuses buttons by keyboard and honors disabled ancestors and focus loss" do
  ui, root, button, router = ui_fixture
  count = 0
  button[U::Interactive].state.on(:click) { |_e| count += 1 }
  router.present(ui.layout(200_f32, 100_f32))
  router.tab
  button[U::Interactive].state.focused?.should be_true
  router.activate
  count.should eq(1)
  root << U::Style.new(enabled: false)
  router.activate
  count.should eq(1)
  router.blur
  button[U::Interactive].state.focused?.should be_false
end

it "uses presented geometry for hit tests and clips against transformed ancestors" do
  ui, root, button, router = ui_fixture
  root << U::Style.new(layout: L::Style.new(width: L::Length.points(40), height: L::Length.points(40)), clip: true)
  root << Garnet::Scene::Components::Transform.new(x: 20_f32)
  count = 0
  button[U::Interactive].state.on(:click) { |_e| count += 1 }
  router.present(ui.layout(200_f32, 100_f32))
  router.move(80_f32, 15_f32)
  router.down
  router.up
  count.should eq(0)
  root << Garnet::Scene::Components::Transform.new(x: 100_f32)
  router.move(25_f32, 15_f32)
  router.down
  router.up
  count.should eq(1) # old presented placement remains authoritative
end

it "stops ancestor propagation while preserving remaining target listeners" do
  ui, root, button, router = ui_fixture
  root << U::Interactive.new(U::Interaction.new(focusable: false))
  order = [] of Int32
  button[U::Interactive].state.on(:click) { |event| order << 1; event.stop_propagation }
  button[U::Interactive].state.on(:click) { |_event| order << 2 }
  root[U::Interactive].state.on(:click) { |_event| order << 3 }
  router.present(ui.layout(200_f32, 100_f32))
  router.tab
  router.activate
  order.should eq([1, 2])
end

it "allows generated clips to be toggled and restores hover after enabling" do
  ui, root, button, router = ui_fixture
  root << U::Style.new(clip: true)
  router.present(ui.layout(200_f32, 100_f32))
  router.move(15_f32, 15_f32)
  button[U::Interactive].state.hovered?.should be_true
  root << U::Style.new(enabled: false)
  router.activate
  button[U::Interactive].state.hovered?.should be_false
  root << U::Style.new
  router.present(ui.layout(200_f32, 100_f32))
  button[U::Interactive].state.hovered?.should be_true
end

it "rejects input outside the presented viewport even when a child overflows" do
  root = U::Widgets.panel
  button = U::Widgets.button(style: U::Style.new(layout: L::Style.new(width: L::Length.points(20), height: L::Length.points(20), x: 60_f32, absolute: true)))
  root << button
  ui = U::Root.new(root)
  router = U::Router.new
  count = 0
  button[U::Interactive].state.on(:click) { |_e| count += 1 }
  router.present(ui.layout(50_f32, 50_f32))
  router.move(65_f32, 5_f32)
  router.down
  router.up
  count.should eq(0)
end

it "supports prevented default clicks and deferred structural changes" do
  ui, root, button, router = ui_fixture
  state = button[U::Interactive].state
  count = 0
  subscription = state.on(:pointer_down) { |event| event.prevent_default }
  state.on(:click) { |event| count += 1; event.defer { root.delete(button); nil } }
  router.present(ui.layout(200_f32, 100_f32))
  router.move(15_f32, 15_f32)
  router.down
  router.up
  count.should eq(0)
  subscription.close
  router.down
  router.up
  count.should eq(1)
  root.children.empty?.should be_true
  state.closed?.should be_true
end

it "matches scene stacking order and changes it only when a new frame is presented" do
  root = U::Widgets.panel
  style = U::Style.new(layout: L::Style.new(width: L::Length.points(30), height: L::Length.points(30), absolute: true))
  first, second = U::Widgets.button(style: style), U::Widgets.button(style: style)
  root << first
  root << second
  ui = U::Root.new(root)
  router = U::Router.new
  order = [] of Int32
  first[U::Interactive].state.on(:click) { |_e| order << 1 }
  second[U::Interactive].state.on(:click) { |_e| order << 2 }
  router.present(ui.layout(50_f32, 50_f32))
  router.move(5_f32, 5_f32)
  second << Garnet::Scene::Components::Z.new(10_f32)
  router.down
  router.up
  router.present(ui.layout(50_f32, 50_f32))
  router.down
  router.up
  order.should eq([2, 1])
end

it "cancels handler ownership when closed before the first layout" do
  ui, _root, button, _router = ui_fixture
  subscription = button[U::Interactive].state.on(:click) { |_event| }
  ui.close
  subscription.active?.should be_false
end

it "cancels stale capture after reparenting without discarding a live widget's handlers" do
  root = U::Widgets.panel
  style = U::Style.new(layout: L::Style.new(height: L::Length.points(40)))
  first, second = U::Widgets.panel(style), U::Widgets.panel(style)
  button = U::Widgets.button(style: U::Style.new(layout: L::Style.new(width: L::Length.points(20), height: L::Length.points(20))))
  root << first
  root << second
  first << button
  ui, router = U::Root.new(root), U::Router.new
  count = 0
  state = button[U::Interactive].state
  subscription = state.on(:click) { |_event| count += 1 }
  router.present(ui.layout(100_f32, 100_f32))
  router.move(5_f32, 5_f32)
  router.down
  first.delete(button)
  second << button
  router.move(5_f32, 5_f32)
  subscription.active?.should be_true
  state.pressed?.should be_false
  router.present(ui.layout(100_f32, 100_f32))
  router.tab
  router.activate
  count.should eq(1)
end

describe "keyboard reveal" do
  it "reveals a requested field once and follows a rebuilt focus ID to its new layout position" do
    scroll = U::Widgets.scroll_view
    spacer = U::Widgets.panel(U::Style.new(layout: L::Style.new(height: 80, shrink: 0)))
    scroll << spacer
    build = -> {
      item = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: 25, shrink: 0)))
      item << U::FocusId.new("entry")
      scroll << item
      item
    }
    original = build.call
    original << U::RequestFocus.new
    root = U::Root.new(scroll)
    router = U::Router.new
    present = -> { router.present(root.layout(110_f32, 60_f32)) }
    present.call
    position = scroll[U::Scroll].position
    position.offset.should eq(45)
    position.offset = 0_f32
    present.call
    position.offset.should eq(0)
    scroll.delete(original)
    original.kill!
    spacer << U::Style.new(layout: L::Style.new(height: 120, shrink: 0))
    build.call
    present.call
    router.focused_id.should eq("entry")
    position.offset.should eq(85)
  ensure
    router.try(&.close)
    root.try(&.close)
  end

  it "shows the entire tab stop, including reverse traversal, without chasing wheel input" do
    scroll = U::Widgets.scroll_view
    4.times do |i|
      item = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: 30, shrink: 0)))
      item << U::FocusId.new("row#{i}")
      scroll << item
    end
    root = U::Root.new(scroll)
    router = U::Router.new
    present = -> { router.present(root.layout(120_f32, 45_f32)) }
    position = scroll[U::Scroll].position
    present.call
    router.tab.should be_true
    position.offset.should eq(0)
    router.tab.should be_true
    router.focused_id.should eq("row1")
    position.offset.should eq(15)
    router.tab.should be_true
    position.offset.should eq(45)
    present.call
    router.tab(reverse: true).should be_true
    position.offset.should eq(30)
    present.call
    router.wheel(10_f32, 10_f32, 45_f32)
    present.call
    position.offset.should eq(75)
    router.focus_by_id("row0").should be_true
    position.offset.should eq(0)
  ensure
    router.try(&.close)
    root.try(&.close)
  end

  it "moves nested scroll views inside out and keeps unrelated views still" do
    outer = U::Widgets.scroll_view
    other = U::Widgets.scroll_view(L::Style.new(height: 80, shrink: 0))
    other << U::Widgets.panel(U::Style.new(layout: L::Style.new(height: 200, shrink: 0)))
    outer << other
    inner = U::Widgets.scroll_view(L::Style.new(height: 50, shrink: 0))
    outer << inner
    inner << U::Widgets.panel(U::Style.new(layout: L::Style.new(height: 90, shrink: 0)))
    item = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: 20, shrink: 0)))
    item << U::FocusId.new("last")
    inner << item
    outer << U::Widgets.panel(U::Style.new(layout: L::Style.new(height: 90, shrink: 0)))
    root = U::Root.new(outer)
    router = U::Router.new
    router.present(root.layout(120_f32, 70_f32))
    router.focus_by_id("last").should be_true
    inner[U::Scroll].position.offset.should eq(60)
    outer[U::Scroll].position.offset.should eq(60)
    other[U::Scroll].position.offset.should eq(0)
    node = root.layout(120_f32, 70_f32).accessibility.find!(&.entity.==(item))
    node.bounds.y.should eq(50)
    node.bounds.height.should eq(20)
  ensure
    router.try(&.close)
    root.try(&.close)
  end
end

it "scrolls clipped children and hit tests against the frame actually presented" do
  body = U::Widgets.panel
  scroll = U::Widgets.scroll_view(layout: L::Style.new(width: L::Length.points(100), height: L::Length.points(40)))
  body << scroll
  buttons = Array(Garnet::Entity).new(3) do
    button = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: L::Length.points(30), shrink: 0_f32)))
    scroll << button
    button
  end
  root = U::Root.new(body)
  router = U::Router.new
  clicked = [] of Int32
  buttons.each_with_index do |button, index|
    button[U::Interactive].state.on(:click) { |_event| clicked << index }
  end
  first = root.layout(120_f32, 100_f32)
  first.scroll_limit(scroll).should eq(50_f32)
  router.present(first)
  router.wheel(10_f32, 10_f32, 999_f32).should eq(50_f32)
  router.move(10_f32, 15_f32)
  router.down
  router.up
  clicked.should eq([0])
  router.present(root.layout(120_f32, 100_f32))
  router.down
  router.up
  clicked.should eq([0, 2])
  router.wheel(10_f32, 45_f32, -30_f32).should eq(0_f32)
  router.wheel(10_f32, 10_f32, -30_f32).should eq(-30_f32)
  router.close
  root.close
end

it "keeps nested wrapped messages above the next item when scrolling and resizing" do
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  scroll = U::Widgets.scroll_view(L::Style.new(gap: 8))
  card = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 5, shrink: 0)))
  row = U::Widgets.panel(U::Style.new(layout: L::Style.new(direction: :row, align: :center, shrink: 0)))
  label = U::Label.new("Wrapped text " * 65, family, 13)
  text = U::Widgets.label(label, U::Style.new(layout: L::Style.new(grow: 1, basis: 0, min_width: 0)))
  reply = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: 24, shrink: 0)))
  row << text
  card << row
  scroll << card
  scroll << reply
  root = U::Root.new(scroll)
  [180_f32, 310_f32, 180_f32].each do |width|
    scroll[U::Scroll].position.offset = 10000_f32
    frame = root.layout(width, 100_f32)
    height = label.paragraph(width - 10).height
    frame.box(text).height.should be_close(height, 0.1)
    frame.box(card).height.should be_close(height + 10, 0.1)
    frame.box(reply).y.should be_close(height + 18, 0.1)
    frame.scroll_limit(scroll).should be_close(height + 42 - 100, 0.1)
    frame.find(role: :button).should eq([reply])
  end
ensure
  root.try &.close
end

it "passes unused wheel distance to its enclosing scroll view and clamps on resize" do
  outer = U::Widgets.scroll_view
  inner = U::Widgets.scroll_view(layout: L::Style.new(height: L::Length.points(40), shrink: 0_f32))
  outer << inner
  inner << U::Widgets.panel(U::Style.new(layout: L::Style.new(height: L::Length.points(60), shrink: 0_f32)))
  outer << U::Widgets.panel(U::Style.new(layout: L::Style.new(height: L::Length.points(70), shrink: 0_f32)))

  root = U::Root.new(outer)
  router = U::Router.new
  begin
    frame = root.layout(100_f32, 60_f32)
    frame.scroll_limit(inner).should eq(20_f32)
    frame.scroll_limit(outer).should eq(50_f32)
    router.present(frame)
    router.wheel(10_f32, 10_f32, 35_f32).should eq(35_f32)
    inner[U::Scroll].position.offset.should eq(20_f32)
    outer[U::Scroll].position.offset.should eq(15_f32)
    resized = root.layout(100_f32, 120_f32)
    resized.scroll_limit(outer).should eq(0_f32)
    outer[U::Scroll].position.offset.should eq(0_f32)
  ensure
    router.close
    root.close
  end
end

it "includes bottom padding in scroll_limit so scrolled content preserves symmetrical padding" do
  scroll = U::Widgets.scroll_view(layout: L::Style.new(width: L::Length.points(120), height: L::Length.points(100), padding: 20_f32))
  child = U::Widgets.panel(U::Style.new(layout: L::Style.new(height: L::Length.points(150), shrink: 0_f32)))
  scroll << child
  root = U::Root.new(scroll)
  begin
    frame = root.layout(120_f32, 100_f32)
    # Top padding (20) + child height (150) + bottom padding (20) = 190 total; 190 - 100 viewport = 90.
    frame.scroll_limit(scroll).should eq(90_f32)
  ensure
    root.close
  end
end

it "closes interaction state when its World entity is destroyed and the UI republishes" do
  ui, root, button, router = ui_fixture
  world = Garnet::World.new
  world.adopt(root)
  router.present(ui.layout(200_f32, 100_f32))
  state = button[U::Interactive].state

  button.kill!
  router.present(ui.layout(200_f32, 100_f32))
  state.closed?.should be_true
ensure
  ui.try &.close
  router.try &.close
end

describe U::TextBuffer do
  it "moves and deletes whole Unicode graphemes and replaces an extended selection" do
    text = U::TextBuffer.new("Ame\u0301🐝")
    text.command(:backspace)
    text.text.should eq("Ame\u0301")
    text.command(:left, extend_selection: true)
    text.selection.should eq(2...5)
    text.commit("é")
    text.text.should eq("Amé")
    text.cursor.should eq(4)
  end

  it "keeps preedit separate and restores the old selection on cancel" do
    text = U::TextBuffer.new("fruit")
    text.select(1, 3)
    text.preedit("仮")
    text.text.should eq("fruit")
    text.display.should eq("f仮it")
    text.cancel_composition
    text.selection.should eq(1...3)
    text.preedit("漢")
    text.commit("漢字")
    text.text.should eq("f漢字it")
    text.cursor.should eq(7)
  end
end

it "routes committed text and edit commands to the focused field" do
  root = U::Widgets.panel
  field = U::Widgets.text_field(U::TextField.new("a", Garnet::Text::FontFamily.new([Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS)).as(Garnet::Text::Font)])))
  root << field
  ui = U::Root.new(root)
  router = U::Router.new
  router.present(ui.layout(200_f32, 100_f32))
  router.tab
  router.text_input("é").should be_true
  state = field[U::Editable].field.buffer
  state.text.should eq("aé")
  router.text_command(:backspace).should be_true
  state.text.should eq("a")
  router.text_preedit("仮").should be_true
  router.blur
  state.display.should eq("a")
  router.text_input("z").should be_false
ensure
  router.try &.close
  ui.try &.close
end

it "can idle with a focused text field until focus, input or the live buffer changes" do
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  field = U::TextField.new("plan", Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)]))
  node = U::Widgets.text_field(field)
  root = U::Widgets.panel
  root << node
  ui = U::Root.new(root)
  router = U::Router.new
  router.present(ui.layout(240_f32, 110_f32))
  initial = router.idle_input_key
  node << U::RequestFocus.new
  router.present(ui.layout(240_f32, 110_f32))
  router.editing_text?.should be_true
  focused = router.idle_input_key
  focused.should_not be_nil
  focused.should_not eq(initial)
  router.present(ui.layout(240_f32, 110_f32))
  router.idle_input_key.should eq(focused)

  field.buffer.select(0, 4)
  selected = router.idle_input_key
  selected.should_not eq(focused)
  field.buffer.preedit("案")
  router.idle_input_key.should_not eq(selected)
  field.buffer.cancel_composition
  router.idle_input_key.should eq(selected)
  field.buffer.replace_all("edit")
  field.buffer.select(0, 4)
  changed = router.idle_input_key
  changed.should_not eq(selected)
  router.text_input("go").should be_true
  router.idle_input_key.should_not eq(changed)
ensure
  router.try &.close
  ui.try &.close
end

it "selects text through the transformed geometry of the presented field" do
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  root = U::Widgets.panel
  field = U::Widgets.text_field(U::TextField.new("sand", family))
  field << Garnet::Scene::Components::Transform.new(x: 30_f32)
  root << field
  ui = U::Root.new(root)
  router = U::Router.new
  router.present(ui.layout(200_f32, 100_f32))

  router.move(36_f32, 13_f32)
  router.down
  router.move(150_f32, 13_f32)
  router.up
  field[U::Editable].field.buffer.selection.should eq(0...4)
  router.text_input("clay")
  field[U::Editable].field.buffer.text.should eq("clay")
ensure
  router.try &.close
  ui.try &.close
end

it "routes the primary touch and cancels capture without clicking" do
  ui, _root, button, router = ui_fixture
  calls = [] of Tuple(U::EventKind, UInt64?)
  button[U::Interactive].state.on(:pointer_cancel) { |event| calls << {event.kind, event.pointer_id} }
  button[U::Interactive].state.on(:click) { |event| calls << {event.kind, event.pointer_id} }
  router.present(ui.layout(200_f32, 100_f32))
  router.touch(8_u64, :begin, 15_f32, 15_f32).should be_true
  router.touch(9_u64, :begin, 20_f32, 15_f32).should be_false
  router.touch(8_u64, :cancel, 15_f32, 15_f32).should be_true
  button[U::Interactive].state.pressed?.should be_false
  router.touch(9_u64, :begin, 15_f32, 15_f32).should be_true
  router.touch(9_u64, :end, 15_f32, 15_f32).should be_true
  calls.should eq([{U::EventKind::PointerCancel, 8_u64}, {U::EventKind::Click, 9_u64}])
ensure
  router.try &.close
  ui.try &.close
end

it "moves focus spatially and exposes semantic roles from the presented layout" do
  ui, root, top, router = ui_fixture
  next_button = U::Widgets.button(style: top[U::Style])
  next_button << U::Semantics.new(:button, label: "Next")
  root << next_button
  frame = ui.layout(200_f32, 100_f32)
  router.present(frame)
  router.tab
  top[U::Interactive].state.focused?.should be_true
  router.navigate(:down).should be_true
  next_button[U::Interactive].state.focused?.should be_true
  frame.accessibility.find { |node| node.label == "Next" }.not_nil!.role.should eq(U::Role::Button)
ensure
  router.try &.close
  ui.try &.close
end

describe U::DispatchTrace do
  it "captures actual dispatch order, prevention and stopping without invoking skipped listeners" do
    ui, root, button, router = ui_fixture
    root << Garnet::Name.new("screen")
    root << U::Interactive.new(U::Interaction.new(focusable: false))
    button << Garnet::Name.new("apply")
    button << U::Semantics.new(:button, "Save", test_id: "save-button")
    root[U::Interactive].state.on(:click, capture: true) { |event| event.prevent_default }
    button[U::Interactive].state.on(:click) { |event| event.stop_immediate_propagation }
    root[U::Interactive].state.on(:click) { |_| fail("Propagation should stop") }
    router.present(ui.layout(200_f32, 100_f32))
    router.trace.should be_nil
    trace = router.trace = U::DispatchTrace.new(3)
    router.move(15_f32, 15_f32)
    router.down
    router.up
    trace.entries.size.should eq(3)
    click = trace.entries.last
    click.kind.click?.should be_true
    click.path.map(&.name).should eq(["screen", "apply"])
    click.path.last.test_id.should eq("save-button")
    click.handlers.map(&.phase).should eq([U::Phase::Capture, U::Phase::Target])
    click.prevented.should be_true
    click.stopped.should be_true
    click.failed.should be_false
    click.duration.should be >= click.handlers.sum(&.duration)
    trace.paused = true
    router.activate
    trace.entries.last.sequence.should eq(click.sequence)
    trace.clear
    trace.entries.should be_empty
    trace.paused = false
    router.move(16_f32, 15_f32)
    trace.entries.should be_empty
    router.trace = U::DispatchTrace.new(moves: true)
    router.move(17_f32, 15_f32)
    router.trace.try(&.entries.last.kind.pointer_move?).should be_true
  ensure
    router.try(&.close)
    ui.try(&.close)
  end

  it "keeps a failed invocation and preserves normal error handling" do
    ui, _, button, router = ui_fixture
    button[U::Interactive].state.on(:click) { |_| raise "failed command" }
    trace = router.trace = U::DispatchTrace.new
    router.present(ui.layout(200_f32, 100_f32))
    router.move(15_f32, 15_f32)
    router.down
    expect_raises(Exception, "failed command") { router.up }
    trace.entries.last.failed.should be_true
    trace.entries.last.handlers.last.failed.should be_true
    expect_raises(ArgumentError) { U::DispatchTrace.new(0) }
  ensure
    router.try(&.close)
    ui.try(&.close)
  end
end

describe "directional focus map" do
  it "matches explicit and spatial moves without changing focus or invoking reveal" do
    ui, root, top, router = ui_fixture
    middle = U::Widgets.button(style: top[U::Style])
    last = U::Widgets.button(style: top[U::Style])
    root << middle
    root << last
    top << U::FocusId.new("top")
    last << U::FocusId.new("last")
    top << U::FocusNeighbors.new({"down" => "last"})
    last << U::FocusNeighbors.new({"up" => "top"})
    router.present(ui.layout(200_f32, 150_f32))
    map = router.directional_focus_map
    router.focused?.should be_false
    map.entry.should eq(top)
    map.unreachable.to_a.should eq([middle])
    map.routes[top][U::FocusDirection::Down].should eq(last)
    map.routes[middle][U::FocusDirection::Up].should eq(top)
    router.navigate(:down)
    router.navigate(:down)
    router.focused_id.should eq("last")
    last << U::FocusNeighbors.new({"up" => "missing"})
    router.directional_focus_map.unreachable.should be_empty
    router.navigate(:up)
    middle[U::Interactive].state.focused?.should be_true
    middle << U::FocusReveal.new { |_| raise "Inspection must not scroll" }
    dynamic = router.directional_focus_map
    dynamic.routes[middle].should be_empty
    dynamic.unreachable.should be_empty
    top << U::FocusReveal.new { |_| raise "Snapshot already taken" }
    map.unreachable.to_a.should eq([middle])
  ensure
    router.try &.close
    ui.try &.close
  end

  it "falls back to a visible row when the explicit destination is clipped" do
    scroll = U::Widgets.scroll_view
    rows = Array.new(3) do |index|
      row = U::Widgets.button(style: U::Style.new(layout: L::Style.new(height: 30, shrink: 0)))
      row << U::FocusId.new("row#{index}")
      scroll << row
      row
    end
    rows.first << U::FocusNeighbors.new({"down" => "row2"})
    ui = U::Root.new(scroll)
    router = U::Router.new
    router.present(ui.layout(120_f32, 45_f32))
    map = router.directional_focus_map
    map.routes.keys.should eq(rows.first(2))
    map.routes[rows.first][U::FocusDirection::Down].should eq(rows[1])
    router.tab
    router.navigate(:down)
    router.focused_id.should eq("row1")
  ensure
    router.try &.close
    ui.try &.close
  end

  it "respects modal scope and directions consumed by a slider" do
    ui, root, outside, router = ui_fixture
    dialog = U::Widgets.panel(U::Style.new)
    dialog << U::Modal.new
    slider = U::Widgets.slider(0.5_f32, step: 0.1_f32, style: outside[U::Style])
    slider << U::FocusNeighbors.new({"right" => "next"})
    other = U::Widgets.button(style: outside[U::Style])
    other << U::FocusId.new("next")
    dialog << slider
    dialog << other
    root << dialog
    router.present(ui.layout(200_f32, 200_f32))
    router.tab unless router.focused?
    map = router.directional_focus_map
    map.routes.keys.should eq([slider, other])
    map.routes[slider].keys.should eq([U::FocusDirection::Down])
    slider[U::Amount].value.should eq(0.5_f32)
    router.navigate(:right).should be_true
    slider[U::Amount].value.should be > 0.5_f32
  ensure
    router.try &.close
    ui.try &.close
  end
end
