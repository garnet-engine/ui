require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "../examples/settings_form"

private alias Forms = Garnet::UI::Declarative
private alias Controls = Garnet::UI
private alias Field = Forms::WidgetProperty

private def settings_context
  face = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Forms::MountContext.new(Garnet::Text::FontFamily.new([face.as(Garnet::Text::Font)]), model: Forms::Model.new(strict: true))
end

private def settings_definition
  Forms::FormDefinition.new([
    Field.text("player", "Koa"),
    Field.boolean("music", true),
    Field.number("gain", 0.5, minimum: 0, maximum: 1),
    Field.choice("display", "Window", %w[Window Full]),
  ]) { |values| "Enter a player name" if values["player"].as_s.blank? }
end

describe "staged settings" do
  it "edits real controls, cancels the draft and submits one validated snapshot" do
    form = settings_definition
    Forms::ModelSchema.register("spec.settings", {} of String => String, form: form)
    doc = Forms::Document.from_json({schema: Forms::SCHEMA, model: "spec.settings", root: {id: "screen", type: "column", children: [
      {id: "name", type: "text_field", bind: "player", style: {height: 32}},
      {id: "sound", type: "checkbox", test_id: "music", bind: "music", text: "Music", style: {height: 32}},
      {id: "volume", type: "slider", bind: "gain", style: {height: 32}},
      {id: "screen-mode", type: "select", test_id: "display", bind: "display", options: ["Window", "Full"], style: {height: 32}},
      {id: "error", type: "label", bind: "form.error", style: {height: 32}},
      {id: "apply", type: "button", test_id: "apply", text: "Apply", action: "Apply", bind_enabled: "form.can_apply", style: {height: 36}},
      {id: "cancel", type: "button", test_id: "cancel", text: "Cancel", action: "Cancel", style: {height: 36}},
    ]}}.to_json)
    ctx = settings_context
    saves = [] of Forms::FormDefinition::Values
    session = form.bind(ctx) { |values| saves << values; nil }
    root, _ = doc.instantiate(ctx)
    driver = Controls::TestDriver.new(root, 360_f32, 360_f32)
    text = root.children[0][Controls::Editable].field.buffer
    text.text.should eq("Koa")
    root.children[5][Controls::Style].enabled?.should be_false
    driver.click(test_id: "music")
    driver.click(test_id: "display")
    driver.click(label: "Full")
    root.children[2] << Controls::Amount.new(0.75_f32)
    text.replace_all(" ")
    driver.refresh
    driver.refresh
    session.dirty?.should be_true
    session.apply.should be_false
    root.children[4][Controls::Caption].label.text.should eq("Enter a player name")
    root.children[5][Controls::Style].enabled?.should be_false
    driver.click(test_id: "cancel")
    driver.refresh
    saves.should be_empty
    text.text.should eq("Koa")
    root.children[1][Controls::Checked].value.should be_true
    root.children[2][Controls::Amount].value.should eq(0.5_f32)
    root.children[3][Controls::Choice].value.should eq(0)
    session.dirty?.should be_false
    text.replace_all("Nerea")
    driver.refresh
    driver.click(test_id: "display")
    driver.click(label: "Full")
    driver.click(test_id: "apply")
    session.apply.should be_false
    saves.size.should eq(1)
    saves.first["player"].as_s.should eq("Nerea")
    saves.first["display"].as_s.should eq("Full")
    saves.first.clear
    text.replace_all("Bram")
    driver.refresh
    driver.click(test_id: "cancel")
    text.text.should eq("Nerea")
  ensure
    driver.try(&.root.close)
  end

  it "keeps confirmation open on rejected persistence and allows a retry" do
    form = settings_definition
    Forms::ModelSchema.register("spec.confirm", {} of String => String, form: form)
    doc = Forms::Document.from_json({schema: Forms::SCHEMA, model: "spec.confirm", root: {id: "flow", type: "stack", children: [
      {id: "edit", type: "column", children: [{id: "review", type: "button", text: "Review", navigate: "confirm"}]},
      {id: "confirm", type: "column", modal: true, style: {width: 160, height: 100}, children: [
        {id: "save", type: "button", action: "Apply", text: "Save", navigate: "back"},
      ]},
    ]}}.to_json)
    ctx = settings_context
    attempts = 0
    session = form.bind(ctx, JSON.parse(%({"player":"Bram"})).as_h) do |_|
      attempts += 1
      "Storage full" if attempts == 1
    end
    ctx.values["player"].read.should eq("Bram")
    ctx.model.flags["music"].write(false)
    node, _ = doc.instantiate(ctx)
    driver = Controls::TestDriver.new(node, 320_f32, 200_f32)
    stack = node[Forms::Navigation].stack
    driver.key(:enter)
    driver.key(:enter)
    stack.current.should eq("confirm")
    session.dirty?.should be_true
    ctx.values["form.error"].read.should eq("Storage full")
    driver.key(:enter)
    stack.current.should eq("edit")
    attempts.should eq(2)
    session.dirty?.should be_false
    ctx.values["form.error"].read.should be_empty
  ensure
    driver.try(&.root.close)
  end

  it "rejects collisions, invalid seeds and mismatched menus before editing" do
    form = settings_definition
    expect_raises(ArgumentError) { Forms::ModelSchema.register("spec.conflict", {"player" => "number"}, form: form) }
    expect_raises(ArgumentError) { Forms::ModelSchema.register("spec.duplicate", {} of String => String, ["Apply"], form: form) }
    expect_raises(ArgumentError) { form.bind(settings_context, JSON.parse(%({"music":"yes"})).as_h) { nil } }
    expect_raises(ArgumentError) { form.bind(settings_context, JSON.parse(%({"typo":1})).as_h) { nil } }
    Forms::ModelSchema.register("spec.options", {} of String => String, form: form)
    doc = Forms::Document.from_json(%({"schema":"garnet-ui-v1","model":"spec.options","root":{"id":"mode","type":"select","bind":"display","options":["Window"]}}))
    expect_raises(ArgumentError, /mode.*display/) { doc.validate_bindings! }
  end

  it "rejects invalid numbers, prevents reentrant writes and keeps sessions isolated" do
    form = settings_definition
    ctx = settings_context
    other = settings_context
    form.bind(other) { nil }
    calls = 0
    active = nil.as(Forms::FormSession?)
    session = form.bind(ctx) do |_|
      calls += 1
      active.try(&.apply).should be_false
      nil
    end
    active = session
    ctx.model.numbers["gain"].write(1.5_f32)
    session.apply.should be_false
    ctx.values["form.error"].read.should contain("gain")
    ctx.model.numbers["gain"].write(0.8_f32)
    session.apply.should be_true
    calls.should eq(1)
    other.model.numbers["gain"].read.should eq(0.5_f32)
  end
