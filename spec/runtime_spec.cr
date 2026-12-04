require "spec"
require "../src/garnet-ui"

alias RuntimeUI = Garnet::UI

describe "retained UI runtime" do
  it "detects work in a mounted scope and stops requesting frames when its timers finish" do
    root = RuntimeUI::Widgets.panel
    view = RuntimeUI::Root.new(root)
    view.layout(32_f32, 32_f32)
    view.needs_frame?.should be_false
    widget = RuntimeUI::Components.mount(root) do |scope|
      scope.after(10.milliseconds) { }
      RuntimeUI::Widgets.panel
    end
    view.layout(32_f32, 32_f32)
    view.needs_frame?.should be_true
    view.advance(10.milliseconds)
    view.needs_frame?.should be_false
    scope = widget[RuntimeUI::Retained].scope
    scope.on_frame { |_delta| }
    view.needs_frame?.should be_true
    root.delete(widget)
    view.layout(32_f32, 32_f32)
    view.needs_frame?.should be_false
  ensure
    view.try &.close
  end

  it "advances owned timers and cancels them when their widget detaches" do
    root = RuntimeUI::Widgets.panel
    view = RuntimeUI::Root.new(root)
    events = [] of Symbol
    child = RuntimeUI::Components.mount(root) do |scope|
      scope.after(10.milliseconds) { events << :once }
      scope.interval(15.milliseconds) { events << :repeat }
      RuntimeUI::Widgets.panel
    end
    view.advance(10.milliseconds)
    view.advance(20.milliseconds)
    events.should eq([:once, :repeat, :repeat])
    root.delete(child)
    view.advance(30.milliseconds)
    events.should eq([:once, :repeat, :repeat])
  ensure
    view.try &.close
  end

  it "rebuilds a keyed fragment and closes the old scope" do
    root = RuntimeUI::Widgets.panel
    view = RuntimeUI::Root.new(root)
    source = 1
    closed = [] of Int32
    block = RuntimeUI::Widgets.panel
    block << RuntimeUI::ListOf.new(-> { [source] }, key: ->(value : Int32) { value }) do |item, scope|
      value = item.value
      scope.on_close { closed << value }
      RuntimeUI::Widgets.panel
    end
    root << block
    view.layout(40_f32, 40_f32)
    first = block.children.first
    source = 2
    first.dead?.should be_false
    view.layout(40_f32, 40_f32)
    first.dead?.should be_true
    closed.should eq([1])
    block.children.size.should eq(1)
  ensure
    view.try &.close
  end
end

it "animates box radius, opacity and themed paint through the scope clock" do
  parent = RuntimeUI::Widgets.panel
  view = RuntimeUI::Root.new(parent, RuntimeUI::Theme.dark)
  style = RuntimeUI::BoxStyle.new(fill: :surface)
  styles = RuntimeUI::ComputedTarget(RuntimeUI::BoxStyle).new { style }
  box = RuntimeUI::Components.mount(parent) do |scope|
    entity = RuntimeUI::Widgets.panel
    RuntimeUI::Transitions.box(scope, entity, styles, 100.milliseconds) { view.theme }
    entity
  end
  style = RuntimeUI::BoxStyle.new(fill: :primary, radius: 12_f32, opacity: 0.5_f32)
  view.advance(Time::Span.zero)
  view.advance(50.milliseconds)
  current = box[RuntimeUI::BoxStyle]
  current.radius.should eq(6_f32)
  current.opacity.should eq(0.75_f32)
  current.fill.should eq(view.theme.color(:surface).lerp(view.theme.color(:primary), 0.5_f32))
  view.advance(50.milliseconds)
  box[RuntimeUI::BoxStyle].fill.should eq(:primary)
ensure
  view.try &.close
end

it "mounts widgets that already own a retained scope and advances both lifetimes" do
  root = RuntimeUI::Widgets.panel
  view = RuntimeUI::Root.new(root)
  calls = [] of Symbol
  RuntimeUI::Components.mount(root) do |outer|
    outer.after(10.milliseconds) { calls << :outer }
    widget = RuntimeUI::Widgets.panel
    inner = RuntimeUI::Scope.new
    inner.after(10.milliseconds) { calls << :inner }
    widget << RuntimeUI::Retained.new(inner)
    widget
  end
  view.advance(10.milliseconds)
  calls.should eq([:outer, :inner])
