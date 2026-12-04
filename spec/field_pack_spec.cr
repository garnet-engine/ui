require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "../examples/field_pack/view"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

describe Garnet::Examples::FieldPack::View do
  it "filters a virtual inventory, pins the selected item and restores focus after settings" do
    font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
    family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
    view = Garnet::Examples::FieldPack::View.new(family)
    driver = Garnet::UI::TestDriver.new(view.entity, 900_f32, 560_f32)
    driver.frame.accessibility.count { |node| node.test_id.try(&.starts_with?("item-")) }.should be < 16
    driver.click(test_id: "search")
    driver.router.captures_keyboard?.should be_true
    driver.type("Tideglass Charm 0002").should be_true
    driver.frame.find(test_id: "item-2").size.should eq(1)
    driver.frame.find(test_id: "item-1").should be_empty
    driver.click(test_id: "item-2")
    driver.click(test_id: "pin")
    view.pinned.try(&.id).should eq(2)
    driver.click(test_id: "settings")
    driver.router.captures_keyboard?.should be_true
    driver.click(test_id: "traveler")
    driver.router.text_command(:select_all)
    driver.router.text_preedit("仮")
    view.traveler.buffer.text.should eq("Avery")
    driver.type("Marin")
    driver.escape.should be_true
    driver.refresh.accessibility.find(&.test_id.==("settings")).try(&.focused).should be_true
    view.traveler.buffer.text.should eq("Marin")
    view.pinned.try(&.id).should eq(2)
  ensure
    driver.try &.close
  end
end
