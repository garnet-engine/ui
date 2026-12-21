require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private alias TypeUI = Garnet::UI
private alias TypeDoc = Garnet::UI::Declarative

private def type_family
  face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)])
end

describe "Declarative typography" do
  it "keeps project fonts, locale and line rules after bindings update, and exposes full accessible text" do
    family = type_family
    TypeDoc::FontLibrary.register("Test headings", family)
    spec = TypeDoc::Document.from_json({
      schema: "garnet-ui-v1", version: 1,
      root: {id: "name", type: "label", test_id: "name", bind: "name",
             style: {font_family: "Test headings", text_align: "center", text_direction: "rtl",
                     line_height: 36, max_lines: 1, text_wrap: "break_word"}},
    }.to_json)
    value = "Hi"
    target = TypeUI::ComputedTarget(String).new { value }.as(TypeUI::Target(String))
    entity, _ = spec.instantiate(TypeDoc::MountContext.new(type_family, locale: "fr", values: {"name" => target}))
    driver = TypeUI::TestDriver.new(entity, 120_f32, 90_f32)
    begin
      label = entity[TypeUI::Caption].label
      label.family.should be(family)
      label.truncated?(120_f32).should be_false
      value = "A really long ship name for the harbour master"
      driver.refresh
      label = entity[TypeUI::Caption].label
      label.family.should be(family)
      para = label.paragraph(120_f32)
      para.style.language.should eq("fr")
      para.style.base_direction.try(&.rtl?).should be_true
      para.style.align.center?.should be_true
      para.height.should be_close(36, 0.001)
      para.text.ends_with?("…").should be_true
      para.width.should be <= 120
      label.truncated?(120_f32).should be_true
      driver.frame.accessibility.any?(&.label.==(value)).should be_true
    ensure
      driver.close
    end
  end

  it "truncates rich runs at graphemes and never assigns the ellipsis to a hidden link" do
    doc = TypeDoc::Document.from_json({
      schema: "garnet-ui-v1", version: 1,
      root: {id: "port", type: "rich_text", markup: "<link=map><b>#{"e\u0301" * 30}</b></link> <link=next>Next</link>",
             style: {text_align: "end", max_lines: 1, line_height: 32}},
    }.to_json)
    entity, scope = doc.instantiate(TypeDoc::MountContext.new(type_family))
    begin
      label = entity[TypeUI::RichCaption].label
      para = label.paragraph(82_f32)
      para.lines.size.should eq(1)
      para.plain_text.should match(/^(e\x{301})+…$/)
      para.link_regions.map(&.first).uniq!.should eq(["map"])
      para.link_at(81_f32, 12_f32).should be_nil
      label.truncated?(82_f32).should be_true
      label.paragraph(900_f32).plain_text.should eq(label.plain_text)
      label.truncated?(900_f32).should be_false
    ensure
      scope.close
    end
  end

  it "rejects invalid line rules and unknown font sets before mounting" do
    [%({"line_height":0}), %({"text_align":"left"}), %({"text_direction":"up"}),
     %({"max_lines":1.5}), %({"max_lines":0}), %({"text_wrap":"bad"}), %({"font_family":"missing"})].each do |json|
      expect_raises(ArgumentError) { TypeDoc::StyleSpec.from_any(JSON.parse(json)) }
    end
  end
end

describe TypeUI::Typography do
  it "allows a constrained flex panel to shrink when text can wrap or truncate" do
    family = type_family
    text = "LONG_IDENTIFIER"
    natural = TypeUI::Label.new(text, family).min_word_width
    wrapped = TypeUI::Label.new(text, family, typography: TypeUI::Typography.new(break_words: true))
    wrapped.min_word_width.should be < natural
    limit = TypeUI::Typography.new(max_lines: 1)
    TypeUI::Label.new(text, family, typography: limit).min_word_width.should eq(0)
    TypeUI::RichLabel.markup(text, family, typography: limit).min_word_width.should eq(0)
  end

  it "preserves hard breaks, including blank lines, and hides the marker if it cannot fit" do
    label = TypeUI::Label.new("A\nB\nC", type_family, typography: TypeUI::Typography.new(max_lines: 2))
    label.paragraph(120_f32).text.should eq("A\nB…")
    label.paragraph(1_f32).text.should eq("")
    label.with_text("A\n\nC").paragraph(120_f32).text.should eq("A\n…")
  end
