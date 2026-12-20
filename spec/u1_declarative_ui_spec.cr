require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/testing"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private def u1_font_family
  sans = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([sans.as(Garnet::Text::Font)])
end

describe "Phase 2 U1 Declarative UI, Rich Text, Incremental Layout & WorldUI3D" do
  it "reuses unchanged Yoga nodes across frames via incremental layout" do
    root_entity = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(
      layout: Garnet::Layout::Style.new(direction: :column, padding: 8, gap: 8)
    ))
    a = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(height: 40)))
    b = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(grow: 1)))
    root_entity << a
    root_entity << b

    root = Garnet::UI::Root.new(root_entity)
    begin
      root.layout(320_f32, 200_f32)
      root.layout_stats.nodes_created.should eq(3)
      root.layout_stats.layout_runs.should eq(1)

      # Unchanged second frame skips Yoga recomputation completely
      root.layout(320_f32, 200_f32)
      root.layout_stats.nodes_updated.should eq(0)
      root.layout_stats.nodes_reused.should eq(3)
      root.layout_stats.layout_runs.should eq(1)

      # Updating one child only touches that node
      a << Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(height: 60))
      frame = root.layout(320_f32, 200_f32)
      frame.box(a).height.should eq(60_f32)
      root.layout_stats.nodes_updated.should eq(1)
      root.layout_stats.nodes_reused.should eq(2)
      root.layout_stats.layout_runs.should eq(2)
    ensure
      root.close
    end
  end

  it "instantiates .theme.json and .ui.json with value bindings, rich text, localization, and action links" do
    theme_json = <<-JSON
      {
        "schema": "garnet-theme-v1",
        "version": 1,
        "base": "dark",
        "colors": { "primary": "#ff6600", "surface": "#1c2230" },
        "spacing": { "md": 16 },
        "radii": { "md": 10 },
        "typography": { "lg": 22 }
      }
      JSON
    theme_asset = Garnet::UI::ThemeAsset.from_json(theme_json)
    theme = theme_asset.to_theme
    theme.spacing(:md).should eq(16_f32)
    theme.radius(:md).should eq(10_f32)
    theme.font_size(:lg).should eq(22_f32)

    ui_json = <<-JSON
      {
        "schema": "garnet-ui-v1",
        "version": 1,
        "root": {
          "id": "hud",
          "type": "column",
          "style": { "padding": "md", "gap": "md", "background": "surface" },
          "children": [
            {
              "id": "title",
              "type": "label",
              "test_id": "hud-title",
              "locale_key": "hud.title",
              "style": { "font_size": "lg", "foreground": "foreground" }
            },
            {
              "id": "score",
              "type": "label",
              "test_id": "hud-score",
              "bind": "score",
              "style": { "font_size": 16 }
            },
            {
              "id": "quest",
              "type": "rich_text",
              "test_id": "hud-quest",
              "markup": "<b>Quest:</b> Visit <link=open:map>Map</link>",
              "style": { "font_size": 16, "height": 32 }
            },
            {
              "id": "start_btn",
              "type": "button",
              "test_id": "start-btn",
              "text": "Play",
              "action": "game.start",
              "style": { "height": 40, "background": "primary", "radius": "md" }
            }
          ]
        }
      }
      JSON
    doc = Garnet::UI::Declarative::Document.from_json(ui_json)
    score = "Score: 0"
    messages = Garnet::Localization::Messages.new("en", {"en" => {"hud.title" => "Garnet HUD"}})
    fired = [] of String

    ctx = Garnet::UI::Declarative::MountContext.new(
      fonts: u1_font_family,
      theme: theme,
      values: {"score" => Garnet::UI::ComputedTarget(String).new { score }.as(Garnet::UI::Target(String))},
      messages: messages,
      locale: "en",
      on_action: ->(action : String) { fired << action; nil }
    )
    root_entity, _scope = doc.instantiate(ctx)
    driver = Garnet::UI::TestDriver.new(root_entity, 400_f32, 300_f32, theme)
    begin
      driver.frame.accessibility.any? { |node| node.test_id == "hud-title" && node.label == "Garnet HUD" }.should be_true
      driver.frame.accessibility.any? { |node| node.test_id == "hud-score" && node.label == "Score: 0" }.should be_true
      driver.frame.accessibility.any? { |node| node.test_id == "hud-quest" && node.label == "Quest: Visit Map" }.should be_true

      # The bound value changes -> the label follows on the next layout
      score = "Score: 42"
      driver.refresh
      driver.frame.accessibility.any? { |node| node.test_id == "hud-score" && node.label == "Score: 42" }.should be_true

      # Click declarative button via TestDriver -> triggers action
      driver.click(test_id: "start-btn")
      fired.should eq(["game.start"])

      # Click rich-text link -> triggers action with link target
      quest_node = driver.frame.accessibility.find { |node| node.test_id == "hud-quest" }
      quest_node.should_not be_nil
      if qn = quest_node
        rich_label = qn.entity[Garnet::UI::RichCaption].label
        regions = rich_label.paragraph(qn.bounds.width).link_regions
        regions.size.should eq(1)
        _target, lx, ly, lw, lh = regions.first
        driver.pointer_click(qn.bounds.x + lx + lw * 0.5_f32, qn.bounds.y + ly + lh * 0.5_f32)
        fired.should eq(["game.start", "open:map"])
      end
    ensure
      driver.close
    end
  end

  it "raycasts 3D world rays onto WorldUI3D and dispatches button clicks" do
    clicked = false
    panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(
      layout: Garnet::Layout::Style.new(direction: :column, align: :stretch, justify: :center)
    ))
    btn = Garnet::UI::Widgets.button(
      Garnet::UI::Label.new("Interact", u1_font_family, 18),
      Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(grow: 1))
    )
    btn[Garnet::UI::Interactive].state.on(Garnet::UI::EventKind::Click) { |_| clicked = true }
    panel << btn

    world_ui = Garnet::UI::WorldUI3D.new(
      panel,
      pixel_width: 200_f32,
      pixel_height: 100_f32,
      world_width: 2_f32,
      world_height: 1_f32,
      position: Garnet::Math::Vec3.new(0_f32, 2_f32, -5_f32)
    )
    begin
      world_ui.layout
      # Ray pointing directly at the center of the quad at (0, 2, -5)
      hit = world_ui.pointer_click(
        Garnet::Math::Vec3.new(0_f32, 2_f32, 0_f32),
        Garnet::Math::Vec3.new(0_f32, 0_f32, -1_f32)
      )
      hit.should_not be_nil
      if h = hit
        h.distance.should be_close(5_f32, 0.001_f32)
        h.local_x.should be_close(100_f32, 0.5_f32)
        h.local_y.should be_close(50_f32, 0.5_f32)
      end
      clicked.should be_true

      # Ray missing the quad returns nil
      world_ui.raycast(
        Garnet::Math::Vec3.new(10_f32, 2_f32, 0_f32),
        Garnet::Math::Vec3.new(0_f32, 0_f32, -1_f32)
      ).should be_nil

      # Draw3D generation succeeds
      draw3d = world_ui.to_draw3d(Garnet::Graphics::Drawing.white)
      draw3d.material.unlit?.should be_true
    ensure
      world_ui.close
    end
  end
