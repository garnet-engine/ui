require "spec"
require "../src/garnet-ui"
require "../src/garnet-ui/plugin"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private def msdf_test_family : Garnet::Text::FontFamily
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
end

private def contains_msdf_effect?(drawing : Garnet::Graphics::Drawing) : Bool
  drawing.each do |op|
    case op
    when Garnet::Graphics::PrimitiveOp
      found = false
      op.primitive.each_draw { |draw| found = true if draw.material.effect.is_a?(Garnet::Graphics::MsdfTextEffect) }
      return true if found
    when Garnet::Graphics::EffectsOp
      return true if op.chain.effects.any?(Garnet::Graphics::MsdfTextEffect) || contains_msdf_effect?(op.content)
    when Garnet::Graphics::PictureOp, Garnet::Graphics::LayerOp, Garnet::Graphics::RectangleClipOp
      return true if contains_msdf_effect?(op.content)
    end
  end
  false
end

private def count_vertices(drawing : Garnet::Graphics::Drawing) : Int32
  total = 0
  drawing.each do |op|
    case op
    when Garnet::Graphics::PrimitiveOp
      op.primitive.each_draw { |draw| total += draw.mesh.vertex_count }
    when Garnet::Graphics::PictureOp
      total += count_vertices(op.content)
    when Garnet::Graphics::LayerOp
      total += count_vertices(op.content)
    when Garnet::Graphics::RectangleClipOp
      total += count_vertices(op.content)
    when Garnet::Graphics::EffectsOp
      total += count_vertices(op.content)
    end
  end
  total
end

describe "UI MSDF text, NinePatch BoxStyle, and IME caret rect" do
  it "renders Label and RichLabel through Text::MsdfAtlas when configured on Root" do
    family = msdf_test_family
    cache = Garnet::UI::MsdfAtlasCache.new(glyph_size: 24, px_range: 4_f32, atlas_width: 256, atlas_height: 256)

    label = Garnet::UI::Label.new("Hello MSDF", family, 18_f32)
    rich = Garnet::UI::RichLabel.markup("Score: [b]42[/b]", family, 18_f32)

    panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(Garnet::Layout::Style.new(direction: Garnet::Layout::Direction::Column)))
    panel << Garnet::UI::Widgets.label(label)
    panel << Garnet::UI::Widgets.rich_text(rich)

    ui = Garnet::UI::Root.new(panel, msdf_atlas: cache)
    frame = ui.layout(300_f32, 120_f32)
    contains_msdf_effect?(frame.drawing).should be_true
    cache.glyph_count.should be > 0
    ui.close
  end

  it "draws a 9-slice mesh for BoxStyle#nine_patch" do
    texture = Garnet::Graphics::Texture.new(Garnet::Graphics::Image.new(16, 16, Bytes.new(16 * 16 * 4, 255_u8)))
    patch = Garnet::Graphics::NinePatch.new(Garnet::Graphics::TextureRegion.new(texture), 4, 4, 4, 4)

    box = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(Garnet::Layout::Style.new(width: 120_f32, height: 48_f32)))
    box << Garnet::UI::BoxStyle.new(nine_patch: patch, fill: Garnet::Color::WHITE)

    ui = Garnet::UI::Root.new(box)
    frame = ui.layout(200_f32, 100_f32)
    count_vertices(frame.drawing).should eq(16)
    ui.close
  end

  it "exposes Router#text_input_rect for focused text fields and updates with caret position" do
    family = msdf_test_family
    field = Garnet::UI::TextField.new("", family, 16_f32)
    node = Garnet::UI::Widgets.text_field(field, Garnet::UI::Style.new(Garnet::Layout::Style.new(width: 200_f32, height: 32_f32, padding: 6_f32)))
    panel = Garnet::UI::Widgets.panel(Garnet::UI::Style.new(Garnet::Layout::Style.new(padding: 20_f32)))
    panel << node

    ui = Garnet::UI::Root.new(panel)
    router = Garnet::UI::Router.new
    router.present(ui.layout(300_f32, 100_f32))
    router.text_input_rect.should be_nil

    router.focus_entity(node).should be_true
    router.present(ui.layout(300_f32, 100_f32))
    initial = router.text_input_rect
    initial.should_not be_nil
    if rect = initial
      rect.x.should be >= 20_f32
      rect.y.should be >= 20_f32
      rect.height.should be > 0_f32
    end

    router.text_input("hello").should be_true
    router.present(ui.layout(300_f32, 100_f32))
    after = router.text_input_rect
    after.should_not be_nil
    if first = initial
      if moved = after
        moved.x.should be > first.x
      end
    end

    router.blur
    router.text_input_rect.should be_nil
    ui.close
  end
end

it "routes device composition to the focused field without prematurely editing it" do
  world = Garnet::World.new
  input = world.add_plugin(Garnet::Input::Plugin.new(tick_mode: :frame))
  field = Garnet::UI::TextField.new("port", msdf_test_family)
  node = Garnet::UI::Widgets.text_field(field)
  world.add_resource(Garnet::Scene::Screen.new(400, 300, 2))
  ui = world.add_plugin(Garnet::UI::Plugin.new(node))
  world.frame(0_f32)
  ui.router.focus_entity(node).should be_true
  field.buffer.select(0, 4)
  input.devices.text_preedit("に")
  input.devices.text_preedit("にほん")
  world.frame(0_f32)
  field.buffer.display.should eq("にほん")
  field.buffer.text.should eq("port")
  input.devices.text_preedit("")
  world.frame(0_f32)
  field.buffer.selection.should eq(0...4)
  input.devices.text_preedit("にほん")
  input.devices.text("日本")
  world.frame(0_f32)
  field.buffer.text.should eq("日本")
  field.buffer.composition.should be_nil
  input.devices.text.should be_empty
ensure
  world.try &.close
end