end

describe "Caption geometry" do
  it "accounts for the indicator and label gap within the available space" do
    TypeUI::Selected.new.indicator_width(100_f32, 40_f32).should eq(22)
    TypeUI::Selected.new(true).indicator_width(100_f32, 40_f32).should be_close(34.8, 0.01)
    TypeUI::Selected.new(true).indicator_width(100_f32, 0_f32).should eq(0)
  end

  it "keeps RTL links in the visible prefix and the ellipsis outside the link" do
    arabic = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::ARABIC))
    family = Garnet::Text::FontFamily.new(type_family.fonts + [arabic.as(Garnet::Text::Font)])
    label = TypeUI::RichLabel.markup("<link=port>سلام سلام سلام سلام</link>", family, 18,
      typography: TypeUI::Typography.new(direction: :rtl, max_lines: 1))
    para = label.paragraph(86_f32)
    para.lines.first.runs.first.span.text.should eq("…")
    para.link_at(85_f32, 8_f32).should eq("port")
    para.link_at(para.lines.first.x + 1, 8_f32).should be_nil
  end
end

describe "visible rich link points" do
  it "resolves a mixed-script link and a linked icon through actual padded pointer hits" do
    arabic = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::ARABIC))
    family = Garnet::Text::FontFamily.new(type_family.fonts + [arabic.as(Garnet::Text::Font)])
    fonts = Garnet::Text::RichFontSet.new(family, icons: {"star" => Garnet::Vector::Path.rect(0, 0, 16, 16)})
    label = TypeUI::RichLabel.markup("سلام <link=star><icon=star/></link> <link=port>Port Solis</link>", fonts, 19)
    actions = [] of String
    node = TypeUI::Widgets.rich_text(label, TypeUI::Style.new(Garnet::Layout::Style.new(padding: 18))) { |id| actions << id }
    driver = TypeUI::TestDriver.new(node, 240_f32, 120_f32)
    %w[port star].each do |key|
      point = driver.frame.rich_link_point(node, key) || fail("Missing #{key}")
      driver.pointer_click(*point)
    end
    actions.should eq(%w[port star])
    driver.frame.rich_link_point(node, "missing").should be_nil
  ensure
    driver.try(&.close)
  end

  it "uses the exposed part of a line when its center is clipped by a scroll view" do
    label = TypeUI::RichLabel.markup("<link=port>Port Solis</link>", type_family, 24)
    scroll = TypeUI::Widgets.scroll_view
    actions = [] of String
    style = TypeUI::Style.new(Garnet::Layout::Style.new(width: 180, height: 90, shrink: 0))
    node = TypeUI::Widgets.rich_text(label, style) { |id| actions << id }
    scroll << node
    driver = TypeUI::TestDriver.new(scroll, 180_f32, 40_f32)
    scroll[TypeUI::Scroll].position.offset = label.paragraph(180_f32).lines.first.height - 5
    point = driver.refresh.rich_link_point(node, "port") || fail("Missing exposed link")
    driver.pointer_click(*point)
    actions.should eq(["port"])
    scroll[TypeUI::Scroll].position.offset += 6
    driver.refresh.rich_link_point(node, "port").should be_nil
  ensure
    driver.try(&.close)
  end

  it "does not target links hidden by truncation or an overlapping button" do
    label = TypeUI::RichLabel.markup("<link=map>Map</link>\n<link=hidden>Hidden</link>", type_family, 18,
      typography: TypeUI::Typography.new(max_lines: 1))
    root = TypeUI::Widgets.panel(TypeUI::Style.new)
    node = TypeUI::Widgets.rich_text(label, TypeUI::Style.new(Garnet::Layout::Style.new(width: 180, height: 80))) { |_| fail("Unexpected activation") }
    root << node
    driver = TypeUI::TestDriver.new(root, 200_f32, 100_f32)
    driver.frame.rich_link_point(node, "map").should_not be_nil
    driver.frame.rich_link_point(node, "hidden").should be_nil
    root << TypeUI::Widgets.button(style: TypeUI::Style.new(Garnet::Layout::Style.new(width: 180, height: 80).as_absolute))
    driver.refresh.rich_link_point(node, "map").should be_nil
  ensure
    driver.try(&.close)
  end
end
