require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "../examples/radial_meter"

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
  it "keeps HUD pins physical across resizes, RTL and intrinsic toolbar wrapping" do
    root, _ = design_doc({id: "hud", type: "panel", style: {writing_direction: "rtl"}, children: [
      {id: "badge", type: "button", test_id: "badge", text: "Map",
       style: {absolute: true, width: 80, height: 44, pin_right: true, pin_bottom: true, x: 12, y: 8}},
      {id: "actions", type: "row", style: {width: "100%", wrap: true, gap: 8}, children: [
        {id: "use", type: "button", test_id: "use", text: "Use", style: {width: 100, height: 44}},
        {id: "save", type: "button", test_id: "save", text: "Save", style: {width: 100, height: 44}},
      ]},
    ]}).instantiate(design_context)
    driver = DUI::TestDriver.new(root, 320_f32, 180_f32)
    bounds = ->(frame : DUI::Frame, key : String) { frame.accessibility.find!(&.test_id.==(key)).bounds }
    wide = driver.frame
    bounds.call(wide, "badge").should eq(Garnet::Layout::Rect.new(228, 128, 80, 44))
    bounds.call(wide, "save").y.should eq(bounds.call(wide, "use").y)
    narrow = driver.root.layout(184_f32, 240_f32)
    bounds.call(narrow, "badge").should eq(Garnet::Layout::Rect.new(92, 188, 80, 44))
    bounds.call(narrow, "save").y.should eq(bounds.call(narrow, "use").y + 52)
    narrow.elements.find!(&.[1].==("actions"))[3].height.should eq(96)
  ensure
    driver.try(&.root.close)
  end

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
  it "attributes only applied style rules to expanded IDs without changing the result" do
    json = <<-JSON
      {"schema":"garnet-ui-v1","styles":{"tile":{"width":64}},
       "components":{"card":{"root":{"id":"base","type":"row","children":[
        {"id":"icon","type":"panel","class":"tile","sizes":{"desktop":{"width":90},"phone":{"width":40}}}]},
        "variants":{"compact":{"icon":{"style":{"width":56}}}}}},
       "root":{"id":"koa","type":"instance","component":"card","variant":"compact",
       "overrides":{"icon":{"style":{"width":48}}}}}
      JSON
    trace = Designer::StyleTrace.new
    doc = Designer::Document.from_json(json, size_class: "phone", style_trace: trace)
    doc.root.children.first.style.width.should eq(40)
    trace.entries.map { |entry| {entry.id, entry.kind, entry.name} }.should eq([
      {"koa/icon", "variant", "compact"}, {"koa/icon", "override", "icon"},
      {"koa/icon", "class", "tile"}, {"koa/icon", "size", "phone"},
    ])
    trace.entries.all? { |entry| entry.duration >= Time::Span.zero }.should be_true
    plain = Designer::Document.from_json(json, size_class: "phone")
    plain.root.children.first.style.width.should eq(doc.root.children.first.style.width)
    # A raw override may contain a stale ID. An instance still owns its namespace.
    stale = JSON.parse(json)
    stale["root"]["overrides"]["icon"].as_h["id"] = JSON::Any.new("old")
    Designer::Document.from_any(stale).root.children.first.id.should eq("koa/icon")
  end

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
  it "draws and labels a registered radial meter from its resolved properties" do
    RadialMeter.register
    doc = design_doc({id: "mana", type: "radial_meter", fraction: 0.625, segments: 4,
                      origin: "left", clockwise: false, caption: "Mana"})
    node, scope = doc.instantiate(design_context)
    node[DUI::Semantics].label.should eq("Mana")
    node[DUI::Amount].value.should eq(0.625)
    paint = node[DUI::ContentPaint].draw
    # Four track segments, two complete arcs and one partial arc.
    Garnet::Graphics::Drawing.record { |canvas| paint.call(canvas, 96_f32, 80_f32) }.size.should eq(7)
    Garnet::Graphics::Drawing.record { |canvas| paint.call(canvas, 0_f32, 80_f32) }.should be_empty
    expect_raises(ArgumentError, /mana.*clockwise/) { design_doc({id: "mana", type: "radial_meter", clockwise: "false"}) }
    expect_raises(ArgumentError, /mana.*origin/) { design_doc({id: "mana", type: "radial_meter", origin: "diagonal"}) }
  ensure
    scope.try(&.close)
  end

  it "resolves typed widget properties after template expansion without modifying the authored document" do
    fields = [
      Designer::WidgetProperty.number("fraction", 0.5, minimum: 0, maximum: 1, label: "Fill"),
      Designer::WidgetProperty.integer("ticks", 12, minimum: 1, maximum: 60),
      Designer::WidgetProperty.boolean("clockwise", true),
      Designer::WidgetProperty.choice("origin", "top", %w[top left]),
      Designer::WidgetProperty.text("caption", "Energy"),
    ]
    Designer::Catalog.register("test_gauge", properties: fields) do |spec, _|
      DUI::Widgets.progress(spec.number("fraction"), label: spec.attributes["caption"].as_s)
    end
    definition = Designer::Catalog.lookup("test_gauge")
    definition.fields.should eq(%w[fraction ticks clockwise origin caption])
    definition.properties.first.schema["title"].as_s.should eq("Fill")
    definition.properties.first.schema["maximum"].as_f.should eq(1)
    definition.properties[3].schema["enum"].as_a.map(&.as_s).should eq(%w[top left])
    source = JSON.parse(<<-JSON)
      {"schema":"garnet-ui-v1","components":{"meter":{"root":{"id":"dial","type":"test_gauge"}}},
       "root":{"type":"instance","id":"mana","component":"meter","overrides":{"dial":{"fraction":0.75,"clockwise":false}}}}
      JSON
    before = source.to_json
    doc = Designer::Document.from_any(source)
    doc.root.attributes["ticks"].as_i.should eq(12)
    doc.root.attributes["caption"].as_s.should eq("Energy")
    doc.root.flag?("clockwise").should be_false
    source.to_json.should eq(before)
    node, scope = doc.instantiate(design_context)
    node[DUI::Amount].value.should eq(0.75)
    source["root"]["overrides"]["dial"].as_h["fraction"] = JSON::Any.new(1.01)
    expect_raises(ArgumentError, /mana.*fraction/) { Designer::Document.from_any(source) }
  ensure
    scope.try(&.close)
  end

  it "validates typed widget input and rejects ambiguous registrations before changing the catalog" do
    ticks = Designer::WidgetProperty.integer("ticks", 8, minimum: 1, maximum: 24)
    ticks.parse("9").as_i.should eq(9)
    %w[1.5 0 25 bogus].each { |text| expect_raises(ArgumentError, /ticks/) { ticks.parse(text) } }
    expect_raises(ArgumentError) { Designer::WidgetProperty.number("ratio", 2, maximum: 1) }
    expect_raises(ArgumentError) { Designer::WidgetProperty.choice("face", "side", %w[left right]) }
    expect_raises(ArgumentError) { Designer::WidgetProperty.boolean("style", true) }
    expect_raises(ArgumentError) do
      Designer::Catalog.register("test_not_added", properties: [ticks, ticks]) { |_, _| DUI::Widgets.panel }
    end
    Designer::VALID_TYPES.should_not contain("test_not_added")
    Designer::Catalog::ENTRIES.has_key?("test_not_added").should be_false
    Designer::Catalog.register("test_tick_meter", properties: [ticks]) { |_, _| DUI::Widgets.panel }
    ["null", "0", "1.5", "25", "true", %("5")].each do |bad|
      expect_raises(ArgumentError, /dial.*ticks/) do
        Designer::NodeSpec.from_any(JSON.parse(%({"type":"test_tick_meter","id":"dial","ticks":#{bad}})))
      end
    end
  end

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
  it "keeps the example health gauge in sync with its slider" do
    ctx = design_context
    hp = 70_f32
    ctx.model.numbers["hp"] = DUI::ProcTarget(Float32).new(revision: -> { nil.as(UInt64?) }, read: -> { hp }, write: ->(v : Float32) { hp = v; nil })
    doc = Designer::Document.from_json(File.read(File.join(__DIR__, "../examples/health.ui.json")))
    node, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(node, 960_f32, 540_f32)
    slider = driver.frame.accessibility.find!(&.test_id.==("health-input")).bounds
    driver.pointer_click(slider.x + slider.width * 0.15_f32, slider.y + slider.height / 2)
    frame = driver.refresh
    hp.should be < 25
    frame.elements.find!(&.[1].==("reading"))[0][DUI::Caption].label.text.should eq("HP #{hp.to_i} / 100")
    bar = frame.elements.find!(&.[1].==("health"))[0]
    bar[DUI::Amount].value.should be_close(hp / 100, 0.001)
    bar[DUI::Foreground].color.should eq(ctx.theme.color(:destructive))
  ensure
    driver.try(&.root.close)
  end

  it "updates the caption, fill and warning color from one health reading" do
    ctx = design_context
    hp, maximum = 25_f32, 100_f32
    ctx.model.numbers["hp"] = DUI::ComputedTarget(Float32).new { hp }
    ctx.model.numbers["max"] = DUI::ComputedTarget(Float32).new { maximum }
    tree = design_doc({id: "hud", type: "column", children: [
      {id: "text", type: "label", bind: "hp", format: "HP {:.0f}"},
      {id: "bar", type: "progress", bind: "hp", bind_divisor: "max", warning_below_percent: 25,
       warning_color: "#ff0000", style: {height: 12, foreground: "#00ff00"}},
    ]})
    node, _ = tree.instantiate(ctx)
    driver = DUI::TestDriver.new(node, 240_f32, 72_f32)
    label, bar = node.children
    bar[DUI::Foreground].color.should eq(Garnet::Color.hex(0x00ff00))
    hp = 20_f32
    trace = DUI::LayoutTrace.new
    driver.root.layout(240_f32, 72_f32, trace: trace)
    timings = trace.entries.find! { |entry| entry.node.name == "bar" }.bindings || fail "Missing bar bindings"
    timings.map(&.label).should eq(["Fill · hp / max", "Warning color"])
    timings.map(&.changed).should eq([true, true])
    caption = trace.entries.find! { |entry| entry.node.name == "text" }.bindings || fail "Missing caption binding"
    caption.first.label.should eq("Text · hp")
    label[DUI::Caption].label.text.should eq("HP 20")
    bar[DUI::Amount].value.should eq(0.2_f32)
    bar[DUI::Foreground].color.should eq(Garnet::Color.hex(0xff0000))
    maximum = 40_f32
    driver.refresh
    bar[DUI::Amount].value.should eq(0.5_f32)
    bar[DUI::Foreground].color.should eq(Garnet::Color.hex(0x00ff00))
  ensure
    driver.try(&.root.close)
  end

  it "uses the theme for static progress warnings and rejects invalid authoring" do
    ctx = design_context
    bar, _ = design_doc({id: "fuel", type: "progress", value: 0.1, warning_below_percent: 30}).instantiate(ctx)
    driver = DUI::TestDriver.new(bar, 240_f32, 20_f32)
    bar[DUI::Foreground].color.should eq(ctx.theme.color(:destructive))
    bar << DUI::Amount.new(0.3_f32)
    driver.refresh
    bar[DUI::Foreground].color.should eq(:primary)
    [-1, 101].each do |limit|
      expect_raises(ArgumentError, /warning_below_percent/) do
        design_doc({id: "fuel", type: "progress", warning_below_percent: limit})
      end
    end
    expect_raises(ArgumentError, /warning_color/) do
      design_doc({id: "fuel", type: "progress", warning_color: "bogus"})
    end
  ensure
    driver.try(&.root.close)
  end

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

private def skill_catalog
  Designer::CollectionSchema.new({"name" => "text", "power" => "number", "ready" => "boolean"})
end

private def inventory_rows
  Array.new(1000) do |i|
    Designer::Item.new("key-#{i}", {"name" => "Item #{i}", "power" => i.to_s, "ready" => "true"}, i < 2 ? 48_f32 : 28_f32)
  end
end

describe Designer::Collection do
  it "fits a responsive grid to the measured panel on the first frame and through resize" do
    ctx = design_context
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["bag"] = bag
    root, _ = design_doc({id: "outer", type: "column", style: {padding: 10}, children: [
      {id: "gear", type: "collection", bind: "bag", columns: 4, min_cell_width: 100, style: {height: 120}},
    ]}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 140_f32)
    cell = ->(frame : DUI::Frame, index : Int32) {
      frame.accessibility.find!(&.test_id.==("gear.key-#{index}")).bounds
    }
    first = driver.frame
    cell.call(first, 0).width.should be_close(100, 0.1)
    cell.call(first, 2).y.should eq(cell.call(first, 0).y)
    cell.call(first, 3).y.should eq(cell.call(first, 0).y + 48)
    driver.click(test_id: "gear.key-2")
    wide = driver.root.layout(620_f32, 140_f32)
    cell.call(wide, 0).width.should be_close(150, 0.1)
    cell.call(wide, 3).y.should eq(cell.call(wide, 0).y)
    narrow = driver.root.layout(105_f32, 140_f32)
    cell.call(narrow, 0).width.should be_close(85, 0.1)
    cell.call(narrow, 2).y.should eq(cell.call(narrow, 0).y + 96)
    cell.call(narrow, 2).height.should eq(24)
    item = narrow.find(test_id: "gear.key-2").first
    narrow.scroll_content_height(item).should eq(28)
    narrow.scroll_content_height(root).should be_nil
    bag.selected.should eq("key-2")
    driver.refresh
    driver.click(test_id: "gear.key-1")
    bag.selected.should eq("key-1")
    root.children.first.children.first[DUI::LiveRows].slots.size.should be < 12
  ensure
    driver.try(&.root.close)
  end

  it "rejects a nonpositive responsive grid cell width" do
    expect_raises(ArgumentError, /cell width/) do
      design_doc({id: "bag", type: "collection", bind: "bag", min_cell_width: 0})
    end
  end

  it "keeps the visible row, keyboard focus and recycled data together across responsive grid breakpoints" do
    ctx = design_context
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["bag"] = bag
    root, _ = design_doc({id: "gear", type: "collection", bind: "bag", min_cell_width: 100,
                          style: {height: 120}, children: [{id: "title", type: "label", bind: "item.name"}]}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 300_f32, 120_f32)
    list = root.children.first
    list[DUI::Scroll].position.offset = 48_f32 + 28_f32 * 19
    driver.refresh
    driver.router.focus_by_id("gear.key-60").should be_true
    small = driver.root.layout(210_f32, 120_f32)
    driver.router.present(small)
    driver.router.focused_id.should eq("gear.key-60")
    small.find(role: :text, label: "Item 60").size.should eq(1)
    small.accessibility.find!(&.test_id.==("gear.key-60")).bounds.y.should be_close(0, 0.01)
    runs = driver.root.layout_stats.layout_runs
    driver.router.present(driver.root.layout(210_f32, 120_f32))
    driver.root.layout_stats.layout_runs.should eq(runs)
    driver.key(:down)
    driver.router.focused_id.should eq("gear.key-62")
    bag.replace([] of Designer::Item)
    driver.refresh.find(label: "No items").size.should eq(1)
    bag.replace(inventory_rows.reverse!)
    frame = driver.refresh
    frame.find(label: "No items").should be_empty
    frame.find(role: :text, label: "Item 999").size.should eq(1)
  ensure
    driver.try(&.root.close)
  end

  it "recycles a variable-height grid, preserves identity through filtering, and dispatches the live key" do
    bag = skill_catalog.create(inventory_rows)
    actions = [] of Tuple(String, String)
    ctx = Designer::MountContext.new(design_context.fonts, on_item: ->(name : String, key : String) { actions << {name, key}; nil })
    ctx.model.collections["bag"] = bag
    query = ""
    ctx.values["query"] = DUI::ComputedTarget(String).new { query }
    root, _ = design_doc({id: "gear", type: "collection", bind: "bag", bind_filter: "query", columns: 2,
                          action: "Equip", row_height: 28, style: {height: 120}, children: [
                            {type: "label", id: "title", bind: "item.name"},
                          ]}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 360_f32, 120_f32)
    driver.refresh
    list = root.children.first
    list[DUI::LiveRows].slots.size.should be < 12
    driver.click(test_id: "gear.key-1")
    actions.last.should eq({"Equip", "key-1"})
    driver.router.wheel(15_f32, 15_f32, 48_f32)
    driver.refresh
    driver.click(test_id: "gear.key-2")
    bag.selected.should eq("key-2")
    bag.replace(inventory_rows.reverse!)
    query = "ITEM 999"
    driver.refresh
    bag.selected.should eq("key-2")
    driver.click(test_id: "gear.key-999")
    actions.last.should eq({"Equip", "key-999"})
    query = "absent"
    driver.refresh
    driver.frame.find(label: "No items").size.should eq(1)
    bag.state = :loading
    driver.refresh
    driver.frame.find(label: "Loading…").size.should eq(1)
    bag.state = :error
    driver.refresh
    driver.frame.find(label: "Could not load items").size.should eq(1)
    bag.state = :ready
    query = ""
    driver.refresh
    driver.click(test_id: "gear.key-998")
    actions.last.should eq({"Equip", "key-998"})
    bag.replace([] of Designer::Item)
    bag.selected.should be_nil
  ensure
    driver.try(&.root.close)
  end

  it "checks typed row bindings, rejects duplicate keys and keeps the last valid snapshot" do
    catalog = skill_catalog
    bag = catalog.create(inventory_rows)
    expect_raises(ArgumentError, /Duplicate/) { bag.replace([bag.items.first, bag.items.first]) }
    expect_raises(ArgumentError, /power/) { bag.replace([Designer::Item.new("bad", {"name" => "Pearl", "power" => "many", "ready" => "true"})]) }
    bag.items.size.should eq(1000)
    Designer::ModelSchema.register("spec.gear", {} of String => String, ["Equip"], collections: {"bag" => catalog})
    data = JSON.parse(<<-JSON)
      {"schema":"garnet-ui-v1","model":"spec.gear","root":{"id":"gear","type":"collection","bind":"bag","action":"Equip",
        "children":[{"type":"label","id":"title","bind":"item.nmae"},{"type":"progress","id":"level","bind":"item.ready"}]}}
      JSON
    Designer::Document.from_any(data).binding_issues.map(&.[0]).sort!.should eq(%w[level title])
  end
end

describe "Collection interaction" do
  it "sorts numerically and drops a stable item ID onto an equipment button" do
    rows = inventory_rows.first(12)
    commands = [] of Tuple(String, String)
    ctx = Designer::MountContext.new(design_context.fonts, on_item: ->(command : String, key : String) { commands << {command, key}; nil })
    ctx.model.collections["skills"] = skill_catalog.create(rows)
    root, _ = design_doc({type: "column", id: "root", children: [
      {id: "skills", type: "collection", bind: "skills", draggable: true, sort_by: "power", descending: true, style: {height: 120}, children: [
        {id: "name", type: "label", bind: "item.name"},
        {id: "power", type: "label", bind: "item.power", format: "Power {}"},
      ]},
      {id: "target", type: "button", action: "Equip", drop_collection: "skills", text: "Equip", style: {height: 50}},
    ]}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 300_f32, 200_f32)
    frame = driver.refresh
    frame.find(label: "Power 11.0").size.should eq(1)
    frame.find(test_id: "skills.key-11").size.should eq(1)
    driver.router.move(20_f32, 8_f32)
    driver.router.down
    driver.router.move(30_f32, 36_f32)
    driver.router.move(30_f32, 140_f32)
    driver.router.up
    commands.should eq([{"Equip", "key-11"}])
    ctx.model.collections["skills"].selected.should eq("key-11")
  ensure
    driver.try(&.root.close)
  end
end

describe "Virtual grid navigation" do
  it "follows the same column across recycled rows with keyboard and directional input" do
    ctx = design_context
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["skills"] = bag
    root, _ = design_doc({id: "skills", type: "collection", columns: 2, bind: "skills", style: {height: 120}}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.refresh
    driver.router.focus_by_id("skills.key-1").should be_true
    12.times { driver.key(:down) }
    driver.router.focused_id.should eq("skills.key-25")
    driver.key(:left)
    driver.key(:enter)
    bag.selected.should eq("key-24")
    12.times { driver.key(:up) }
    driver.router.focused_id.should eq("skills.key-0")
  ensure
    driver.try(&.root.close)
  end
end

describe "Collection gesture identity" do
  it "discards a pointer click when the pressed cell is recycled before release" do
    ctx = design_context
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["skills"] = bag
    root, _ = design_doc({id: "skills", type: "collection", bind: "skills", style: {height: 120}}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.router.move(15_f32, 15_f32)
    driver.router.down
    bag.replace(inventory_rows.reverse!)
    driver.refresh
    driver.router.up
    bag.selected.should be_nil
  ensure
    driver.try(&.root.close)
  end
end

describe "Collection controls" do
  it "scopes child buttons and suppresses stale child clicks after row recycling" do
    commands = [] of Tuple(String, String)
    ctx = Designer::MountContext.new(design_context.fonts, on_item: ->(command : String, key : String) { commands << {command, key}; nil })
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["skills"] = bag
    root, _ = design_doc({id: "skills", type: "collection", bind: "skills", action: "Inspect", style: {height: 120}, children: [
      {id: "button", test_id: "equip", type: "button", action: "Equip", text: "Equip", style: {height: 40}},
    ]}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.click(test_id: "skills.key-1.equip")
    driver.router.move(15_f32, 15_f32)
    driver.router.down
    bag.replace(inventory_rows.reverse!)
    driver.refresh
    driver.router.up
    commands.should eq([{"Equip", "key-1"}])
    driver.router.focus_by_id("skills.key-999.button").should be_true
    driver.key(:enter)
    commands.last.should eq({"Equip", "key-999"})
  ensure
    driver.try(&.root.close)
  end

  it "reports unsupported popup controls and edits to read-only item fields at load" do
    expect_raises(ArgumentError, /popup/) do
      design_doc({id: "skills", type: "collection", bind: "skills", children: [{id: "tip", type: "button", tooltip: "Read"}]})
    end
    expect_raises(ArgumentError, /read-only/) do
      design_doc({id: "skills", type: "collection", bind: "skills", children: [{id: "edit", type: "text_field", bind: "item.name"}]})
    end
  end
end

describe DUI::MotionClip do
  it "moves the button hit region, reverses in place and stops requesting frames" do
    doc = design_doc({id: "root", type: "panel", children: [
      {id: "play", type: "button", test_id: "play", text: "Start", style: {width: 80, height: 40},
       motion: {tracks: {x: [{time: 0, value: 120, interpolation: "linear"}, {time: 1, value: 0}], opacity: [{time: 0, value: 0}, {time: 1, value: 1}]}}},
    ]})
    root, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(root, 300_f32, 100_f32)
    play = root.children.first
    player = play[DUI::Motion].player
    driver.root.needs_frame?.should be_true
    driver.click(test_id: "play")
    driver.frame.accessibility.find!(&.test_id.==("play")).bounds.x.should eq(120)
    driver.tick(500.milliseconds)
    driver.frame.accessibility.find!(&.test_id.==("play")).bounds.x.should be_close(60, 0.01)
    player.opacity.should be_close(0.5, 0.01)
    play[Garnet::Graphics::Components::Layer].opacity.should be_close(0.5, 0.01)
    player.play(reverse: true)
    driver.tick(250.milliseconds)
    driver.frame.accessibility.find!(&.test_id.==("play")).bounds.x.should be_close(90, 0.01)
    player.play
    driver.tick(1.second)
    driver.frame.accessibility.find!(&.test_id.==("play")).bounds.x.should eq(0)
    driver.root.needs_frame?.should be_false
  ensure
    driver.try(&.close)
  end
end

describe "Widget motion triggers" do
  it "reverses from the live value on a bound flag, including reduced motion" do
    motion = {trigger: "flag", tracks: {scale_x: [{time: 0, value: 1}, {time: 1, value: 0.5}]}}
    doc = design_doc({id: "target", type: "button", bind_motion: "busy", motion: motion, test_id: "target"})
    active = false
    ctx = design_context
    ctx.model.flags["busy"] = DUI::ComputedTarget(Bool).new { active }
    node, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(node, 200_f32, 50_f32)
    player = node[DUI::Motion].player
    driver.root.needs_frame?.should be_false
    active = true
    driver.tick(500.milliseconds)
    bounds = driver.frame.accessibility.first.bounds
    bounds.width.should be_close(150, 0.01)
    bounds.x.should be_close(25, 0.01)
    active = false
    driver.tick(100.milliseconds)
    player.time.should be_close(0.4, 0.001)
    active = true
    reduced = Designer::MountContext.new(ctx.fonts, model: ctx.model, reduced_motion: true)
    other, _ = doc.instantiate(reduced)
    quiet = DUI::TestDriver.new(other, 200_f32, 50_f32)
    quiet.frame.accessibility.first.bounds.width.should eq(100)
    quiet.root.needs_frame?.should be_false
  ensure
    driver.try(&.close)
    quiet.try(&.close)
  end

  it "replays an entrance when returning to a mounted page" do
    motion = {tracks: {y: [{time: 0, value: 20}, {time: 0.3, value: 0}]}}
    doc = design_doc({id: "pages", type: "stack", children: [
      {id: "one", type: "panel", motion: motion}, {id: "two", type: "panel", motion: motion},
    ]})
    node, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(node, 200_f32, 100_f32)
    driver.tick(1.second)
    one, two = node.children.map(&.[DUI::Motion].player)
    one.time.should eq(0.3)
    two.time.should eq(0.0)
    node[Designer::Navigation].stack.push("two")
    driver.refresh
    driver.tick(100.milliseconds)
    two.time.should be_close(0.1, 0.001)
    node[Designer::Navigation].stack.back
    driver.refresh
    one.time.should eq(0.0)
    driver.root.needs_frame?.should be_true
  ensure
    driver.try(&.close)
  end

  it "rejects invalid properties, key values, times and model types" do
    expect_raises(ArgumentError, /Unknown motion property/) do
      design_doc({id: "box", type: "panel", motion: {tracks: {wrong: [{time: 1, value: 1}]}}})
    end
    expect_raises(ArgumentError, /opacity/) do
      design_doc({id: "box", type: "panel", motion: {tracks: {opacity: [{time: 1, value: 2}]}}})
    end
    expect_raises(ArgumentError, /strictly increasing/) do
      design_doc({id: "box", type: "panel", motion: {tracks: {x: [{time: 1, value: 1}, {time: 1, value: 2}]}}})
    end
    Designer::ModelSchema.register("spec.motion", {"busy" => "number"})
    root = {id: "box", type: "panel", bind_motion: "busy", motion: {trigger: "flag", tracks: {x: [{time: 1, value: 1}]}}}
    doc = Designer::Document.from_json({schema: Designer::SCHEMA, model: "spec.motion", root: root}.to_json)
    doc.binding_issues.first[1].should contain("boolean")
  end
end

describe "Mirrored collection navigation" do
  it "moves to the cell visually left of the first column and back after scrolling" do
    ctx = design_context
    ctx.model.collections["skills"] = skill_catalog.create(inventory_rows)
    root, _ = design_doc({id: "skills", type: "collection", columns: 2, bind: "skills", style: {height: 120, writing_direction: "rtl"}}).instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.refresh
    driver.router.focus_by_id("skills.key-0").should be_true
    driver.key(:right)
    driver.router.focused_id.should eq("skills.key-0")
    driver.key(:left)
    driver.router.focused_id.should eq("skills.key-1")
    12.times { driver.key(:down) }
    driver.key(:right)
    driver.router.focused_id.should eq("skills.key-24")
  ensure
    driver.try &.close
  end
end

describe "typed UI commands" do
  it "routes one click to its declared handler with defaults, without legacy dispatch or shared payloads" do
    buy = Designer::CommandDefinition.new("Shop.buy", [
      Designer::WidgetProperty.integer("quantity", 1, minimum: 1, maximum: 5),
      Designer::WidgetProperty.boolean("gift", false),
    ])
    schema = Designer::ModelSchema.register("spec.shop", {} of String => String, ["Leave"], definitions: {"Buy" => buy})
    schema.commands.should eq(["Leave", "Buy"])
    doc = Designer::Document.from_json(%({"schema":"garnet-ui-v1","model":"spec.shop","root":{"id":"checkout","test_id":"pay","type":"button","text":"Buy","action":"Buy","arguments":{"quantity":3}}}))
    doc.validate_bindings!
    model = Designer::Model.new(strict: true)
    ctx = Designer::MountContext.new(design_context.fonts, model: model, on_action: ->(_id : String) { fail "unexpected legacy action"; nil })
    expect_raises(ArgumentError, /Shop.buy/) { doc.instantiate(ctx) }
    events = [] of Designer::CommandEvent
    model.handle("Shop.buy") { |event| events << event }
    expect_raises(ArgumentError, /Shop.buy/) { model.handle("Shop.buy") { |_| } }
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.click(test_id: "pay")
    events.size.should eq(1)
    event = events.first
    event.action.should eq("Buy")
    event.source.should eq("checkout")
    event.item_id.should be_nil
    event.arguments["quantity"].as_i.should eq(3)
    event.arguments["gift"].as_bool.should be_false
    event.arguments.clear
    driver.key(:enter)
    events.size.should eq(2)
    events.last.arguments["quantity"].as_i.should eq(3)
  ensure
    driver.try(&.root.close)
  end

  it "rejects malformed arguments, stale names and out of range values before dispatch" do
    field = Designer::WidgetProperty.integer("quantity", 1, minimum: 1)
    buy = Designer::CommandDefinition.new("Shop.buy", [field])
    Designer::ModelSchema.register("spec.bad-purchase", {} of String => String, ["Leave"], definitions: {"Buy" => buy})
    {"Buy" => [%({"quantity":"2"}), %({"quantity":0}), %({"typo":2}), "[]"], "Leave" => ["{}"], "Missing" => ["{}"]}.each do |action, values|
      values.each do |args|
        doc = Designer::Document.from_json(%({"schema":"garnet-ui-v1","model":"spec.bad-purchase","root":{"id":"buy","type":"button","action":"#{action}","arguments":#{args}}}))
        doc.binding_issues.first.first.should eq("buy")
        expect_raises(ArgumentError) { doc.validate_bindings! }
      end
    end
    expect_raises(ArgumentError) { Designer::CommandDefinition.new("Shop.buy", [field, field]) }
    expect_raises(ArgumentError) { Designer::ModelSchema.register("spec.dupe", {} of String => String, ["Buy"], definitions: {"Buy" => buy}) }
    expect_raises(ArgumentError) { design_doc({id: "bad", type: "button", action: "Buy", arguments: {quantity: 3}}).validate_bindings! }
  end

  it "dispatches the current stable item ID once from a recycled child button" do
    equip = Designer::CommandDefinition.new("Inventory.equip", [Designer::WidgetProperty.choice("hand", "left", %w[left right])])
    Designer::ModelSchema.register("spec.items", {} of String => String, collections: {"skills" => skill_catalog}, definitions: {"Equip" => equip})
    ctx = design_context
    events = [] of Designer::CommandEvent
    ctx.model.handle("Inventory.equip") { |event| events << event }
    bag = skill_catalog.create(inventory_rows)
    ctx.model.collections["skills"] = bag
    doc = Designer::Document.from_json({schema: Designer::SCHEMA, model: "spec.items", root: {id: "skills", type: "collection", bind: "skills", style: {height: 120}, children: [
      {id: "button", test_id: "equip", type: "button", action: "Equip", arguments: {hand: "right"}, text: "Equip", style: {height: 40}},
    ]}}.to_json)
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 320_f32, 120_f32)
    driver.click(test_id: "skills.key-1.equip")
    bag.replace(inventory_rows.reverse!)
    driver.refresh
    driver.router.focus_by_id("skills.key-999.button").should be_true
    driver.key(:enter)
    events.map(&.item_id).should eq(["key-1", "key-999"])
    events.last.arguments["hand"].as_s.should eq("right")
    bag.selected.should eq("key-999")
  ensure
    driver.try(&.root.close)
  end
end

describe "typed UI commands" do
  it "preserves list indices and dispatches a drop only once" do
    route = Designer::CommandDefinition.new("Inventory.choose")
    Designer::ModelSchema.register("spec.choose", {"bag" => "list"}, definitions: {"Choose" => route}, collections: {"skills" => skill_catalog})
    ctx = design_context
    calls = [] of Tuple(String, String?)
    ctx.model.handle("Inventory.choose") { |event| calls << {event.source, event.item_id} }
    ctx.model.collections["skills"] = skill_catalog.create(inventory_rows.first(12))
    ctx.model.lists["bag"] = DUI::ComputedTarget(Array(String)).new { ["Hat", "Boots"] }
    doc = Designer::Document.from_json({schema: Designer::SCHEMA, model: "spec.choose", root: {type: "column", id: "root", children: [
      {id: "skills", type: "collection", bind: "skills", action: "Choose", draggable: true, style: {height: 120}},
      {id: "target", type: "button", action: "Choose", drop_collection: "skills", text: "Equip", style: {height: 50}},
      {id: "items", type: "list", bind: "bag", action: "Choose", style: {height: 100}},
    ]}}.to_json)
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 300_f32, 300_f32)
    driver.click(test_id: "skills.key-1")
    driver.router.move(20_f32, 8_f32)
    driver.router.down
    driver.router.move(30_f32, 36_f32)
    driver.router.move(30_f32, 140_f32)
    driver.router.up
    driver.click(label: "Boots")
    calls.should eq([{"skills", "key-1"}, {"target", "key-0"}, {"items", "1"}])
  ensure
    driver.try(&.root.close)
  end
end

private def motion_tint(node)
  colors = [] of Garnet::Color
  node[Garnet::Graphics::Components::Picture].drawing.each do |op|
    next unless op.is_a?(Garnet::Graphics::PrimitiveOp)
    op.primitive.each_draw { |draw| colors << draw.material.tint }
  end
  colors.first
end

describe "Coordinated motion" do
  it "reverses layout, fill and hit regions from the current frame and restores unkeyed styles on mute" do
    unit = [{time: 0, value: 0, interpolation: "linear"}, {time: 1, value: 1}]
    width = [{time: 0, value: 40, interpolation: "linear"}, {time: 1, value: 120}]
    shift = [{time: 0, value: 0, interpolation: "linear"}, {time: 1, value: 16}]
    doc = design_doc({id: "row", type: "row", children: [
      {id: "card", type: "panel", style: {width: "50%", height: 40, background: "#000000"},
       bind_motion: "open", motion: {trigger: "flag", fill_color: "#ffffff", tracks: {width: width, fill: unit, padding: shift}}},
      {id: "action", type: "button", test_id: "action", style: {width: 40, height: 40},
       bind_motion: "open", motion: {trigger: "flag", tracks: {x: shift}}},
    ]})
    active = false
    ctx = design_context
    ctx.model.flags["open"] = DUI::ComputedTarget(Bool).new { active }
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 300_f32, 60_f32)
    card = root.children.first
    base = card[DUI::Style]
    active = true
    driver.tick(500.milliseconds)
    card[DUI::Box].rect.width.should eq(80)
    card[DUI::Box].insets.left.should eq(8)
    motion_tint(card).red.should be_close(0.5, 0.001)
    driver.frame.accessibility.find!(&.test_id.==("action")).bounds.x.should eq(88)
    active = false
    driver.tick(250.milliseconds)
    card[DUI::Box].rect.width.should eq(60)
    motion_tint(card).red.should be_close(0.25, 0.001)
    driver.frame.accessibility.find!(&.test_id.==("action")).bounds.x.should eq(64)
    card[DUI::Motion].player.muted = Set{"width", "fill", "padding"}
    driver.refresh
    card[DUI::Box].rect.width.should eq(150)
    card[DUI::Box].insets.left.should eq(0)
    motion_tint(card).red.should eq(0)
    card[DUI::Style].should eq(base)
  ensure
    driver.try(&.close)
  end

  it "applies reduced motion to the very first solve and responds to flags without another tick" do
    height = [{time: 0, value: 24}, {time: 1, value: 68}]
    doc = design_doc({id: "stack", type: "column", children: [
      {id: "drawer", type: "panel", bind_motion: "open", motion: {trigger: "flag", tracks: {height: height}}},
      {id: "below", type: "button", test_id: "below", style: {height: 20}},
    ]})
    active = true
    ctx = Designer::MountContext.new(design_context.fonts, reduced_motion: true)
    ctx.model.flags["open"] = DUI::ComputedTarget(Bool).new { active }
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 260_f32, 130_f32)
    driver.frame.accessibility.find!(&.test_id.==("below")).bounds.y.should eq(68)
    active = false
    driver.refresh.accessibility.find!(&.test_id.==("below")).bounds.y.should eq(24)
    driver.root.needs_frame?.should be_false
  ensure
    driver.try(&.close)
  end

  it "rejects invalid fill targets, proportions and negative sizes" do
    expect_raises(ArgumentError, /color/) { design_doc({id: "a", type: "panel", motion: {fill_color: "#xyz", tracks: {fill: [{time: 1, value: 1}]}}}) }
    expect_raises(ArgumentError, /Invalid motion key/) { design_doc({id: "a", type: "panel", motion: {tracks: {fill: [{time: 1, value: 2}]}}}) }
    expect_raises(ArgumentError, /Invalid motion key/) { design_doc({id: "a", type: "panel", motion: {tracks: {gap: [{time: 1, value: -1}]}}}) }
  end
end

describe "Route drawer example" do
  it "interrupts a shared opening transition with the checkbox and closes without drift" do
    ctx = design_context
    expanded = false
    ctx.model.flags["expanded"] = DUI::ProcTarget(Bool).new(revision: -> { nil.as(UInt64?) },
      read: -> { expanded }, write: ->(value : Bool) { expanded = value; nil })
    doc = Designer::Document.from_json(File.read(File.join(__DIR__, "../examples/route.ui.json")))
    root, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(root, 960_f32, 540_f32)
    drawer = root.children.first
    initial = drawer[DUI::Box].rect
    driver.click(test_id: "route-details")
    driver.refresh
    expanded.should be_true
    driver.tick(200.milliseconds)
    drawer[DUI::Box].rect.height.should be > initial.height
    detail = driver.frame.elements.find!(&.[1].==("details"))[0][DUI::Motion].player
    detail.time.should be_close(0.2, 0.001)
    driver.click(test_id: "route-details")
    driver.refresh
    driver.tick(100.milliseconds)
    detail.time.should be_close(0.1, 0.001)
    driver.tick(1.second)
    drawer[DUI::Box].rect.should eq(initial)
    driver.root.needs_frame?.should be_false
  ensure
    driver.try(&.close)
  end
end

describe "UI source pixels" do
  it "crops relative to an atlas entry before building asymmetric nine-patch geometry" do
    ctx = design_context
    texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(64, 48, Bytes.new(64*48*4)))
    ctx.textures["atlas"] = Garnet::Graphics::TextureRegion.new(texture, 12, 10, 36, 28)
    doc = design_doc({id: "frame", type: "image", source: "atlas", crop: {x: 4, y: 2, width: 24, height: 16},
                      slice: {left: 5, top: 2, right: 3, bottom: 4}})
    node, scope = doc.instantiate(ctx)
    patch = (node[DUI::BoxStyle].nine_patch || fail("No patch"))
    patch.region.should eq(Garnet::Graphics::TextureRegion.new(texture, 16, 12, 24, 16))
    {patch.left, patch.top, patch.right, patch.bottom}.should eq({5, 2, 3, 4})
    {1, 2, 3}.each do |scale|
      mesh = patch.mesh(72 * scale, 40 * scale)
      mesh.positions[2].should eq(5)
      mesh.positions[4].should eq(72 * scale - 3)
    end
  ensure
    scope.try(&.close)
  end

  it "keeps the crop upright on packed rotations and falls back when a bound source is too small" do
    ctx = design_context
    texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(64, 48, Bytes.new(64*48*4)))
    ctx.textures["base"] = Garnet::Graphics::TextureRegion.new(texture, 2, 3, 24, 32, rotated: true)
    ctx.textures["small"] = Garnet::Graphics::TextureRegion.new(texture, 0, 0, 7, 7)
    ctx.textures["big"] = Garnet::Graphics::TextureRegion.new(texture)
    value = "big"
    ctx.values["avatar"] = DUI::ComputedTarget(String).new { value }
    doc = design_doc({id: "portrait", type: "image", source: "base", bind: "avatar", crop: {x: 6, y: 4, width: 18, height: 12}})
    node, _ = doc.instantiate(ctx)
    driver = DUI::TestDriver.new(node, 64_f32, 64_f32)
    (node[DUI::BoxStyle].nine_patch || fail("No patch")).region.should eq(Garnet::Graphics::TextureRegion.new(texture, 6, 4, 18, 12))
    value = "small"
    driver.refresh
    (node[DUI::BoxStyle].nine_patch || fail("No patch")).region.should eq(Garnet::Graphics::TextureRegion.new(texture, 10, 9, 12, 18, rotated: true))
  ensure
    driver.try(&.root.close)
  end

  it "rejects malformed geometry and prevents sampling adjacent atlas entries" do
    base = {type: "image", id: "portrait", source: "base"}
    expect_raises(ArgumentError, /crop/) { design_doc(base.merge({crop: {x: 0, y: 0, width: 0, height: 10}})) }
    expect_raises(ArgumentError, /crop/) { design_doc(base.merge({crop: {x: 0.5, width: 4, height: 2}})) }
    expect_raises(ArgumentError, /slice/) { design_doc(base.merge({slice: {right: -1}})) }
    expect_raises(ArgumentError, /slice/) { design_doc(base.merge({slice: {left: 3}, mask: "circle"})) }
    expect_raises(ArgumentError, /slice/) { design_doc(base.merge({slice: 3, crop: {x: 0, y: 1, width: 5, height: 9}})) }
    ctx = design_context
    texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(32, 32, Bytes.new(32*32*4)))
    ctx.textures["base"] = Garnet::Graphics::TextureRegion.new(texture, 2, 2, 8, 8)
    doc = design_doc(base.merge({mask: "diamond", crop: {x: 1, y: 0, width: 8, height: 8}}))
    expect_raises(ArgumentError, /portrait/) { doc.instantiate(ctx) }
  end
end

describe "accessible reading order" do
  it "orders nested semantic groups without moving controls or redirecting Tab" do
    doc = design_doc({id: "screen", type: "column", children: [
      {id: "back", type: "button", text: "Back", reading_order: 2},
      {id: "save", type: "button", text: "Save"},
      {id: "group", type: "column", reading_order: -1, children: [
        {id: "second", type: "button", text: "Second"},
        {id: "first", type: "button", text: "First", reading_order: -2},
        {id: "third", type: "button", text: "Third", style: {enabled: false}},
        {id: "hidden", type: "button", text: "Hidden", style: {visible: false}},
      ]},
    ]})
    node, _ = doc.instantiate(design_context)
    driver = DUI::TestDriver.new(node, 400_f32, 480_f32)
    buttons = driver.frame.accessibility.select(&.role.button?)
    buttons.map(&.label).should eq(%w[First Second Third Save Back])
    buttons[2].enabled.should be_false
    buttons.last.bounds.y.should be < buttons.first.bounds.y
    driver.router.tab
    driver.router.focused_id.should eq("back")
    driver.router.tab
    driver.router.focused_id.should eq("save")
  ensure
    driver.try(&.root.close)
  end

  it "rejects fractional reading order and values outside the integer range" do
    [1.5, 2147483648_i64, "1"].each do |value|
      expect_raises(ArgumentError, /reading_order/) do
        design_doc({id: "back", type: "button", text: "Back", reading_order: value})
      end
    end
  end
end
