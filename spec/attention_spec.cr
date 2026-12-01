require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias AttentionUI = Garnet::UI
alias AttentionLayout = Garnet::Layout

module AttentionSpec
  struct Health < Garnet::Component
    getter points : Int32

    def initialize(@points : Int32)
    end
  end

  def self.font : Garnet::Text::FontFamily
    face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)])
  end

  def self.sized(height : Float32, *, clip = false, display = true) : Garnet::Entity
    layout = AttentionLayout::Style.new(height: AttentionLayout::Length.points(height), shrink: 0_f32)
    AttentionUI::Widgets.panel(AttentionUI::Style.new(layout: display ? layout : layout.with_display(false), clip: clip))
  end

  def self.show(entity : Garnet::Entity, shown : Bool) : Nil
    entity << entity[AttentionUI::Style].with_display(shown)
  end

  # Whether the frame's drawing ends with attention decorations.
  def self.overlaid?(frame : AttentionUI::Frame) : Bool
    overlay = frame.attention
    return false unless overlay
    frame.drawing.last.as(Garnet::Graphics::PictureOp).content.same?(overlay)
  end
end

private alias S = AttentionSpec

describe AttentionUI::Attention do
  it "glows an element whose fingerprint changed in view, but not on first sight" do
    root = AttentionUI::Widgets.panel
    row = S.sized(20_f32)
    row << AttentionUI::ElementId.new("node:rotor")
    row << AttentionUI::Fingerprint.of("Rotor")
    root << row
    view = AttentionUI::Root.new(root)
    attention = view.attention

    S.overlaid?(view.layout(200_f32, 100_f32)).should be_false
    attention.seen("node:rotor").should eq("Rotor".hash)

    row << AttentionUI::Fingerprint.of("Main rotor") # renamed, by anyone
    S.overlaid?(view.layout(200_f32, 100_f32)).should be_true
    attention.glowing?("node:rotor").should be_true
    view.needs_frame?.should be_true

    view.advance(AttentionUI::Attention::GLOW)
    attention.glowing?("node:rotor").should be_false
    view.needs_frame?.should be_false
    S.overlaid?(view.layout(200_f32, 100_f32)).should be_false
  ensure
    view.try &.close
  end

  it "glows an element that changed out of sight once it is shown again" do
    root = AttentionUI::Widgets.panel
    viewport = S.sized(20_f32, clip: true)
    filler = S.sized(30_f32)
    viewport << filler
    row = S.sized(30_f32)
    row << AttentionUI::ElementId.new("row:speed")
    row << AttentionUI::Fingerprint.of(1)
    viewport << row
    root << viewport
    view = AttentionUI::Root.new(root)
    attention = view.attention

    S.show(filler, false)
    view.layout(200_f32, 100_f32)
    attention.seen("row:speed").should eq(1.hash)
    S.show(filler, true) # scrolled out of view: clipped away
    view.layout(200_f32, 100_f32)
    row << AttentionUI::Fingerprint.of(2)
    view.layout(200_f32, 100_f32)
    attention.glowing?("row:speed").should be_false
    attention.seen("row:speed").should eq(1.hash)

    S.show(filler, false)
    view.layout(200_f32, 100_f32)
    attention.glowing?("row:speed").should be_true

    attention.forget("row:")
    attention.seen("row:speed").should be_nil
  ensure
    view.try &.close
  end

  it "keeps a badge's dot until its watched element is shown" do
    root = AttentionUI::Widgets.panel
    revision = 0_u64
    tab = S.sized(20_f32)
    tab << AttentionUI::Badge.new("mode:code") { revision }
    area = S.sized(50_f32, display: false)
    area << AttentionUI::ElementId.new("mode:code")
    root << tab
    root << area
    view = AttentionUI::Root.new(root)
    attention = view.attention

    view.layout(200_f32, 100_f32)
    attention.dot?("mode:code").should be_false
    revision = 1_u64
    S.overlaid?(view.layout(200_f32, 100_f32)).should be_true
    attention.dot?("mode:code").should be_true

    S.show(area, true)
    view.layout(200_f32, 100_f32)
    attention.dot?("mode:code").should be_false
    revision = 2_u64 # changed while shown: no dot
    view.layout(200_f32, 100_f32)
    attention.dot?("mode:code").should be_false
  ensure
    view.try &.close
  end

  it "badges a dock tab while its panel's content changed out of sight" do
    family = S.font
    root = AttentionUI::Widgets.panel
    first = AttentionUI::Widgets.panel
    console = AttentionUI::Widgets.panel
    dock = AttentionUI::DockLayout.new([
      AttentionUI::DockPanel.new(:first, AttentionUI::Label.new("First", family), first),
      AttentionUI::DockPanel.new(:console, AttentionUI::Label.new("Console", family), console),
    ])
    errors = 0
    dock.badge(:console) { errors.to_u64 }
    root << dock.entity
    world = Garnet::World.new
    world.adopt(root)
    driver = AttentionUI::TestDriver.new(root, 240_f32, 150_f32)
    attention = driver.root.attention
    watch = AttentionUI::DockLayout.panel_anchor(:console)

    errors = 1
    driver.refresh
    attention.dot?(watch).should be_true
    driver.click(role: :tab, label: "Console")
    attention.dot?(watch).should be_false
    expect_raises(ArgumentError) { dock.badge(:missing) { 0_u64 } }
  ensure
    driver.try &.close
  end
end

describe AttentionUI::ValueBinding do
  it "pulls a game value into a control and writes the control's edits back, without echoes" do
    world = Garnet::World.new
    player = world.spawn(S::Health.new(10))
    health = player.component_ref(S::Health)
    family = S.font
    root = AttentionUI::Widgets.panel
    label = AttentionUI::Widgets.label(AttentionUI::Label.new("10", family))
    shown = [] of Int32
    editing = false
    binding = AttentionUI::ValueBinding(Int32).new(
      revision: -> { health.revision || 0_u64 },
      read: -> { health.get?.try(&.points) || 0 },
      show: ->(points : Int32) { shown << points; label << AttentionUI::Caption.new(AttentionUI::Label.new(points.to_s, family)); nil },
      write: ->(points : Int32) { health.set(S::Health.new(points)); nil },
      editing: -> { editing })
    label << AttentionUI::Bound.new(binding)
    label << AttentionUI::ElementId.new("field:player/health")
    root << label
    view = AttentionUI::Root.new(root)
    view.layout(200_f32, 100_f32)

    # The game changes the value: the next layout shows it, and it glows.
    world.query(Garnet::Mut(S::Health)) { |_, mutable| mutable.value = S::Health.new(7) }
    frame = view.layout(200_f32, 100_f32)
    shown.should eq([7])
    frame.find(label: "7").should eq([label])
    view.attention.glowing?("field:player/health").should be_true

    # Nothing changed: nothing is read or shown.
    view.layout(200_f32, 100_f32)
    shown.should eq([7])

    # The control writes: the game has it, and it isn't shown back.
    binding.write(12)
    player[S::Health].points.should eq(12)
    view.layout(200_f32, 100_f32)
    shown.should eq([7])

    # While the user edits, the game's changes wait.
    editing = true
    player << S::Health.new(3)
    view.layout(200_f32, 100_f32)
    shown.should eq([7])
    editing = false
    view.layout(200_f32, 100_f32)
    shown.should eq([7, 3])

    expect_raises(AttentionUI::Error) do
      AttentionUI::ValueBinding(Int32).new(revision: -> { 0_u64 }, read: -> { 1 }, show: ->(_value : Int32) { nil }).write(2)
    end
  ensure
    view.try &.close
  end
end