end

describe "Language-aware UI layout" do
  it "uses script before regional and language defaults and ignores extensions" do
    %w[ar-EG HE fa_IR ur zh-Arab ar-Arab-EG az_IR pa-PK-U-nu-latn en-Adlm ckb dv].each do |tag|
      Garnet::UI.writing_direction(tag).should eq(Garnet::Layout::WritingDirection::RTL)
    end
    %w[en fr-CA ar-Latn ar_Latn_EG pa-IN sd-IN az-Latn-IR en-x-arab pseudo unknown].each do |tag|
      Garnet::UI.writing_direction(tag).should eq(Garnet::Layout::WritingDirection::LTR)
    end
  end

  it "moves hit targets with translated controls without changing document order" do
    doc = Garnet::UI::Declarative::Document.from_json(<<-JSON)
      {"schema":"garnet-ui-v1","root":{"id":"bar","type":"row","style":{"padding_start":10},"children":[
        {"id":"go","type":"button","test_id":"first","locale_key":"go","action":"start","style":{"width":50,"margin_start":5}},
        {"id":"stay","type":"button","test_id":"second","text":"Wait","action":"wait","style":{"width":50}}
      ]}}
      JSON
    messages = Garnet::Localization::Messages.new("en", {"en" => {"go" => "Go"}})
    fired = [] of String
    {"ar" => 135_f32, "en" => 15_f32}.each do |tag, x|
      ctx = Garnet::UI::Declarative::MountContext.new(u1_font_family, locale: tag, messages: messages,
        on_action: ->(action : String) { fired << action; nil })
      entity, _scope = doc.instantiate(ctx)
      driver = Garnet::UI::TestDriver.new(entity, 200_f32, 40_f32)
      begin
        buttons = driver.frame.accessibility.select(&.test_id)
        buttons.map(&.test_id).should eq(["first", "second"])
        buttons.first.bounds.x.should eq(x)
        buttons.first.label.should eq("Go")
        driver.pointer_click(x + 10, 20_f32)
      ensure
        driver.close
      end
    end
    fired.should eq(["start", "start"])
  end

  it "inherits direction through a nested row and permits a fixed-direction subtree" do
    doc = Garnet::UI::Declarative::Document.from_json(<<-JSON)
      {"schema":"garnet-ui-v1","root":{"id":"outer","type":"column","children":[
        {"id":"bar","type":"row","children":[{"id":"a","type":"panel","style":{"width":20,"height":12}}]},
        {"id":"time","type":"row","style":{"writing_direction":"ltr"},"children":[{"id":"b","type":"panel","style":{"width":20,"height":12}}]}
      ]}}
      JSON
    entity, _scope = doc.instantiate(Garnet::UI::Declarative::MountContext.new(u1_font_family, writing_direction: :rtl))
    root = Garnet::UI::Root.new(entity)
    frame = root.layout(100_f32, 60_f32)
    frame.box(entity.children.first.children.first).x.should eq(80)
    frame.box(entity.children.last.children.first).x.should eq(0)
  ensure
    root.try &.close
  end

  it "rejects invalid directions and spacing before mounting" do
    [%({"writing_direction":"left"}), %({"padding_end":-1}), %({"margin_start":"near"})].each do |style|
      expect_raises(ArgumentError) { Garnet::UI::Declarative::StyleSpec.from_any(JSON.parse(style)) }
    end
  end