ensure
  view.try &.close
end

it "reports cursor changes during capture and routes handler errors to the host" do
  root = RuntimeUI::Widgets.panel
  button = RuntimeUI::Widgets.button(style: RuntimeUI::Style.new(layout: Garnet::Layout::Style.new(
    width: Garnet::Layout::Length.points(40_f32), height: Garnet::Layout::Length.points(20_f32))))
  button << RuntimeUI::CursorHint.new(:hand, :resize_horizontal)
  root << button
  view = RuntimeUI::Root.new(root)
  errors = [] of String?
  router = RuntimeUI::Router.new(on_error: ->(error : Exception) { errors << error.message; nil })
  button[RuntimeUI::Interactive].state.on(:click) { |event| event.defer { raise "widget failed" } }
  router.present(view.layout(100_f32, 100_f32))
  router.move(5_f32, 5_f32)
  router.cursor.should eq(RuntimeUI::CursorShape::Hand)
  router.down
  router.move(90_f32, 90_f32)
  router.cursor.should eq(RuntimeUI::CursorShape::ResizeHorizontal)
  router.up
  router.cursor.should eq(RuntimeUI::CursorShape::Arrow)
  router.activate
  errors.should eq(["widget failed"])
ensure
  router.try &.close
  view.try &.close
end

it "despawns a Show branch when its condition turns false and spawns it again" do
  root = RuntimeUI::Widgets.panel
  holder = RuntimeUI::Widgets.panel
  root << holder
  view = RuntimeUI::Root.new(root)
  open = true
  calls = 0
  show = RuntimeUI::Show.new(-> { open }) do |scope|
    scope.on_close { calls += 1 }
    RuntimeUI::Widgets.panel
  end
  holder << show
  view.layout(40_f32, 40_f32)
  holder.children.size.should eq(1)
  first = holder.children.first
  open = false
  view.layout(40_f32, 40_f32)
  holder.children.size.should eq(0)
  first.dead?.should be_true
  calls.should eq(1)
  open = true
  view.layout(40_f32, 40_f32)
  holder.children.size.should eq(1)
  holder.children.first.same?(first).should be_false
  show.close(holder)
  holder.children.size.should eq(0)
  calls.should eq(2)
ensure
  view.try &.close
end

describe "UI errors and teardown" do
  it "closes timers, subscriptions, roots and routers with typed errors afterwards" do
    root = RuntimeUI::Widgets.panel
    view = RuntimeUI::Root.new(root)
    router = RuntimeUI::Router.new
    fired = [] of Symbol
    timer = uninitialized RuntimeUI::Timer
    legacy = uninitialized RuntimeUI::Timer
    RuntimeUI::Components.mount(root) do |scope|
      timer = scope.after(10.milliseconds) { fired << :closed }
      legacy = scope.after(10.milliseconds) { fired << :canceled }
      RuntimeUI::Widgets.panel
    end
    timer.close
    timer.close
    timer.closed?.should be_true
    legacy.cancel
    legacy.closed?.should be_true
    view.advance(20.milliseconds)
    fired.should be_empty

    interaction = RuntimeUI::Interaction.new
    subscription = interaction.on(:click) { |_event| }
    subscription.close
    subscription.closed?.should be_true
    other = interaction.on(:click) { |_event| }
    other.cancel
    other.closed?.should be_true
    interaction.close
    expect_raises(RuntimeUI::ClosedError, "Interaction is closed") { interaction.on(:click) { |_event| } }

    view.close
    view.closed?.should be_true
    expect_raises(RuntimeUI::ClosedError, "UI root is closed") { view.advance(1.millisecond) }
    router.close
    router.closed?.should be_true
    expect_raises(RuntimeUI::ClosedError, "Router is closed") { router.down }
  end

  it "roots its errors in Garnet::Error" do
    RuntimeUI::ClosedError.new.should be_a(RuntimeUI::Error)
    RuntimeUI::Error.new.should be_a(Garnet::Error)
    RuntimeUI::TextInputError.new.should be_a(ArgumentError)
  end
end
