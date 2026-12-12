require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias ContainerUI = Garnet::UI
alias ContainerLayout = Garnet::Layout

describe "UI containers" do
  it "recycles variable-height rows using their measured offsets" do
    root = ContainerUI::Widgets.panel
    indices = [] of Garnet::Entity
    list = ContainerUI::Widgets.virtual_list([10_f32, 30_f32, 20_f32, 40_f32, 50_f32], 30_f32) do |index|
      indices << index
      ContainerUI::Widgets.panel
    end
    root << list
    driver = ContainerUI::TestDriver.new(root, 120_f32, 45_f32)
    nodes = list.children.to_a
    driver.router.wheel(20_f32, 20_f32, 49_f32).should eq(49_f32)
    driver.refresh
    indices.first[ContainerUI::RowIndex].value.should eq(2)
    list.children.to_a.should eq(nodes)
    list.children[1][ContainerUI::Style].layout.height.should eq(ContainerLayout::Length.points(20_f32))
  ensure
    driver.try &.close
  end

  it "recycles visible slots while scrolling across a large list" do
    root = ContainerUI::Widgets.panel
    indices = [] of Garnet::Entity
    list = ContainerUI::Widgets.virtual_list(5000, 20_f32, 50_f32) do |index|
      indices << index
      ContainerUI::Widgets.panel
    end
    root << list
    driver = ContainerUI::TestDriver.new(root, 120_f32, 60_f32)
    indices.size.should eq(4)
    initial = list.children.to_a
    driver.router.wheel(20_f32, 20_f32, 2000_f32).should eq(2000_f32)
    driver.refresh
    indices.map(&.[ContainerUI::RowIndex].value).should eq([100, 101, 102, 103])
    list.children.to_a.should eq(initial)
  ensure
    driver.try &.close
  end

  it "follows a changing row count and fills its container with slots" do
    root = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32)))
    rows = (0...10).to_a
    list = ContainerUI::Widgets.virtual_list(-> { rows.size }, 20_f32, initial: 2) do |_slot|
      ContainerUI::Widgets.panel
    end
    root << list
    driver = ContainerUI::TestDriver.new(root, 120_f32, 100_f32)
    driver.refresh
    slots = list[ContainerUI::LiveRows].slots
    # 100 high at 20 a row: five rows and one partly scrolled in.
    slots.size.should eq(6)
    slots.map(&.[ContainerUI::RowIndex].value).should eq([0, 1, 2, 3, 4, 5])
    driver.router.wheel(20_f32, 20_f32, 70_f32).should eq(70_f32)
    driver.refresh
    slots.map(&.[ContainerUI::RowIndex].value).should eq([3, 4, 5, 6, 7, 8])
    rows = (0...4).to_a
    driver.refresh
    driver.refresh
    shown = slots.select(&.[ContainerUI::Style].layout.display?)
    shown.map(&.[ContainerUI::RowIndex].value).should eq([0, 1, 2, 3])
    list[ContainerUI::LiveRows].slots.size.should eq(6)
  ensure
    driver.try &.close
  end

  it "builds virtual list slots with the spawn builder" do
    face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    family = Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)])
    names = %w[ash birch cedar]
    root = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32)))
    list = nil.as(Garnet::Entity?)
    ContainerUI.build(root, family) do |gui|
      list = gui.virtual_list(-> { names.size }, 18, test_id: "trees") do |slot, inner|
        inner.label(revision: -> { slot[ContainerUI::RowIndex].value.to_u64! }) do
          names[slot[ContainerUI::RowIndex].value]? || ""
        end
      end
    end
    driver = ContainerUI::TestDriver.new(root, 120_f32, 60_f32)
    frame = driver.refresh
    frame.find(test_id: "trees").size.should eq(1)
    %w[ash birch cedar].each { |name| frame.find(label: name).size.should eq(1) }
  ensure
    driver.try &.close
  end

  it "resizes a split through the captured divider" do
    root = ContainerUI::Widgets.panel
    first = ContainerUI::Widgets.panel
    second = ContainerUI::Widgets.panel
    split = ContainerUI::Widgets.split_pane(first, second, 0.5_f32, layout: ContainerLayout::Style.new(grow: 1_f32))
    root << split
    driver = ContainerUI::TestDriver.new(root, 200_f32, 70_f32)
    driver.router.move(102_f32, 30_f32)
    driver.router.down
    driver.router.move(153_f32, 30_f32)
    split[ContainerUI::Amount].value.should be_close(0.755_f32, 0.001_f32)
    driver.router.up
    driver.refresh
    driver.frame.box(first).width.should eq(151_f32)
  ensure
    driver.try &.close
  end

  it "collapses a split side whose content is Collapsed, and applies a written ratio" do
    root = ContainerUI::Widgets.panel
    first = ContainerUI::Widgets.panel
    second = ContainerUI::Widgets.panel
    split = ContainerUI::Widgets.split_pane(first, second, 0.5_f32, collapsed_extent: 20_f32,
      layout: ContainerLayout::Style.new(grow: 1_f32))
    root << split
    driver = ContainerUI::TestDriver.new(root, 200_f32, 70_f32)
    driver.frame.box(first).width.should eq(100_f32)
    first << ContainerUI::Collapsed.new
    driver.refresh.box(first).width.should eq(20_f32)
    first.delete(ContainerUI::Collapsed)
    split << ContainerUI::Amount.new(0.25_f32)
    driver.refresh.box(first).width.should eq(50_f32)
  ensure
    driver.try &.close
  end

  it "prevents dragging a split divider narrower than its side's intrinsic content minimum" do
    root = ContainerUI::Widgets.panel
    first = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(padding: 10_f32, gap: 6_f32)))
    row = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(direction: :row, gap: 8_f32)))
    row << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 80_f32, height: 20_f32, shrink: 0_f32)))
    row << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 50_f32, height: 20_f32, shrink: 0_f32)))
    first << row
    second = ContainerUI::Widgets.panel
    # Minimum width of `first` = 10 + 80 + 8 + 50 + 10 = 158
    split = ContainerUI::Widgets.split_pane(first, second, 0.5_f32, layout: ContainerLayout::Style.new(grow: 1_f32))
    root << split
    driver = ContainerUI::TestDriver.new(root, 400_f32, 120_f32)
    driver.frame.box(first).width.should eq(200_f32)
    divider = driver.frame.accessibility.find!(&.role.separator?).bounds
    driver.router.move(divider.x + 2_f32, 40_f32)
    driver.router.down
    # Drag far left past content minimum (x = 40 -> 0.1 of 400)
    driver.router.move(40_f32, 40_f32)
    driver.refresh
    driver.frame.box(first).width.should be_close(158_f32, 0.5_f32)
    split[ContainerUI::Amount].value.should be_close(158_f32 / 400_f32, 0.002_f32)
    driver.router.up
  ensure
    driver.try &.close
  end

  it "allows shrinking narrower than contents when an explicit smaller min_width is configured" do
    root = ContainerUI::Widgets.panel
    first = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(min_width: 60_f32, padding: 10_f32)))
    first << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 140_f32, height: 20_f32, shrink: 0_f32)))
    second = ContainerUI::Widgets.panel
    split = ContainerUI::Widgets.split_pane(first, second, 0.5_f32, layout: ContainerLayout::Style.new(grow: 1_f32))
    root << split
    driver = ContainerUI::TestDriver.new(root, 400_f32, 120_f32)
    divider = driver.frame.accessibility.find!(&.role.separator?).bounds
    driver.router.move(divider.x + 2_f32, 40_f32)
    driver.router.down
    driver.router.move(20_f32, 40_f32)
    driver.refresh
    driver.frame.box(first).width.should be_close(60_f32, 0.5_f32)
    driver.router.up
  ensure
    driver.try &.close
  end

  it "prevents dragging a docked sidebar narrower than its target rows" do
    family = dock_test_font
    sidebar = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(
      grow: 1_f32, min_height: 0_f32, basis: 0_f32, padding: 10_f32, gap: 6_f32)))
    scroll = ContainerUI::Widgets.scroll_view(ContainerLayout::Style.new(grow: 1_f32, min_height: 0_f32, basis: 0_f32))
    row = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(direction: :row, gap: 8_f32, padding: 6_f32)))
    row << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 90_f32, height: 18_f32, shrink: 0_f32)))
    row << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 40_f32, height: 18_f32, shrink: 0_f32)))
    scroll << row
    sidebar << scroll
    # Minimum width = 10 + (6 + 90 + 8 + 40 + 6) + 10 = 170
    dock = ContainerUI::DockLayout.new([
      ContainerUI::DockPanel.new(:targets, ContainerUI::Label.new("Targets", family), sidebar),
      ContainerUI::DockPanel.new(:main, ContainerUI::Label.new("Overview", family), ContainerUI::Widgets.panel),
    ])
    dock.dock(:targets, :main, :left, ratio: 0.4_f32).should be_true
    driver = ContainerUI::TestDriver.new(dock.entity, 600_f32, 240_f32)
    driver.frame.box(sidebar).width.should be_close(240_f32, 0.5_f32)
    divider = driver.frame.accessibility.find!(&.role.separator?).bounds
    driver.router.move(divider.x + 2_f32, 120_f32)
    driver.router.down
    driver.router.move(30_f32, 120_f32)
    driver.refresh
    driver.frame.box(sidebar).width.should be_close(170_f32, 0.5_f32)
    driver.router.up
  ensure
    driver.try &.close
  end

  it "constrains default container minimum size by contents while allowing explicit smaller min_width" do
    root = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(direction: :row)))
    left = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, basis: 0_f32)))
    left << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 140_f32, height: 20_f32, shrink: 0_f32)))
    right = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, basis: 0_f32)))
    right << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 20_f32, height: 20_f32, shrink: 0_f32)))
    root << left
    root << right
    driver = ContainerUI::TestDriver.new(root, 160_f32, 60_f32)
    driver.frame.box(left).width.should be_close(140_f32, 0.5_f32)
    driver.frame.box(right).width.should be_close(20_f32, 0.5_f32)

    # Explicit smaller min_width overrides the default content minimum.
    left << ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, basis: 0_f32, min_width: 0_f32))
    driver.refresh
    driver.frame.box(left).width.should be_close(70_f32, 0.5_f32)
    driver.frame.box(right).width.should be_close(90_f32, 0.5_f32)
  ensure
    driver.try &.close
  end
