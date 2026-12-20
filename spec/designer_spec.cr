require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private alias Designer = Garnet::UI::Declarative
private alias DUI = Garnet::UI

private def design_context
  face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Designer::MountContext.new(Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)]))
end

private def design_doc(root)
  Designer::Document.from_json({schema: Designer::SCHEMA, root: root}.to_json)
end

describe Designer::Document do
  it "honors scroll visibility, enabled state and clipping" do
    doc = design_doc({type: "column", id: "hud", children: [
      {type: "scroll_view", id: "hidden", style: {visible: false, height: 24}, children: [{type: "button", id: "play", test_id: "play", text: "Play"}]},
      {type: "scroll_view", id: "off", style: {enabled: false, height: 24}},
    ]})
    node, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(node, 320_f32, 180_f32)
    driver.frame.elements.map(&.[1]).should eq(["hud", "off"])
    node.children.last[DUI::Style].enabled?.should be_false
    node.children.last[DUI::Style].clip?.should be_true
  ensure
    driver.try(&.root.close)
  end

  it "rejects misspelled style properties without losing extension data" do
    expect_raises(ArgumentError, /widht/) { design_doc({type: "row", id: "bar", style: {widht: 88}}) }
    design_doc({type: "row", id: "bar", style: {"x-custom" => 88}})
  end
end

describe "Authored controls" do
  it "edits typed game values and drives multiple dependents" do
    context = design_context
    music = true
    level = 0.8_f32
    name = "Koa"
    context.model.flags["music"] = DUI::ProcTarget(Bool).new(revision: -> { nil.as(UInt64?) }, read: -> { music }, write: ->(v : Bool) { music = v; nil })
    context.model.numbers["volume"] = DUI::ComputedTarget(Float32).new { level }
    context.values["name"] = DUI::ProcTarget(String).new(revision: -> { nil.as(UInt64?) }, read: -> { name }, write: ->(v : String) { name = v; nil })
    doc = design_doc({type: "column", id: "sound", children: [
      {type: "checkbox", id: "enable", text: "Music", bind: "music", test_id: "toggle", style: {height: 32}},
      {type: "progress", id: "meter", bind: "volume", style: {height: 20}},
      {type: "label", id: "level", text: "Volume", bind: "volume", format: "Gain {}", style: {height: 24}},
      {type: "slider", id: "gain", bind: "volume", bind_enabled: "music", style: {height: 28}},
      {type: "text_field", id: "name", bind: "name", style: {height: 28}},
    ]})
    node, _ = doc.instantiate(context)
    driver = DUI::TestDriver.new(node, 300_f32, 240_f32)
    node.children[1][DUI::Amount].value.should eq(0.8_f32)
    driver.click(test_id: "toggle")
    music.should be_false
    node.children[3][DUI::Style].enabled?.should be_false
    level = 0.4_f32
    field = node.children[4][DUI::Editable].field
    field.buffer.text.should eq("Koa")
    field.buffer.replace_all("Nerea")
    driver.refresh
    name.should eq("Nerea")
    node.children[1][DUI::Amount].value.should eq(0.4_f32)
    node.children[2][DUI::Caption].label.text.should eq("Gain 0.4")
  ensure
    driver.try(&.root.close)
  end

  it "keeps one thousand inventory items in recycled slots and routes their current index" do
    rows = Array.new(1000) { |i| "Item #{i}" }
    selected = ""
    ctx = DUI::Declarative::MountContext.new(design_context.fonts, on_action: ->(id : String) { selected = id; nil })
    ctx.model.lists["bag"] = DUI::ComputedTarget(Array(String)).new { rows }
    node, _ = design_doc({id: "items", type: "list", row_height: 24, bind: "bag", action: "equip", style: {height: 120}}).instantiate(ctx)
    driver = DUI::TestDriver.new(node, 320_f32, 120_f32)
    node.children.first.children.size.should be < 32
    driver.router.wheel(15_f32, 15_f32, 240_f32)
    driver.refresh
    driver.click(label: "Item 10")
    selected.should eq("equip:10")
    rows.reverse!
    driver.refresh
    driver.click(label: "Item 989")
    selected.should eq("equip:10")
  ensure
    driver.try(&.root.close)
  end

  it "resolves explicit focus paths and restores geometric navigation when a target disappears" do
    doc = design_doc({id: "hud", type: "row", children: [
      {id: "a", type: "button", text: "A", accessible_name: "Attack", initial_focus: true, focus: {right: "c"}},
      {id: "b", type: "button", text: "B"},
      {id: "c", type: "button", text: "C"},
    ]})
    node, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(node, 360_f32, 90_f32)
    driver.frame.find(label: "Attack").size.should eq(1)
    driver.router.focused_id.should eq("a")
    driver.key(:right)
    driver.router.focused_id.should eq("c")
    driver.router.focus_by_id("a").should be_true
    node.children.last << DUI::Shown.new(false)
    driver.refresh
    driver.key(:right)
    driver.router.focused_id.should eq("b")
  ensure
    driver.try(&.root.close)
  end

  it "validates command and target contracts" do
    context = Designer::MountContext.new(design_context.fonts, model: Designer::Model.new(strict: true))
    expect_raises(ArgumentError, /missing/) { design_doc({id: "meter", type: "progress", bind: "missing"}).instantiate(context) }
    expect_raises(ArgumentError, /attack/) { design_doc({id: "attack", type: "button", action: "attack"}).instantiate(context) }
    expect_raises(ArgumentError, /page/) { design_doc({id: "panes", type: "tabs", options: ["First"]}) }
  end
