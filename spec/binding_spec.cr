require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias BindUI = Garnet::UI

private struct BindSettings < Garnet::Component
  getter? music : Bool
  getter volume : Float32

  def initialize(@music : Bool = true, @volume : Float32 = 0.5_f32)
  end
end

private def bind_family
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

private record BindItem, id : Int32, name : String

# A read-only target that counts how often it is read.
private class CountingTarget
  include BindUI::Target(Bool)
  getter reads = 0
  property? value = true
  property revision : UInt64? = 1_u64

  def read : Bool
    @reads += 1
    @value
  end
end

describe BindUI::Bind do
  it "round-trips a component field through a widget value in both directions" do
    world = Garnet::World.new
    player = world.spawn(BindSettings.new(music: true))
    widget = BindUI::Widgets.checkbox
    world.adopt(widget)
    widget << BindUI::Bind.value(BindUI::Checked, BindUI.field(player, BindSettings, music?))

    BindUI::BindingSystem.run(world)
    widget[BindUI::Checked].checked?.should be_true

    player << player[BindSettings].copy_with(music: false)
    BindUI::BindingSystem.run(world)
    widget[BindUI::Checked].checked?.should be_false

    widget << BindUI::Checked.new(true)
    BindUI::BindingSystem.run(world)
    player[BindSettings].music?.should be_true
    player[BindSettings].volume.should eq(0.5_f32)
    widget[BindUI::Checked].checked?.should be_true

    # The write-back is taken as seen: the next sync does nothing.
    widget[BindUI::Bind].sync(widget).should be_false
  end

  it "binds a slider's Amount to a Float32 field" do
    world = Garnet::World.new
    player = world.spawn(BindSettings.new(volume: 0.25_f32))
    slider = BindUI::Widgets.slider
    world.adopt(slider)
    slider << BindUI::Bind.value(BindUI::Amount, BindUI.field(player, BindSettings, volume))
    BindUI::BindingSystem.run(world)
    slider[BindUI::Amount].value.should eq(0.25_f32)

    slider[BindUI::RangeControl].set(slider, 0.75_f32)
    BindUI::BindingSystem.run(world)
    player[BindSettings].volume.should eq(0.75_f32)
    player[BindSettings].music?.should be_true
  end

  it "keeps the user's edit when the target and the widget change in the same frame" do
    world = Garnet::World.new
    player = world.spawn(BindSettings.new(music: true))
    widget = BindUI::Widgets.switch
    world.adopt(widget)
    widget << BindUI::Bind.value(BindUI::Checked, BindUI.field(player, BindSettings, music?))
    BindUI::BindingSystem.run(world)

    player << player[BindSettings].copy_with(music: false, volume: 0.9_f32)
    widget << BindUI::Checked.new(false)
    widget << BindUI::Checked.new(true)
    BindUI::BindingSystem.run(world)

    player[BindSettings].music?.should be_true
    player[BindSettings].volume.should eq(0.9_f32)
    widget[BindUI::Checked].checked?.should be_true
  end

  it "reads nothing while neither the target nor the widget changes" do
    world = Garnet::World.new
    target = CountingTarget.new
    widget = BindUI::Widgets.checkbox
    world.adopt(widget)
    widget << BindUI::Bind.value(BindUI::Checked, target)
    computes = 0
    revision = 7_u64
    label = BindUI::Widgets.label(BindUI::Label.new("", bind_family))
    world.adopt(label)
    label << BindUI::Bind.text(-> { revision }) { computes += 1; "Score #{revision}" }

    BindUI::BindingSystem.run(world)
    target.reads.should eq(1)
    computes.should eq(1)
    label[BindUI::LabelText].value.should eq("Score 7")

    3.times { BindUI::BindingSystem.run(world) }
    target.reads.should eq(1)
    computes.should eq(1)
    widget[BindUI::Bind].sync(widget).should be_false

    target.value = false
    target.revision = 2_u64
    revision = 8_u64
    BindUI::BindingSystem.run(world)
    target.reads.should eq(2)
    computes.should eq(2)
    widget[BindUI::Checked].checked?.should be_false
    label[BindUI::LabelText].value.should eq("Score 8")
  end

  it "replaces an edit to a read-only target with the target's value" do
    world = Garnet::World.new
    target = CountingTarget.new
    widget = BindUI::Widgets.checkbox
    world.adopt(widget)
    widget << BindUI::Bind.value(BindUI::Checked, target)
    BindUI::BindingSystem.run(world)

    widget << BindUI::Checked.new(false)
    BindUI::BindingSystem.run(world)
    target.value?.should be_true
    widget[BindUI::Checked].checked?.should be_true
  end

  it "binds a nilable value, including nil, in both directions" do
    world = Garnet::World.new
    stored = nil.as(Int32?)
    stored_revision = 1_u64
    target = BindUI::ProcTarget(Int32?).new(
      revision: -> { stored_revision.as(UInt64?) },
      read: -> { stored },
      write: ->(value : Int32?) { stored = value; stored_revision += 1; nil })
    group = BindUI::Widgets.panel
    group << BindUI::Choice.new(1)
    world.adopt(group)
    group << BindUI::Bind.value(BindUI::Choice, target)

    BindUI::BindingSystem.run(world)
    group[BindUI::Choice].value.should be_nil

    group << BindUI::Choice.new(2)
    BindUI::BindingSystem.run(world)
    stored.should eq(2)

    group << BindUI::Choice.new(nil)
    BindUI::BindingSystem.run(world)
    stored.should be_nil
  end