end

it "docks a captured tab across groups and preserves its live content" do
  root = ContainerUI::Widgets.panel
  family = dock_test_font
  first = ContainerUI::Widgets.panel
  second = ContainerUI::Widgets.panel
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:first, ContainerUI::Label.new("First", family), first),
    ContainerUI::DockPanel.new(:second, ContainerUI::Label.new("Second", family), second),
  ])
  root << dock.entity
  world = Garnet::World.new
  world.adopt(root)
  driver = ContainerUI::TestDriver.new(root, 240_f32, 150_f32)
  tab = driver.frame.accessibility.find { |node| node.role.tab? && node.label == "Second" }.not_nil!
  driver.router.move(tab.bounds.x + 5, tab.bounds.y + 5)
  driver.router.down
  driver.router.move(225_f32, 85_f32)
  driver.refresh.find(role: :status, label: "Split right").size.should eq(1)
  driver.router.up
  driver.refresh
  dock.groups.should eq([[:first], [:second]])
  driver.frame.find(role: :status).should be_empty
  second.dead?.should be_false
  driver.frame.box(second).height.should be > 0
ensure
  driver.try &.close
end

it "stacks a dragged panel on another panel's label, even when that tab is inactive" do
  family = dock_test_font
  content = ContainerUI::Widgets.panel
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:scene, ContainerUI::Label.new("Scene", family), content),
    ContainerUI::DockPanel.new(:project, ContainerUI::Label.new("Project", family), ContainerUI::Widgets.panel),
    ContainerUI::DockPanel.new(:console, ContainerUI::Label.new("Console", family), ContainerUI::Widgets.panel, accepts_drop: false),
  ])
  dock.restore(ContainerUI::DockSplitState.new(
    ContainerUI::DockStackState.new([:scene], :scene),
    ContainerUI::DockStackState.new([:project, :console], :console), 0.45_f32))
  world = Garnet::World.new
  world.adopt(dock.entity)
  handle = content.handle
  driver = ContainerUI::TestDriver.new(dock.entity, 360_f32, 220_f32)
  scene = driver.frame.accessibility.find!(&.label.==("Scene")).bounds
  project = driver.frame.accessibility.find!(&.label.==("Project")).bounds
  console = driver.frame.accessibility.find!(&.label.==("Console")).bounds
  driver.router.move(scene.x + 5, scene.y + 5)
  driver.router.down
  driver.router.move(console.x + 5, console.y + 5)
  driver.refresh.find(role: :status).should be_empty
  driver.router.move(project.x + 5, project.y + 5)
  driver.refresh.find(role: :status, label: "Stack with Project").size.should eq(1)
  dock.groups.should eq([[:scene], [:project, :console]])
  driver.router.up
  driver.refresh.find(role: :status).should be_empty
  dock.groups.should eq([[:project, :console, :scene]])
  dock.snapshot.as(ContainerUI::DockStackState).active.should eq(:scene)
  world.resolve?(handle).should be(content)