end

describe "staged settings" do
  it "protects the existing draft from a second binding and checks sample choices" do
    form = settings_definition
    ctx = settings_context
    draft = form.bind(ctx) { nil }
    ctx.values["player"].write("Mara")
    expect_raises(ArgumentError) { form.bind(ctx) { nil } }
    ctx.values["player"].read.should eq("Mara")
    draft.dirty?.should be_true
    expect_raises(ArgumentError) do
      Forms::ModelSchema.register("spec.bad-screen", {} of String => String, form: form, scenarios: {"TV" => {"display" => "2"}})
    end
    expect_raises(ArgumentError) do
      Forms::ModelSchema.register("spec.bad-volume", {} of String => String, form: form, scenarios: {"Loud" => {"gain" => "9"}})
    end
  end
end

describe "staged settings" do
  it "restores clean state at the slider's precision and rejects invalid choices" do
    form = settings_definition
    ctx = settings_context
    session = form.bind(ctx, JSON.parse(%({"gain":0.1})).as_h) { nil }
    ctx.model.numbers["gain"].write(0.5_f32)
    ctx.model.numbers["gain"].write(0.1_f32)
    session.dirty?.should be_false
    ctx.model.choices["display"].write(-1)
    session.apply.should be_false
    session.cancel
    ctx.model.choices["display"].read.should eq(0)
  end

  it "opens the sample's tabs and confirms one settings update" do
    sent = [] of Forms::FormDefinition::Values
    ctx = settings_context
    form = SettingsExample.register
    draft = form.bind(ctx) { |values| sent << values; nil }
    doc = Forms::Document.from_json(File.read(File.join(__DIR__, "../examples/settings.ui.json")))
    root, _ = doc.instantiate(ctx)
    driver = Controls::TestDriver.new(root, 960_f32, 540_f32)
    profile = driver.frame.accessibility.find! { |node| node.label == "Profile" }
    profile.entity[Controls::Tab]?.should_not be_nil
    profile.entity[Controls::Selected]?.should be_nil
    profile.entity[Controls::Current]?.should_not be_nil
    profile.value.should eq("On")
    driver.click(label: "Audio")
    profile.entity[Controls::Current]?.should be_nil
    audio = driver.frame.accessibility.find! { |node| node.label == "Audio" }
    audio.entity[Controls::Current]?.should_not be_nil
    audio.value.should eq("On")
    (profile.bounds.x + profile.bounds.width).should be < audio.bounds.x
    driver.click(test_id: "music")
    driver.click(label: "Profile")
    draft.dirty?.should be_true
    driver.click(test_id: "review")
    left = driver.frame.accessibility.find! { |node| node.test_id == "keep-editing" }.bounds
    right = driver.frame.accessibility.find! { |node| node.test_id == "save" }.bounds
    ((left.x + right.x + right.width) / 2).should be_close(480, 1)
    left.y.should be > 270
    driver.click(test_id: "keep-editing")
    sent.should be_empty
    driver.click(test_id: "review")
    driver.click(test_id: "save")
    sent.size.should eq(1)
    sent.first["music"].as_bool.should be_false
    root[Forms::Navigation].stack.current.should eq("settings")
  ensure
    driver.try(&.root.close)
  end
end
