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

  it "reflows nested proportional panes when a sibling opens, resizes or closes" do
    fill = ContainerLayout::Style.new(grow: 1, basis: 0, min_width: 0, min_height: 0)
    app = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: fill))
    viewport = ContainerUI::Widgets.panel
    inspector = ContainerUI::Widgets.panel
    app << ContainerUI::Widgets.split_pane(viewport, inspector, 0.75_f32, layout: fill)
    sidebar = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: fill))
    sidebar << ContainerUI::Collapsed.new
    split = ContainerUI::Widgets.split_pane(app, sidebar, nil, priority: :first, extent: 384_f32,
      collapsed_extent: 0_f32, layout: fill)
    driver = ContainerUI::TestDriver.new(split, 1440, 900)
    driver.frame.box(viewport).width.should eq(1080_f32)
    sidebar.delete(ContainerUI::Collapsed)
    [384_f32, 430_f32, 290_f32].each do |extent|
      split << ContainerUI::SplitExtent.new(extent)
      frame = driver.refresh
      width = 1440 - extent - 6
      frame.box(app).width.should eq(width)
      frame.box(viewport).width.should be_close(width * 0.75, 0.1)
      frame.box(inspector).width.should be_close(width * 0.25 - 6, 0.1)
    end
    sidebar << ContainerUI::Collapsed.new
    driver.refresh.box(viewport).width.should eq(1080_f32)
  ensure
    driver.try &.close
  end

  it "honors the far pane's minimum immediately and restores its ratio on the first larger frame" do
    fill = ContainerLayout::Style.new(grow: 1, basis: 0, min_width: 0, min_height: 0)
    scene = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: fill))
    inspector = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: fill.with_min_width(248_f32)))
    split = ContainerUI::Widgets.split_pane(scene, inspector, 0.75_f32)
    driver = ContainerUI::TestDriver.new(split, 1440, 820)
    driver.frame.box(scene).width.should eq(1080_f32)
    small = driver.root.layout(710_f32, 820_f32)
    small.box(scene).width.should eq(456_f32)
    small.box(inspector).width.should eq(248_f32)
    large = driver.root.layout(1440_f32, 820_f32)
    large.box(scene).width.should eq(1080_f32)
    large.box(inspector).width.should eq(354_f32)
  ensure
    driver.try &.close
  end

  it "updates a vertical percentage after resizing the containing column" do
    fill = ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1, basis: 0, min_height: 0))
    first, second = ContainerUI::Widgets.panel(fill), ContainerUI::Widgets.panel(fill)
    split = ContainerUI::Widgets.split_pane(first, second, 0.64_f32, vertical: true)
    driver = ContainerUI::TestDriver.new(split, 800, 900)
    driver.frame.box(first).height.should be_close(576_f32, 0.1)
    smaller = driver.root.layout(800_f32, 500_f32)
    smaller.box(first).height.should be_close(320_f32, 0.1)
    smaller.box(second).height.should be_close(174_f32, 0.1)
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

it "tracks live dock edits and recognizes the same layout after restoring a snapshot" do
  family = dock_test_font
  dock = ContainerUI::DockLayout.new([:scene, :library, :tools].map do |id|
    ContainerUI::DockPanel.new(id, ContainerUI::Label.new(id.to_s, family), ContainerUI::Widgets.panel)
  end, collapsible_panels: [:tools])
  initial = dock.layout_signature
  dock.select(:library).should be_true
  dock.layout_signature.should_not eq(initial)
  dock.select(:scene)
  dock.layout_signature.should eq(initial)
  dock.dock(:tools, :scene, :right).should be_true
  split = dock.layout_signature
  split.should_not eq(initial)
  dock.collapse(:tools, true).should be_true
  dock.layout_signature.should_not eq(split)
  dock.collapse(:tools, false)
  dock.layout_signature.should eq(split)
  driver = ContainerUI::TestDriver.new(dock.entity, 480_f32, 280_f32)
  driver.frame.find(role: :separator).first[ContainerUI::SplitDivider].set(0.65_f32)
  resized = dock.layout_signature
  resized.should_not eq(split)
  saved = dock.snapshot
  dock.restore(saved)
  driver.refresh
  dock.layout_signature.should eq(resized)
ensure
  driver.try &.close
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