ensure
  driver.try &.close
end

it "previews a split on the divider and clears the guide when the drag is canceled" do
  family = dock_test_font
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:scene, ContainerUI::Label.new("Scene", family), ContainerUI::Widgets.panel),
    ContainerUI::DockPanel.new(:game, ContainerUI::Label.new("Game", family), ContainerUI::Widgets.panel),
    ContainerUI::DockPanel.new(:inspector, ContainerUI::Label.new("Inspector", family), ContainerUI::Widgets.panel),
  ])
  dock.dock(:inspector, :scene, :right).should be_true
  driver = ContainerUI::TestDriver.new(dock.entity, 360_f32, 220_f32)
  start = driver.frame.accessibility.find!(&.label.==("Game")).bounds
  divider = driver.frame.accessibility.find!(&.role.separator?).bounds
  x, y = divider.x + divider.width * 0.75_f32, 120_f32
  driver.router.move(start.x + 5, start.y + 5)
  driver.router.down
  driver.router.move(x, y)
  guide = driver.refresh.accessibility.find { |node| node.role.status? && node.label == "Split left" }
  guide.should_not be_nil
  guide.not_nil!.bounds.x.should be >= divider.x + divider.width
  driver.router.move(-10_f32, y)
  driver.refresh.find(role: :status).should be_empty
  driver.router.move(x, y)
  driver.refresh.find(role: :status, label: "Split left").size.should eq(1)
  driver.escape.should be_true
  driver.frame.find(role: :status).should be_empty
  driver.router.up
  dock.groups.should eq([[:scene, :game], [:inspector]])

  driver.router.move(start.x + 5, start.y + 5)
  driver.router.down
  driver.router.move(x, y)
  driver.refresh.find(role: :status, label: "Split left").size.should eq(1)
  driver.router.up
  driver.refresh.find(role: :status).should be_empty
  dock.groups.should eq([[:scene], [:game], [:inspector]])
