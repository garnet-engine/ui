require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private alias BuildUI = Garnet::UI

private struct BuildSettings < Garnet::Component
  getter? music : Bool
  getter volume : Float32

  def initialize(@music : Bool = true, @volume : Float32 = 0.5_f32)
  end
end

private struct BuildDanger < Garnet::Component
end

private record BuildItem, id : Int32, name : String

private class BuildBag
  getter items = [] of BuildItem
  getter revision = 0_u64

  def items=(items : Array(BuildItem)) : Nil
    @items = items
    @revision += 1
  end
end

private def build_family
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

# A template: a plain method that takes the builder.
private def build_row(gui : BuildUI::Builder, item : BuildUI::ListItem(BuildItem)) : Garnet::Entity
  gui.row(gap: 4, test_id: "row:#{item.value.id}") do
    gui.label { item.value.name }
  end
end

private def caption(entity : Garnet::Entity) : String
  entity[BuildUI::Caption].label.text
end

describe BuildUI::Builder do
  it "spawns entities and components at once, nested as the blocks are" do
    family = build_family
    world = Garnet::World.new
    root = BuildUI::Widgets.panel
    world.adopt(root)
    worlds = [] of Garnet::World?

    returned = BuildUI.build(root, family, text_size: 16) do |gui|
      title = gui.label("Settings", size: 20, name: "title")
      # Entities exist (and are in the World) before the build ends.
      gui.parent.should be(root)
      worlds << title.world
      gui.row(gap: 6, padding: 8, align: :center) do
        gui.button("Save", BuildDanger.new, box: BuildUI::BoxStyle.new(fill: :accent), height: 30)
        gui.spacer
      end
    end

    returned.should be(root)
    worlds.should eq([world])
    title, row = root.children.to_a
    caption(title).should eq("Settings")
    title[BuildUI::Caption].label.size.should eq(20_f32)
    title[Garnet::Name].value.should eq("title")
    row_layout = row[BuildUI::Style].layout
    row_layout.direction.should eq(Garnet::Layout::Direction::Row)
    row_layout.align.should eq(Garnet::Layout::Align::Center)
    row_layout.gap.should eq(6_f32)
    row_layout.padding.should eq(8_f32)
    row.children.size.should eq(2)
    button = row.children.first
    caption(button).should eq("Save")
    button[BuildUI::Caption].label.size.should eq(16_f32)
    button[BuildDanger]?.should_not be_nil
    button[BuildUI::BoxStyle].fill.should eq(:accent)
    button[BuildUI::Style].layout.height.should eq(Garnet::Layout::Length.points(30))
    button[BuildUI::Interactive]?.should_not be_nil
  end

  it "binds value components to targets in both directions" do
    family = build_family
    world = Garnet::World.new
    player = world.spawn(BuildSettings.new(music: false, volume: 0.25_f32))
    root = BuildUI::Widgets.panel
    world.adopt(root)
    BuildUI.build(root, family) do |gui|
      gui.checkbox("Music", bind: BuildUI.field(player, BuildSettings, music?))
      gui.slider(bind: BuildUI.field(player, BuildSettings, volume))
    end
    music, volume = root.children.to_a

    BuildUI::BindingSystem.run(world)
    music[BuildUI::Checked].checked?.should be_false
    volume[BuildUI::Amount].value.should eq(0.25_f32)

    volume << BuildUI::Amount.new(0.75_f32)
    music << BuildUI::Checked.new(true)
    BuildUI::BindingSystem.run(world)
    player[BuildSettings].volume.should eq(0.75_f32)
    player[BuildSettings].music?.should be_true
  end

  it "keeps a list's children in step with its items through a template method" do
    family = build_family
    bag = BuildBag.new
    bag.items = [BuildItem.new(1, "Sword"), BuildItem.new(2, "Shield")]
    list = BuildUI.build(family) do |gui|
      gui.list_of(-> { bag.items }, key: ->(item : BuildItem) { item.id }, revision: -> { bag.revision }, gap: 2) do |item, builder|
        build_row(builder, item)
      end
    end
    driver = BuildUI::TestDriver.new(list, 200, 200)
    driver.refresh
    list.children.size.should eq(2)
    first = list.children.first
    caption(first.children.first).should eq("Sword")

    bag.items = [BuildItem.new(2, "Shield"), BuildItem.new(1, "Longsword")]
    driver.refresh
    list.children.size.should eq(2)
    list.children.last.should be(first)
    caption(first.children.first).should eq("Longsword")
    driver.close
  end

  it "spawns and despawns a shown branch" do
    family = build_family
    open = false
    panel = BuildUI.build(family) do |gui|
      gui.column do
        gui.show(-> { open }, &.label("Details"))
      end
    end
    driver = BuildUI::TestDriver.new(panel, 200, 200)
    branch = panel.children.first
    driver.refresh
    branch.children.should be_empty
    open = true
    driver.refresh
    caption(branch.children.first).should eq("Details")
    open = false
    driver.refresh
    branch.children.should be_empty
    driver.close
  end

  it "wires click handlers and finds elements by test id" do
    family = build_family
    clicks = 0
    panel = BuildUI.build(family) do |gui|
      gui.column(width: 200, height: 100) do
        gui.button("Go", test_id: "go", height: 30) { |_event| clicks += 1 }
      end
    end
    driver = BuildUI::TestDriver.new(panel, 200, 100)
    driver.click(test_id: "go")
    clicks.should eq(1)
    driver.close
  end

  it "refuses a template that builds more than one element" do
    expect_raises(ArgumentError, /exactly one element/) do
      BuildUI.build do |gui|
        gui.panel
        gui.panel
      end
    end
  end

  it "needs a font family for text" do
    expect_raises(ArgumentError, /no font family/) do
      BuildUI.build(&.label("Hi"))
    end
  end
end