it "sizes non-priority split sides to Yoga minimum content width and prioritizes the viewport" do
  root = ContainerUI::Widgets.panel
  left = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(padding: 8_f32)))
  left << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 144_f32, height: 24_f32, shrink: 0_f32)))
  viewport = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32)))
  right = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(padding: 10_f32)))
  right << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 190_f32, height: 24_f32, shrink: 0_f32)))

  inner = ContainerUI::Widgets.split_pane(viewport, right, nil, priority: :first,
    layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32))
  outer = ContainerUI::Widgets.split_pane(left, inner, nil, priority: :second,
    layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32))
  root << outer

  driver = ContainerUI::TestDriver.new(root, 1000_f32, 400_f32)
  driver.frame.box(left).width.should eq(160_f32)
  driver.frame.box(right).width.should eq(210_f32)
  # 1000 - 160 (left) - 6 (divider) - 6 (divider) - 210 (right) = 618
  driver.frame.box(viewport).width.should eq(618_f32)

  # Widening the window sends 100% of the extra width to the priority viewport.
  wide = driver.root.layout(1600_f32, 400_f32)
  wide.box(left).width.should eq(160_f32)
  wide.box(right).width.should eq(210_f32)
  wide.box(viewport).width.should eq(1218_f32)

  # Dragging the divider wider stores a pixel SplitExtent that persists across resizes.
  driver.refresh
  driver.router.move(163_f32, 50_f32)
  driver.router.down
  driver.router.move(253_f32, 50_f32)
  driver.router.up
  driver.refresh
  outer[ContainerUI::Amount]?.should be_nil
  outer[ContainerUI::SplitExtent]?.should_not be_nil
  driver.frame.box(left).width.should be_close(250_f32, 2_f32)

  # Widening the window after dragging keeps the sidebar at its persisted pixel width
  # and sends all extra space to the priority viewport.
  wider = driver.root.layout(1600_f32, 400_f32)
  wider.box(left).width.should be_close(250_f32, 2_f32)
  wider.box(right).width.should eq(210_f32)
  wider.box(viewport).width.should be_close(1128_f32, 2_f32)

  # Dragging narrower than Yoga's content minimum clamps to the content width (no clipping),
  # and immediately dragging wider from the divider position responds with no dead zone.
  driver.refresh
  driver.router.move(253_f32, 50_f32)
  driver.router.down
  driver.router.move(80_f32, 50_f32)
  driver.router.up
  driver.refresh
  driver.frame.box(left).width.should eq(160_f32)

  driver.router.move(163_f32, 50_f32)
  driver.router.down
  driver.router.move(193_f32, 50_f32)
  driver.router.up
  driver.refresh
  driver.frame.box(left).width.should be_close(190_f32, 2_f32)
ensure
  driver.try &.close
end

it "persists vertical bottom-panel pixel height across resizes and collapse/expand" do
  family = dock_test_font
  scene = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32)))
  console = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, min_height: 0_f32, basis: 0_f32)))
  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:scene, ContainerUI::Label.new("Scene", family), scene),
    ContainerUI::DockPanel.new(:console, ContainerUI::Label.new("Console", family), console),
  ], underlined_tabs: true, collapsible_panels: [:console])
  dock.restore(ContainerUI::DockSplitState.new(
    ContainerUI::DockStackState.new([:scene], :scene),
    ContainerUI::DockStackState.new([:console], :console),
    vertical: true, priority: :first, extent: 180_f32,
  ))

  driver = ContainerUI::TestDriver.new(dock.entity, 600_f32, 600_f32)
  console_h = driver.frame.box(console).height
  scene_h = driver.frame.box(scene).height
  console_h.should be > 100_f32

  # Resizing the window taller sends 100% of the extra height to the priority scene pane.
  taller = driver.root.layout(600_f32, 900_f32)
  taller.box(console).height.should eq(console_h)
  taller.box(scene).height.should eq(scene_h + 300_f32)

  # Dragging the divider updates the bottom panel's pixel extent and survives snapshot/restore.
  driver.refresh
  divider = driver.frame.accessibility.find!(&.role.separator?).bounds
  driver.router.move(divider.x + 20_f32, divider.y + 3_f32)
  driver.router.down
  driver.router.move(divider.x + 20_f32, divider.y - 60_f32)
  driver.router.up
  driver.refresh
  snap = dock.snapshot.as(ContainerUI::DockSplitState)
  snap.extent.should_not be_nil
  snap.extent.not_nil!.should be_close(240_f32, 3_f32)
  resized_h = driver.frame.box(console).height
  resized_h.should be_close(console_h + 60_f32, 3_f32)

  # Collapsing and expanding preserves the resized pixel extent.
  dock.collapse(:console, true).should be_true
  driver.refresh
  driver.frame.box(console).height.should eq(0_f32)
  collapsed_snap = dock.snapshot.as(ContainerUI::DockSplitState)
  collapsed_snap.extent.not_nil!.should be_close(240_f32, 3_f32)
  collapsed_snap.second.as(ContainerUI::DockStackState).collapsed?.should be_true

  dock.restore(collapsed_snap)
  driver.refresh
  driver.frame.box(console).height.should eq(0_f32)
  dock.collapse(:console, false).should be_true
  driver.refresh
  driver.frame.box(console).height.should be_close(resized_h, 3_f32)