ensure
  driver.try &.close
end

it "hides and restores dock tabs via set_visible and switches away from a hidden active tab" do
  family = dock_test_font
  overview = ContainerUI::Widgets.panel
  heap = ContainerUI::Widgets.panel
  fibers = ContainerUI::Widgets.panel
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:overview, ContainerUI::Label.new("Overview", family), overview),
    ContainerUI::DockPanel.new(:heap, ContainerUI::Label.new("Heap", family), heap),
    ContainerUI::DockPanel.new(:fibers, ContainerUI::Label.new("Fibers", family), fibers),
  ])
  dock.select(:heap).should be_true
  driver = ContainerUI::TestDriver.new(dock.entity, 360_f32, 200_f32)
  driver.frame.find(role: :tab).size.should eq(3)

  dock.set_visible(:heap, false).should be_true
  dock.set_visible(:fibers, false).should be_true
  dock.visible?(:heap).should be_false
  dock.select(:heap).should be_false
  dock.active?(:overview).should be_true
  frame = driver.refresh
  frame.find(role: :tab).size.should eq(1)
  frame.find(role: :tab, label: "Overview").size.should eq(1)

  dock.set_visible(:heap, true).should be_true
  frame = driver.refresh
  frame.find(role: :tab).size.should eq(2)
  frame.find(role: :tab, label: "Heap").size.should eq(1)
