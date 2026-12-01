require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias AttentionUI = Garnet::UI
alias AttentionLayout = Garnet::Layout

private def attention_font : Garnet::Text::FontFamily
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

private def sized(height : Float32, *, clip = false, display = true) : Garnet::Entity
  layout = AttentionLayout::Style.new(height: AttentionLayout::Length.points(height), shrink: 0_f32)
  AttentionUI::Widgets.panel(AttentionUI::Style.new(layout: display ? layout : layout.with_display(false), clip: clip))
end

private def overlaid?(frame : AttentionUI::Frame) : Bool
  overlay = frame.attention
  return false unless overlay
  frame.drawing.last.as(Garnet::Graphics::PictureOp).content.same?(overlay)
end

describe AttentionUI::Attention do
  it "makes a changed element glow when it is next visible, then fades" do
    root = AttentionUI::Widgets.panel
    hidden = sized(20_f32, display: false)
    hidden << AttentionUI::ElementId.new("field:rotor/speed")
    root << hidden
    view = AttentionUI::Root.new(root)
    attention = view.attention

    attention.reveal("field:rotor/speed")
    overlaid?(view.layout(200_f32, 100_f32)).should be_false
    attention.pending?("field:rotor/speed").should be_true
    view.needs_frame?.should be_false

    hidden << hidden[AttentionUI::Style].with_display(true)
    overlaid?(view.layout(200_f32, 100_f32)).should be_true
    attention.pending?("field:rotor/speed").should be_false
    attention.glowing?("field:rotor/speed").should be_true
    view.needs_frame?.should be_true

    view.advance(AttentionUI::Attention::GLOW / 2)
    attention.glowing?("field:rotor/speed").should be_true
    view.advance(AttentionUI::Attention::GLOW)
    attention.glowing?("field:rotor/speed").should be_false
    view.needs_frame?.should be_false
    overlaid?(view.layout(200_f32, 100_f32)).should be_false
  ensure
    view.try &.close
  end

  it "waits while an element is scrolled or clipped out of sight, and lets old requests lapse" do
    root = AttentionUI::Widgets.panel
    viewport = sized(20_f32, clip: true)
    viewport << sized(30_f32)
    below = sized(30_f32)
    below << AttentionUI::ElementId.new("row:below")
    viewport << below
    root << viewport
    view = AttentionUI::Root.new(root)
    attention = view.attention

    attention.reveal("row:below")
    attention.reveal("row:missing", expires_in: 1.second)
    view.layout(200_f32, 100_f32)
    attention.pending.sort.should eq(["row:below", "row:missing"])
    view.advance(2.seconds)
    attention.pending.should eq(["row:below"])
    expect_raises(ArgumentError) { attention.reveal("row:now", expires_in: Time::Span.zero) }
  ensure
    view.try &.close
  end

  it "keeps a dot on an element until what it stands for is shown" do
    root = AttentionUI::Widgets.panel
    tab = sized(20_f32)
    tab << AttentionUI::ElementId.new("mode-tab:code")
    view_area = sized(50_f32, display: false)
    view_area << AttentionUI::ElementId.new("mode:code")
    root << tab
    root << view_area
    view = AttentionUI::Root.new(root)
    attention = view.attention

    attention.notify("mode-tab:code", until: "mode:code")
    overlaid?(view.layout(200_f32, 100_f32)).should be_true
    attention.notified?("mode-tab:code").should be_true

    view_area << view_area[AttentionUI::Style].with_display(true)
    view.layout(200_f32, 100_f32)
    attention.notified?("mode-tab:code").should be_false

    attention.notify("mode-tab:code")
    view.layout(200_f32, 100_f32)
    attention.notified?("mode-tab:code").should be_true
    attention.clear("mode-tab:code")
    overlaid?(view.layout(200_f32, 100_f32)).should be_false
  ensure
    view.try &.close
  end

  it "marks a dock tab until its panel is opened" do
    family = attention_font
    root = AttentionUI::Widgets.panel
    first = AttentionUI::Widgets.panel
    console = AttentionUI::Widgets.panel
    dock = AttentionUI::DockLayout.new([
      AttentionUI::DockPanel.new(:first, AttentionUI::Label.new("First", family), first),
      AttentionUI::DockPanel.new(:console, AttentionUI::Label.new("Console", family), console),
    ])
    root << dock.entity
    world = Garnet::World.new
    world.adopt(root)
    driver = AttentionUI::TestDriver.new(root, 240_f32, 150_f32)
    attention = driver.root.attention
    tab = AttentionUI::DockLayout.tab_anchor(:console)

    dock.request_attention(:console, attention)
    driver.refresh
    attention.notified?(tab).should be_true
    driver.click(role: :tab, label: "Console")
    attention.notified?(tab).should be_false

    dock.request_attention(:console, attention)
    driver.refresh
    attention.notified?(tab).should be_false
    expect_raises(ArgumentError) { dock.request_attention(:missing, attention) }
  ensure
    driver.try &.close
  end
end