end

describe "Mirrored control geometry" do
  it "changes direction in place, preserving the text input's independent x and y insets" do
    field = Garnet::UI::TextField.new("", u1_font_family, 16_f32)
    layout = Garnet::Layout::Style.new(padding_start: 28, padding_end: 4, padding_top: 8)
    node = Garnet::UI::Widgets.text_field(field, Garnet::UI::Style.new(layout))
    root = Garnet::UI::Root.new(node)
    router = Garnet::UI::Router.new
    router.present(root.layout(180_f32, 40_f32))
    router.focus_entity(node).should be_true
    router.present(root.layout(180_f32, 40_f32))
    left = router.text_input_rect || fail("Missing LTR caret")
    router.present(root.layout(180_f32, 40_f32, writing_direction: :rtl))
    right = router.text_input_rect || fail("Missing RTL caret")
    left.x.should eq(right.x + 24)
    left.y.should eq(right.y)
    node[Garnet::UI::Box].insets.right.should eq(28)
  ensure
    root.try &.close
  end

  it "follows a rich link only within the painted text after logical padding" do
    actions = [] of String
    label = Garnet::UI::RichLabel.markup("<link=go>Open</link>", u1_font_family)
    style = Garnet::Layout::Style.new(writing_direction: :rtl, padding_end: 60, padding_top: 10)
    node = Garnet::UI::Widgets.rich_text(label, Garnet::UI::Style.new(style)) { |id| actions << id }
    driver = Garnet::UI::TestDriver.new(node, 180_f32, 48_f32)
    driver.pointer_click(6_f32, 16_f32)
    actions.should be_empty
    driver.pointer_click(66_f32, 16_f32)
    actions.should eq(["go"])
  ensure
    driver.try &.close
  end

  it "matches a mirrored slider's pointer axis and physical arrow keys" do
    layout = Garnet::Layout::Style.new(writing_direction: :rtl, padding_start: 20)
    slider = Garnet::UI::Widgets.slider(step: 0.1_f32, style: Garnet::UI::Style.new(layout))
    driver = Garnet::UI::TestDriver.new(slider, 120_f32, 40_f32)
    driver.pointer_click(20_f32, 20_f32)
    slider[Garnet::UI::Amount].value.should be_close(0.8_f32, 0.001)
    driver.key(:right)
    slider[Garnet::UI::Amount].value.should be_close(0.7_f32, 0.001)
    driver.key(:left)
    slider[Garnet::UI::Amount].value.should be_close(0.8_f32, 0.001)
  ensure
    driver.try &.close
  end
end