ensure
  driver.try &.close
end

private def dock_test_font
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

it "round trips dock layout state and enforces panel drop and resize policies" do
  family = dock_test_font
  fixed = ContainerUI::DockPanel.new(:fixed, ContainerUI::Label.new("Fixed", family), ContainerUI::Widgets.panel,
    repositionable: false, resize_horizontal: false)
  flexible = ContainerUI::DockPanel.new(:flexible, ContainerUI::Label.new("Flexible", family), ContainerUI::Widgets.panel)
  dock = ContainerUI::DockLayout.new([fixed, flexible])
  dock.dock(:fixed, :flexible, :left).should be_false
  dock.dock(:flexible, :fixed, :right).should be_true
  snapshot = dock.snapshot.as(ContainerUI::DockSplitState)
  snapshot.ratio.should eq(0.5_f32)
  dock.dock(:flexible, :fixed).should be_true
  dock.groups.should eq([[:fixed, :flexible]])
  dock.restore(snapshot)
  dock.groups.should eq([[:fixed], [:flexible]])
  root = ContainerUI::Widgets.panel
  root << dock.entity
  driver = ContainerUI::TestDriver.new(root, 240_f32, 150_f32)
  driver.frame.find(role: :separator).should be_empty
ensure
  driver.try &.close
end

it "collapses a lower dock to its tabs and restores content and split proportion" do
  family = dock_test_font
  scene = ContainerUI::Widgets.panel
  console = ContainerUI::Widgets.panel
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:scene, ContainerUI::Label.new("Scene", family), scene),
    ContainerUI::DockPanel.new(:console, ContainerUI::Label.new("Console", family), console),
  ])
  dock.dock(:console, :scene, :bottom, ratio: 0.7_f32).should be_true
  driver = ContainerUI::TestDriver.new(dock.entity, 280_f32, 200_f32)
  height = driver.frame.box(scene).height
  dock.collapse(:console, true).should be_true
  driver.refresh
  driver.frame.box(scene).height.should be > height
  driver.frame.box(console).height.should eq(0_f32)
  snapshot = dock.snapshot.as(ContainerUI::DockSplitState)
  snapshot.second.as(ContainerUI::DockStackState).collapsed?.should be_true
  tab = driver.frame.find(label: "Console", role: :tab).first
  driver.router.activate(tab).should be_true
  driver.refresh
  driver.frame.box(scene).height.should eq(height)
  console.dead?.should be_false
ensure
  driver.try &.close
end

describe Garnet::UI::RequestFocus do
  it "focuses a requested element on the next present and drops the request" do
    face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    family = Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)])
    root = ContainerUI::Widgets.panel
    field = nil.as(Garnet::Entity?)
    hidden = nil.as(Garnet::Entity?)
    ContainerUI.build(root, family) do |gui|
      field = gui.text_field("name", test_id: "name")
      hidden = gui.text_field("later", display: false)
    end
    driver = ContainerUI::TestDriver.new(root, 200_f32, 100_f32)
    name = field.not_nil!
    name[ContainerUI::Interactive].state.focused?.should be_false
    name << ContainerUI::RequestFocus.new
    driver.refresh
    name[ContainerUI::Interactive].state.focused?.should be_true
    name[ContainerUI::RequestFocus]?.should be_nil
    # A request for an element that isn't shown waits until it is.
    later = hidden.not_nil!
    later << ContainerUI::RequestFocus.new
    driver.refresh
    later[ContainerUI::RequestFocus]?.should_not be_nil
    name[ContainerUI::Interactive].state.focused?.should be_true
  ensure
    driver.try &.close
  end
end
