require "spec"
require "../src/garnet-ui"

private alias TraceUI = Garnet::UI

describe Garnet::UI::LayoutTrace do
  it "measures individual binding syncs once and keeps their values out of history" do
    panel = TraceUI::Widgets.panel(TraceUI::Style.new)
    reads = 0
    panel << TraceUI::Bind.text do
      reads += 1
      sleep 2.milliseconds
      "unpublished draft"
    end
    TraceUI.bind(panel, TraceUI::Bind.compute(TraceUI::Shown) { true })
    root = TraceUI::Root.new(panel)
    trace = TraceUI::LayoutTrace.new
    root.layout(120_f32, 90_f32, trace: trace)
    entry = trace.entries.first
    timings = entry.bindings || fail "Missing bindings"
    timings.map(&.label).should eq(["Binding 1", "Binding 2"])
    timings.first.duration.should be >= 1.millisecond
    timings.sum(Time::Span.zero, &.duration).should be <= entry.sync
    timings.first.changed.should be_true
    entry.to_s.should_not contain("unpublished draft")
    root.layout(120_f32, 90_f32, trace: trace)
    next_timings = trace.entries.first.bindings || fail "Missing repeated timings"
    next_timings.first.changed.should be_false
    timings.first.changed.should be_true
    root.layout(120_f32, 90_f32)
    reads.should eq(3)
  ensure
    root.try(&.close)
  end

  it "attributes child work once and separates solve and paint from binding sync" do
    parent = TraceUI::Widgets.panel(TraceUI::Style.new)
    parent << Garnet::Name.new("menu")
    child = TraceUI::Widgets.panel(TraceUI::Style.new(layout: Garnet::Layout::Style.new(width: 40, height: 40)))
    child << Garnet::Name.new("meter")
    child << TraceUI::BeforeLayout.new { sleep 2.milliseconds }
    child << TraceUI::ContentPaint.new { |_canvas, _w, _h| sleep 2.milliseconds }
    parent << child
    root = TraceUI::Root.new(parent)
    trace = TraceUI::LayoutTrace.new
    start = Time.instant
    root.layout(120_f32, 90_f32, trace: trace)
    elapsed = Time.instant - start
    entries = trace.entries
    entries.size.should eq(2)
    meter = entries.find! { |entry| entry.node.name == "meter" }
    meter.sync.should be >= 1.millisecond
    meter.paint.should be >= 1.millisecond
    meter.picture.recorded?.should be_true
    entries.find! { |entry| entry.node.name == "menu" }.picture.empty?.should be_true
    entries.sum(Time::Span.zero, &.sync).should eq(trace.sync)
    entries.sum(Time::Span.zero, &.paint).should eq(trace.paint)
    (trace.sync + trace.paint + trace.solve).should be <= elapsed
  ensure
    root.try(&.close)
  end

  it "distinguishes reused and hidden pictures without changing earlier snapshots" do
    panel = TraceUI::Widgets.panel(TraceUI::Style.new(background: Garnet::Color::WHITE))
    panel << Garnet::Name.new("sign")
    root = TraceUI::Root.new(panel)
    trace = TraceUI::LayoutTrace.new
    root.layout(96_f32, 40_f32, trace: trace)
    original = trace.entries.first
    root.layout(96_f32, 40_f32, trace: trace)
    trace.entries.first.picture.cached?.should be_true
    panel << TraceUI::Style.new(visible: false)
    root.layout(96_f32, 40_f32, trace: trace)
    trace.entries.size.should eq(1)
    trace.entries.first.picture.hidden?.should be_true
    trace.paint.should eq(Time::Span.zero)
    panel << TraceUI::Style.new
    root.layout(96_f32, 40_f32)
    trace.entries.first.picture.hidden?.should be_true
    original.picture.recorded?.should be_true
  ensure
    root.try(&.close)
  end
end
