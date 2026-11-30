require "spec"
require "../src/garnet-ui"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

describe Garnet::UI::TextBuffer do
  it "accepts native text snapshots, selection and marked text" do
    buffer = Garnet::UI::TextBuffer.new("一二")
    buffer.native_edit("一", 3, 3, "ni")
    buffer.display.should eq("一ni")
    buffer.native_edit("一你", 6, 6, nil)
    buffer.text.should eq("一你")
    buffer.composition.should be_nil
    expect_raises(Garnet::UI::TextInputError) { buffer.native_edit("\n", 0, 0, nil) }
    buffer.text.should eq("一你")
  end

  it "edits multiple lines without splitting graphemes" do
    buffer = Garnet::UI::TextBuffer.new("a👩‍🚀\nxy", multiline: true)
    buffer.command(:home)
    buffer.cursor.should eq("a👩‍🚀\n".bytesize)
    buffer.command(:up)
    buffer.cursor.should eq(0)
    buffer.command(:end)
    buffer.cursor.should eq("a👩‍🚀".bytesize)
    buffer.command(:newline)
    buffer.text.should eq("a👩‍🚀\n\nxy")
    buffer.command(:undo)
    buffer.text.should eq("a👩‍🚀\nxy")
  end

  it "undoes a selected grapheme replacement and redoes it without replaying preedit" do
    buffer = Garnet::UI::TextBuffer.new("a👩‍🚀b")
    buffer.select(1, buffer.text.bytesize - 1)
    buffer.preedit("仮")
    buffer.commit("語")
    buffer.command(:undo)
    buffer.text.should eq("a👩‍🚀b")
    buffer.selection.should eq(1...(buffer.text.bytesize - 1))
    buffer.composition.should be_nil
    buffer.command(:redo)
    buffer.text.should eq("a語b")
    buffer.commit("!")
    buffer.command(:undo)
    buffer.commit("?")
    buffer.command(:redo)
    buffer.text.should eq("a語?b")
  end

  it "copies a grapheme selection and waits for a cut to be written before changing it" do
    buffer = Garnet::UI::TextBuffer.new("a👩‍🚀b")
    buffer.select(1, buffer.text.bytesize - 1)
    buffer.selected_text.should eq("👩‍🚀")
    expect_raises(IO::Error) { buffer.cut { raise IO::Error.new("Clipboard unavailable") } }
    buffer.text.should eq("a👩‍🚀b")
    buffer.cut { |text| text.should eq("👩‍🚀") }
    buffer.text.should eq("ab")
    buffer.command(:undo)
    buffer.text.should eq("a👩‍🚀b")
  end
end

it "measures and paints real shaped text, reflowing when its constraints change" do
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  label = Garnet::UI::Label.new("one two three four five", family, 16_f32)
  entity = Garnet::UI::Widgets.label(label)
  root = Garnet::UI::Widgets.panel
  root << entity
  ui = Garnet::UI::Root.new(root)
  wide = ui.layout(300_f32, 200_f32)
  narrow = ui.layout(70_f32, 200_f32)
  narrow.box(entity).height.should be > wide.box(entity).height
  wide.drawing.empty?.should be_false
  label.paragraph(70_f32).same?(label.paragraph(70_f32)).should be_true
  label.drawing(70_f32).same?(label.drawing(70_f32)).should be_true
  ui.close
end