end

describe Designer::Templates do
  it "scopes instances, merges variants and overrides, replaces slots and applies size classes" do
    source = JSON.parse(<<-JSON)
      {
      "schema":"garnet-ui-v1",
      "styles":{"card":{"padding":8,"width":240}},
      "components":{"party":{"root":{"type":"column","id":"base","class":"card","children":[
        {"id":"lead","type":"button","text":"Leader","test_id":"leader","focus":{"down":"next"}},
        {"id":"next","type":"button","text":"Next"},{"id":"slot","type":"panel"}]},
        "variants":{"compact":{"base":{"style":{"padding":4}}}}}},
      "root":{"id":"screen","type":"row","children":[
        {"id":"koa","type":"instance","component":"party","variant":"compact","sizes":{"phone":{"width":"100%"}},
          "overrides":{"lead":{"text":"Koa"}},"slots":{"slot":[{"id":"job","type":"label","text":"Weaver"}]}},
        {"id":"nerea","type":"instance","component":"party"}]}}
      JSON
    before = source.to_json
    doc = Designer::Document.from_any(source, size_class: "phone")
    first, second = doc.root.children
    first.children.first.text.should eq("Koa")
    first.children.first.test_id.should eq("koa.leader")
    first.children.first.attributes["focus"]["down"].as_s.should eq("koa/next")
    first.children.last.children.first.id.should eq("koa/job")
    first.style.padding.should eq(4)
    first.style.width_percent.should eq(100)
    second.children.first.text.should eq("Leader")
    second.style.width.should eq(240)
    source.to_json.should eq(before)
    source["components"]["party"].as_h["root"] = source["root"]["children"][1]
    expect_raises(ArgumentError, /Recursive/) { Designer::Document.from_any(source) }
  end
end

describe Designer::Catalog do
  it "mounts a project control with declared fields" do
    Designer::Catalog.register("test_dial", ["ticks"]) do |spec, ctx|
      DUI::Widgets.slider(spec.number("ticks"), maximum: 12_f32, style: spec.style.to_ui_style(ctx.theme))
    end
    Designer::Catalog.lookup("test_dial").fields.should eq(["ticks"])
    node, scope = design_doc({id: "clock", type: "test_dial", ticks: 7}).instantiate(design_context)
    node[DUI::Amount].value.should eq(7)
  ensure
    scope.try(&.close)
  end

  it "builds sliced images, switch states and editable choices" do
    context = design_context
    texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(16, 16, Bytes.new(16 * 16 * 4, 255_u8)))
    context.textures["frame"] = Garnet::Graphics::TextureRegion.new(texture)
    doc = design_doc({id: "settings", type: "column", style: {padding_left: 8, min_width: "50%"}, children: [
      {id: "picture", type: "image", source: "frame", slice: 3, style: {height: 48}},
      {id: "sound", type: "switch", text: "Sound", states: {selected: {background: "#ff0000"}}, style: {height: 32}},
      {id: "device", type: "select", test_id: "display", options: ["Window", "Full"], style: {height: 32}},
      {id: "tabs", type: "tabs", options: ["A", "B"], children: [{id: "audio", type: "column"}, {id: "video", type: "panel"}]},
      {id: "radios", type: "radio_group", options: ["One", "Two"]},
    ]})
    node, _ = doc.instantiate(context)
    driver = DUI::TestDriver.new(node, 360_f32, 500_f32)
    node.children.first[DUI::BoxStyle].nine_patch.try(&.top).should eq(3)
    driver.click(label: "Sound")
    driver.router.move(0_f32, 0_f32)
    driver.click(test_id: "display")
    driver.refresh
    node.children[1][DUI::BoxStyle].fill.should eq(Garnet::Color.hex(0xff0000))
    driver.click(label: "Full")
    node.children[2][DUI::Choice].value.should eq(1)
    driver.click(label: "B")
    node.children[3][DUI::Choice].value.should eq(1)
  ensure
    driver.try(&.root.close)
  end
