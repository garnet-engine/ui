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

  STEP = 0.1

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

  # A UI tree in a world running the UI systems, with the standard look.
  def self.setup(root : Garnet::Entity, sheet = AttentionUI::StyleSheet.dark) : {Garnet::World, AttentionUI::Root}
    root << AttentionUI::Styles.new(sheet)
    world = Garnet::World.new
    world.adopt(root)
    view = AttentionUI::Root.new(root)
    world.add_plugin(AttentionUI::Systems.new(view))
    {world, view}
  end

  # One frame: the systems, then layout, as `UI::Plugin` runs them.
  def self.frame(world : Garnet::World, view : AttentionUI::Root, seconds = STEP) : AttentionUI::Frame
    world.frame(seconds)
    view.layout(200_f32, 100_f32)
  end
end

private alias S = AttentionSpec

describe AttentionUI::Attention do
  it "marks an element Changed when its fingerprint changed in view, and the stylesheet makes it glow" do
    root = AttentionUI::Widgets.panel
    row = S.sized(20_f32)
    row << Garnet::Name.new("node:rotor")
    row << AttentionUI::Fingerprint.of("Rotor")
    root << row
    world, view = S.setup(root)
    attention = view.attention

    2.times { S.frame(world, view).decorations.should be_nil }
    attention.seen("node:rotor").should eq("Rotor".hash)

    row << AttentionUI::Fingerprint.of("Main rotor") # renamed, by anyone
    S.frame(world, view)                             # layout sees it
    frame = S.frame(world, view)                     # attention marks it, the sheet styles it
    row[AttentionUI::Changed]?.should_not be_nil
    row[AttentionUI::Glow]?.try(&.fades_with).should eq(AttentionUI::Changed.name)
    frame.decorations.should_not be_nil
    view.needs_frame?.should be_true

    16.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil
    row[AttentionUI::Glow]?.should be_nil
    S.frame(world, view).decorations.should be_nil
    view.needs_frame?.should be_false
  ensure
    view.try &.close
  end

  it "marks an element that changed out of sight once it is shown again" do
    root = AttentionUI::Widgets.panel
    viewport = S.sized(20_f32, clip: true)
    filler = S.sized(30_f32, display: false)
    viewport << filler
    row = S.sized(30_f32)
    row << Garnet::Name.new("row:speed")
    row << AttentionUI::Fingerprint.of(1)
    viewport << row
    root << viewport
    world, view = S.setup(root)
    attention = view.attention

    2.times { S.frame(world, view) }
    attention.seen("row:speed").should eq(1.hash)
    S.show(filler, true) # scrolled out of view: clipped away
    S.frame(world, view)
    row << AttentionUI::Fingerprint.of(2)
    3.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil

    S.show(filler, false)
    2.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should_not be_nil

    attention.forget("row:")
    attention.seen("row:speed").should be_nil
  ensure
    view.try &.close
  end

  it "badges an element while what it watches changed out of sight" do
    root = AttentionUI::Widgets.panel
    revision = 0_u64
    tab = S.sized(20_f32)
    tab << AttentionUI::Badge.new("mode:code") { revision }
    area = S.sized(50_f32, display: false)
    area << Garnet::Name.new("mode:code")
    root << tab
    root << area
    world, view = S.setup(root)

    2.times { S.frame(world, view) }
    tab[AttentionUI::Badged]?.should be_nil
    revision = 1_u64
    S.frame(world, view)
    frame = S.frame(world, view)
    tab[AttentionUI::Badged]?.should_not be_nil
    tab[AttentionUI::Dot]?.should_not be_nil
    frame.decorations.should_not be_nil

    S.show(area, true)
    3.times { S.frame(world, view) }
    tab[AttentionUI::Badged]?.should be_nil
    tab[AttentionUI::Dot]?.should be_nil
  ensure
    view.try &.close
  end

  it "looks however the stylesheet says" do
    root = AttentionUI::Widgets.panel
    row = S.sized(20_f32)
    row << Garnet::Name.new("row")
    row << AttentionUI::Fingerprint.of(1)
    root << row
    red = Garnet::Color.new(1_f32, 0_f32, 0_f32, 1_f32)
    sheet = AttentionUI::StyleSheet.dark + AttentionUI.stylesheet do
      rule(":changed", &.glow(red, width: 4, tint: 0, fades_with: AttentionUI::Changed.name))
    end
    world, view = S.setup(root, sheet)
    view.attention.duration = 300.milliseconds

    2.times { S.frame(world, view) }
    row << AttentionUI::Fingerprint.of(2)
    2.times { S.frame(world, view) }
    row[AttentionUI::Glow]?.try { |glow| {glow.color, glow.width} }.should eq({red, 4_f32})
    3.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil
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
    world, view = S.setup(root)
    router = AttentionUI::Router.new
    watch = AttentionUI::DockLayout.panel_anchor(:console)

    router.present(S.frame(world, view))
    errors = 1
    router.present(S.frame(world, view))
    router.present(S.frame(world, view))
    view.attention.dot?(watch).should be_true
    tab = view.frame.try(&.accessibility.find { |node| node.role.tab? && node.label == "Console" }) || raise "No console tab"
    router.move(tab.bounds.x + 4, tab.bounds.y + 4)
    router.down
    router.up
    3.times { router.present(S.frame(world, view)) }
    view.attention.dot?(watch).should be_false
    expect_raises(ArgumentError) { dock.badge(:missing) { 0_u64 } }
  ensure
    view.try &.close
  end

  it "does not glow when Bind.apply changes (such as hover), and prefers explicit Fingerprint" do
    root = AttentionUI::Widgets.panel
    row = S.sized(20_f32)
    row << Garnet::Name.new("node:sidebar")
    row << AttentionUI::Fingerprint.of("Hero")
    hovered = false
    row << AttentionUI::Bind.apply(-> { hovered }) do |node, is_hovered|
      node << AttentionUI::BoxStyle.new(fill: is_hovered ? :background : nil)
    end
    root << row
    world, view = S.setup(root)

    2.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil

    # Hovering and unhovering must never trigger an attention glow.
    hovered = true
    3.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil

    hovered = false
    3.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil

    # An explicit Fingerprint change (external rename) still glows.
    row << AttentionUI::Fingerprint.of("Koa")
    2.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should_not be_nil
  ensure
    view.try &.close
  end

  it "ignores user-acknowledged changes but still glows on subsequent external changes" do
    root = AttentionUI::Widgets.panel
    row = S.sized(20_f32)
    row << Garnet::Name.new("node:hero")
    row << AttentionUI::Fingerprint.of("Hero")
    root << row
    world, view = S.setup(root)

    2.times { S.frame(world, view) }
    view.attention.acknowledge("node:hero")
    row << AttentionUI::Fingerprint.of("Koa")
    3.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should be_nil

    # Next external change glows as expected.
    row << AttentionUI::Fingerprint.of("Nerea")
    2.times { S.frame(world, view) }
    row[AttentionUI::Changed]?.should_not be_nil
  ensure
    view.try &.close
  end
