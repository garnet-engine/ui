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