end

describe BindUI::ListOf do
  it "reconciles children by key, keeping each key's entity across inserts, removals and reorders" do
    family = bind_family
    items = [BindItem.new(1, "Rope"), BindItem.new(2, "Lamp"), BindItem.new(3, "Map")]
    revision = 1_u64
    built = 0
    root = BindUI::Widgets.panel
    list = BindUI::Widgets.panel
    root << list
    view = BindUI::Root.new(root)
    rows = BindUI::ListOf.new(-> { items }, key: ->(item : BindItem) { item.id }, revision: -> { revision }) do |item, _|
      built += 1
      BindUI::Widgets.label(family, revision: -> { item.revision }) { item.value.name }
    end
    list << rows
    view.layout(100_f32, 100_f32)
    built.should eq(3)
    rope, lamp, map = list.children.to_a
    names = -> { list.children.map(&.[BindUI::LabelText].value) }
    names.call.should eq(["Rope", "Lamp", "Map"])

    # Unchanged revision: nothing is read or rebuilt.
    items = [] of BindItem
    view.layout(100_f32, 100_f32)
    list.children.size.should eq(3)

    items = [BindItem.new(1, "Rope"), BindItem.new(4, "Oar"), BindItem.new(2, "Lamp"), BindItem.new(3, "Map")]
    revision += 1
    view.layout(100_f32, 100_f32)
    built.should eq(4)
    list.children[0].same?(rope).should be_true
    list.children[2].same?(lamp).should be_true
    list.children[3].same?(map).should be_true
    oar = list.children[1]

    items = [BindItem.new(1, "Rope"), BindItem.new(4, "Oar"), BindItem.new(3, "Map")]
    revision += 1
    view.layout(100_f32, 100_f32)
    lamp.dead?.should be_true
    list.children.to_a.should eq([rope, oar, map])

    items = [BindItem.new(3, "Sea chart"), BindItem.new(1, "Rope"), BindItem.new(4, "Oar")]
    revision += 1
    view.layout(100_f32, 100_f32)
    built.should eq(4)
    list.children.to_a.should eq([map, rope, oar])
    rows.entity?(3).should eq(map)
    names.call.should eq(["Sea chart", "Rope", "Oar"])
  ensure
    view.try &.close
  end

  it "rejects duplicate keys without spawning children" do
    root = BindUI::Widgets.panel
    view = BindUI::Root.new(root)
    root << BindUI::ListOf.new(-> { [1, 1] }, key: ->(value : Int32) { value }) { |_, _| BindUI::Widgets.panel }
    expect_raises(ArgumentError, "distinct keys") { view.layout(10_f32, 10_f32) }
    root.children.should be_empty
  ensure
    view.try &.close
  end
end