end

describe AttentionUI::ValueBinding do
  it "pulls a game value into a control and writes the control's edits back, without echoes" do
    family = S.font
    root = AttentionUI::Widgets.panel
    label = AttentionUI::Widgets.label(AttentionUI::Label.new("10", family))
    root << label
    world, view = S.setup(root)
    player = world.spawn(S::Health.new(10))
    health = player.component_ref(S::Health)
    shown = [] of Int32
    editing = false
    binding = AttentionUI::ValueBinding(Int32).new(
      revision: -> { health.revision || 0_u64 },
      read: -> { health.get?.try(&.points) || 0 },
      show: ->(points : Int32) { shown << points; label << AttentionUI::Caption.new(AttentionUI::Label.new(points.to_s, family)); nil },
      write: ->(points : Int32) { health.set(S::Health.new(points)); nil },
      editing: -> { editing })
    label << AttentionUI::Bind.new(binding)
    label << Garnet::Name.new("field:player/health")
    S.frame(world, view)

    # The game changes the value: the next frame shows it, and then it glows.
    world.query(Garnet::Mut(S::Health)) { |_, mutable| mutable.value = S::Health.new(7) }
    S.frame(world, view).find(label: "7").should eq([label])
    shown.should eq([7])
    S.frame(world, view)
    label[AttentionUI::Changed]?.should_not be_nil

    # The control writes: the game has it, it isn't shown back, and it doesn't self-glow.
    16.times { S.frame(world, view) }
    label[AttentionUI::Changed]?.should be_nil
    binding.write(12)
    player[S::Health].points.should eq(12)
    3.times { S.frame(world, view) }
    shown.should eq([7])
    label[AttentionUI::Changed]?.should be_nil

    # While the user edits, the game's changes wait.
    editing = true
    player << S::Health.new(3)
    S.frame(world, view)
    shown.should eq([7])
    editing = false
    S.frame(world, view)
    shown.should eq([7, 3])

    expect_raises(AttentionUI::Error) do
      AttentionUI::ValueBinding(Int32).new(revision: -> { 0_u64 }, read: -> { 1 }, show: ->(_value : Int32) { nil }).write(2)
    end
  ensure
    view.try &.close
  end
end