end

describe Designer::ScreenStack do
  it "routes pages, traps modal input and restores the triggering control on back" do
    doc = design_doc({type: "stack", id: "flow", children: [
      {type: "column", id: "pause", children: [{type: "button", id: "options", navigate: "settings", text: "Settings"}]},
      {type: "column", id: "settings", children: [{type: "button", id: "save", navigate: "confirm", text: "Save"}]},
      {type: "column", id: "confirm", modal: true, style: {width: 200, height: 90}, children: [{type: "button", id: "cancel", navigate: "back", text: "Cancel"}]},
    ]})
    node, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(node, 360_f32, 240_f32)
    stack = node[Designer::Navigation].stack
    driver.router.focused_id.should eq("options")
    driver.key(:enter)
    stack.current.should eq("settings")
    driver.router.focused_id.should eq("save")
    driver.key(:enter)
    stack.current.should eq("confirm")
    driver.router.focus_by_id("save").should be_false
    driver.router.focused_id.should eq("cancel")
    driver.key(:enter)
    driver.router.focused_id.should eq("save")
    driver.key(:escape)
    driver.router.focused_id.should eq("options")
    stack.back.should be_false
  ensure
    driver.try(&.root.close)
  end
end

describe "HUD bindings" do
  it "tracks changing maxima and selected highlights without replacing controls" do
    ctx = design_context
    maximum = 200_f32
    active = false
    ctx.model.numbers["hp"] = DUI::ComputedTarget(Float32).new { 50_f32 }
    ctx.model.numbers["max"] = DUI::ComputedTarget(Float32).new { maximum }
    ctx.model.flags["current"] = DUI::ComputedTarget(Bool).new { active }
    tree = design_doc({id: "hero", type: "panel", bind_selected: "current", states: {selected: {background: "#ff0000"}}, children: [
      {id: "hp", type: "progress", bind: "hp", bind_divisor: "max", style: {height: 8, foreground: "#00ff00"}},
    ]})
    node, _ = tree.instantiate(ctx)
    driver = DUI::TestDriver.new(node, 200_f32, 64_f32)
    gauge = node.children.first
    gauge[DUI::Amount].value.should eq(0.25_f32)
    gauge[DUI::Foreground].color.should eq(Garnet::Color.hex(0x00ff00))
    active = true
    maximum = 40_f32
    driver.refresh
    gauge[DUI::Amount].value.should eq(1_f32)
    node[DUI::BoxStyle].fill.should eq(Garnet::Color.hex(0xff0000))
    maximum = 0_f32
    active = false
    driver.refresh
    gauge[DUI::Amount].value.should eq(0_f32)
    node[DUI::BoxStyle].fill.should be_nil
  ensure
    driver.try(&.root.close)
  end

  it "swaps bound portraits, masks them, and falls back to the authored source" do
    ctx = design_context
    %w[a b].each do |id|
      texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(16, 16, Bytes.new(16 * 16 * 4, 255_u8)))
      ctx.textures[id] = Garnet::Graphics::TextureRegion.new(texture)
    end
    actor = "a"
    ctx.values["actor"] = DUI::ComputedTarget(String).new { actor }
    node, _ = design_doc({type: "image", id: "turn", source: "a", bind: "actor", mask: "diamond", style: {width: 40, height: 40, border: 1, border_color: "primary"}}).instantiate(ctx)
    driver = DUI::TestDriver.new(node, 64_f32, 64_f32)
    initial = node[DUI::ContentPaint].draw
    actor = "b"
    driver.refresh
    next_draw = node[DUI::ContentPaint].draw
    next_draw.should_not eq(initial)
    driver.refresh
    node[DUI::ContentPaint].draw.should eq(next_draw)
    actor = "unknown"
    driver.refresh
    node[DUI::ContentPaint].draw.should_not eq(next_draw)
    expect_raises(ArgumentError, /mask/) { design_doc({type: "image", id: "bad", source: "a", mask: "ovalish"}) }
    expect_raises(ArgumentError, /slice/) { design_doc({type: "image", id: "bad", source: "a", mask: "circle", slice: 3}) }
  ensure
    driver.try(&.root.close)
  end