ensure
  driver.try &.close
end

it "caps overly wide auto-sized sidebars so the priority viewport is never starved" do
  root = ContainerUI::Widgets.panel
  viewport = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32)))
  wide_sidebar = ContainerUI::Widgets.panel
  wide_sidebar << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 900_f32, height: 24_f32, shrink: 0_f32)))
  split = ContainerUI::Widgets.split_pane(viewport, wide_sidebar, nil, priority: :first, auto_max: 0.4_f32,
    layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32))
  root << split

  driver = ContainerUI::TestDriver.new(root, 1000_f32, 400_f32)
  driver.frame.box(wide_sidebar).width.should eq(400_f32)
  driver.frame.box(viewport).width.should eq(594_f32)
ensure
  driver.try &.close
end

it "auto-sizes dock sidebars around a priority viewport and round trips priority state" do
  family = dock_test_font
  hierarchy = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32, padding: 8_f32)))
  hierarchy << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 150_f32, height: 24_f32, shrink: 0_f32)))
  scene = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32)))
  inspector = ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(grow: 1_f32, min_width: 0_f32, basis: 0_f32, padding: 8_f32)))
  inspector << ContainerUI::Widgets.panel(ContainerUI::Style.new(layout: ContainerLayout::Style.new(width: 220_f32, height: 24_f32, shrink: 0_f32)))

  dock = ContainerUI::DockLayout.new([
    ContainerUI::DockPanel.new(:hierarchy, ContainerUI::Label.new("Hierarchy", family), hierarchy),
    ContainerUI::DockPanel.new(:scene, ContainerUI::Label.new("Scene", family), scene),
    ContainerUI::DockPanel.new(:inspector, ContainerUI::Label.new("Inspector", family), inspector),
  ], underlined_tabs: true, collapsible_panels: [:hierarchy, :inspector], hide_collapsed_sidebars: true)

  left_stack = ContainerUI::DockStackState.new([:hierarchy], :hierarchy)
  center_stack = ContainerUI::DockStackState.new([:scene], :scene)
  right_stack = ContainerUI::DockStackState.new([:inspector], :inspector)
  dock.restore(ContainerUI::DockSplitState.new(
    left_stack,
    ContainerUI::DockSplitState.new(center_stack, right_stack, priority: :first),
    priority: :second,
  ))

  driver = ContainerUI::TestDriver.new(dock.entity, 1280_f32, 720_f32)
  driver.frame.box(hierarchy).width.should eq(166_f32)
  driver.frame.box(inspector).width.should eq(236_f32)
  driver.frame.box(scene).width.should eq(1280_f32 - 166_f32 - 236_f32 - 12_f32)
  toggle = ContainerUI::Widgets.sidebar_toggle(:right, "Agent", collapsed: false, test_id: "agent")
  toggle[ContainerUI::DockToggle]?.should_not be_nil
  toggle[ContainerUI::Semantics].label.should eq("Collapse Agent")
  actual = driver.frame.find(test_id: "toggle:inspector").first
  toggle[ContainerUI::Icon].path.should eq(actual[ContainerUI::Icon].path)
  open_icon = toggle[ContainerUI::Icon].path

  # Snapshot preserves priority and nil ratio when sidebars were not manually resized.
  snap = dock.snapshot.as(ContainerUI::DockSplitState)
  snap.priority.should eq(ContainerUI::SplitPriority::Second)
  snap.ratio.should be_nil
  inner_snap = snap.second.as(ContainerUI::DockSplitState)
  inner_snap.priority.should eq(ContainerUI::SplitPriority::First)
  inner_snap.ratio.should be_nil

  # Collapsing a sidebar gives its width to the viewport; expanding returns to Yoga auto-fit.
  dock.collapse(:inspector, true).should be_true
  driver.refresh
  driver.frame.box(scene).width.should eq(1280_f32 - 166_f32 - 6_f32)
  ContainerUI::Widgets.update_sidebar_toggle(toggle, :right, "Agent", collapsed: true, test_id: "agent")
  toggle[ContainerUI::Semantics].label.should eq("Expand Agent")
  toggle[ContainerUI::Semantics].test_id.should eq("agent")
  toggle[ContainerUI::Icon].path.should_not eq(open_icon)
  actual = driver.frame.find(test_id: "toggle:inspector").first
  toggle[ContainerUI::Icon].path.should eq(actual[ContainerUI::Icon].path)
  dock.collapse(:inspector, false).should be_true
  driver.refresh
  driver.frame.box(inspector).width.should eq(236_f32)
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