end

describe "Authored decoration" do
  it "draws gradient shapes at the current layout size and rejects invalid paint" do
    %w[rectangle diamond circle triangle].each do |kind|
      node, scope = design_doc({id: "pip", type: "shape", shape: kind, gradient_end: "primary", style: {background: "#ffaa00", width: "50%", height: 12}}).instantiate(design_context)
      root = DUI::Root.new(node)
      root.layout(40_f32, 16_f32).drawing.should_not be_nil
      root.layout(80_f32, 24_f32).drawing.should_not be_nil
      root.close
      scope.close
    end
    expect_raises(ArgumentError, /color/) { design_doc({type: "shape", id: "bad", gradient_end: "missing"}) }
  end

  it "rejects missing source bindings when the model is strict" do
    ctx = Designer::MountContext.new(design_context.fonts, model: Designer::Model.new(strict: true))
    ctx.model.numbers["now"] = DUI::ComputedTarget(Float32).new { 12_f32 }
    expect_raises(ArgumentError, /missing/) { design_doc({type: "progress", id: "hp", bind: "now", bind_divisor: "missing"}).instantiate(ctx) }
    expect_raises(ArgumentError, /unknown/) { design_doc({type: "panel", id: "row", bind_selected: "unknown"}).instantiate(ctx) }
  end
end

private def card_inputs
  JSON.parse(<<-JSON)
    {"schema":"garnet-ui-v1","components":{
      "badge":{"root":{"id":"tag","type":"label","text":"Member"},
        "inputs":{"caption":{"type":"string","targets":[{"id":"tag","field":"text"}]}}},
      "card":{"root":{"id":"base","type":"column","children":[
        {"id":"tag","type":"instance","component":"badge"},
        {"id":"hp","type":"progress","value":0.1},
        {"id":"active","type":"checkbox","checked":true}]},
        "inputs":{
          "member":{"type":"string","default":"koa","targets":[
            {"id":"base","field":"bind_visible","format":"{}.present"},
            {"id":"hp","field":"bind","format":"{}.hp"},
            {"id":"tag","field":"props.caption"}]},
          "fraction":{"type":"number","targets":[{"id":"hp","field":"value"}]},
          "enabled":{"type":"boolean","targets":[{"id":"active","field":"checked"}]}
        },
        "variants":{"full":{"hp":{"value":1}}}
      }},
    "root":{"id":"party","type":"row","children":[
      {"id":"a","type":"instance","component":"card","variant":"full",
        "props":{"member":"nerea","fraction":0.4,"enabled":false}},
      {"id":"b","type":"instance","component":"card","overrides":{"hp":{"bind":"custom"}}}
    ]}}
    JSON
end

describe "Component inputs" do
  it "fans out one value, forwards nested props and keeps source and sibling defaults intact" do
    data = card_inputs
    original = data.to_json
    a, b = Designer::Document.from_any(data).root.children
    a.attributes["bind_visible"].as_s.should eq("nerea.present")
    a.children.first.text.should eq("nerea")
    a.children[1].bind.should eq("nerea.hp")
    a.children[1].value.should eq(0.4_f32)
    a.children.last.flag?("checked").should be_false
    b.children.first.text.should eq("koa")
    b.children[1].bind.should eq("custom")
    b.children[1].value.should eq(0.1_f32)
    b.children.last.flag?("checked").should be_true
    a.attributes.has_key?("props").should be_false
    data.to_json.should eq(original)
  end

  it "merges style inputs and formats numeric values without erasing existing paint" do
    data = card_inputs
    inputs = data["components"]["card"]["inputs"]
    inputs["fraction"]["targets"].as_a << JSON.parse(%({"id":"hp","field":"style.opacity"}))
    inputs["fraction"]["targets"].as_a << JSON.parse(%({"id":"hp","field":"tooltip","format":"Level {}"}))
    bar = data["components"]["card"]["root"]["children"][1]
    bar.as_h["style"] = JSON.parse(%({"radius":5}))
    a, b = Designer::Document.from_any(data).root.children
    a.children[1].attributes["style"]["opacity"].as_f.should eq(0.4)
    a.children[1].attributes["style"]["radius"].as_i.should eq(5)
    a.children[1].attributes["tooltip"].as_s.should eq("Level 0.4")
    b.children[1].attributes["style"]["opacity"]?.should be_nil
    inputs["fraction"].as_h["default"] = JSON::Any.new("bad")
    expect_raises(ArgumentError, /fraction/) { Designer::Document.from_any(data) }
  end

  it "rejects invalid values, unknown inputs, duplicate targets and structural edits" do
    {"member" => "0", "fraction" => "\"0.1\"", "enabled" => "1", "typo" => "false"}.each do |key, value|
      data = card_inputs
      data["root"]["children"][0]["props"].as_h[key] = JSON.parse(value)
      expect_raises(ArgumentError, /#{key}/) { Designer::Document.from_any(data) }
    end
    %w[id children style text props.unknown].each do |field|
      data = card_inputs
      data["components"]["card"]["inputs"]["member"]["targets"][2].as_h["field"] = JSON::Any.new(field)
      expect_raises(ArgumentError, /#{field}/) { Designer::Document.from_any(data) }
    end
    data = card_inputs
    targets = data["components"]["card"]["inputs"]["member"]["targets"].as_a
    targets << targets.first
    expect_raises(ArgumentError, /Duplicate/) { Designer::Document.from_any(data) }
  end
end

describe "Named UI models" do
  it "reports every broken field and command after expanding component inputs" do
    Designer::ModelSchema.register("spec.battle", {"hp" => "number", "active" => "boolean"}, ["Strike"])
    doc = Designer::Document.from_json(<<-JSON)
      {"schema":"garnet-ui-v1","model":"spec.battle","components":{"member":{"root":{
        "type":"column","id":"base","children":[
        {"type":"progress","id":"bar","bind":"hpp","bind_divisor":"active"},
        {"type":"button","id":"hit","bind_enabled":"hp","action":"Stirke"}]}}},
       "root":{"id":"card","type":"instance","component":"member"}}
      JSON
    issues = doc.binding_issues
    issues.map(&.[0]).sort!.should eq(%w[card/bar card/bar card/hit card/hit])
    %w[hpp active hp Stirke].each { |key| issues.any?(&.[1].includes?(key)).should be_true }
    expect_raises(ArgumentError, /card\/bar/) { doc.instantiate(design_context) }
  end

  it "checks game targets even when the screen references a declared name" do
    Designer::ModelSchema.register("spec.stats", {"hp" => "number"})
    doc = Designer::Document.from_json(%({"schema":"garnet-ui-v1","model":"spec.stats","root":{"id":"amount","type":"label","bind":"hp"}}))
    doc.binding_issues.should be_empty
    ctx = design_context
    expect_raises(ArgumentError, /hp/) { doc.instantiate(ctx) }
    ctx.model.numbers["hp"] = DUI::ComputedTarget(Float32).new { 3_f32 }
    root, scope = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 360_f32, 90_f32)
    root[DUI::Caption].label.text.should eq("3.0")
  ensure
    driver.try(&.root.close)
    scope.try(&.close)
  end

  it "reports ignored binding properties and commands even when names exist" do
    Designer::ModelSchema.register("spec.unsupported", {"hp" => "number", "name" => "text"}, ["Strike"])
    doc = Designer::Document.from_json(<<-JSON)
      {"schema":"garnet-ui-v1","model":"spec.unsupported","root":{"id":"root","type":"column","children":[
        {"id":"box","type":"panel","bind":"name","action":"Strike"},
        {"id":"caption","type":"label","bind_visble":"name"},
        {"id":"bar","type":"progress","bind_divisor":"hp"}]}}
      JSON
    doc.binding_issues.map(&.[0]).sort!.should eq(%w[bar box box caption])
  end

  it "rejects unknown contracts and invalid scenario values" do
    doc = Designer::Document.from_json(%({"schema":"garnet-ui-v1","model":"typo","root":{"id":"root","type":"panel"}}))
    expect_raises(ArgumentError, /typo/) { doc.instantiate(design_context) }
    expect_raises(ArgumentError, /health/) do
      Designer::ModelSchema.register("spec.invalid", {"health" => "number"}, scenarios: {"Damaged" => {"health" => "many"}})
    end
    Designer::ModelSchema.find("spec.invalid").should be_nil
  end
end
