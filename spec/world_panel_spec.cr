require "spec"
require "../src/garnet-ui"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

private alias Panel = Garnet::UI::WorldUI3D
private alias PG = Garnet::Graphics
private alias PS = Garnet::Scene::Components
private alias PM = Garnet::Math

private def with_sign(&)
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  events = [] of String
  context = Garnet::UI::Declarative::MountContext.new(family, on_action: ->(key : String) { events << key; nil })
  doc = Garnet::UI::Declarative::Document.from_json(<<-JSON)
    {"schema":"garnet-ui-v1","root":{"type":"row","id":"sign","children":[
      {"type":"button","id":"left","text":"Port","action":"port","style":{"width":"50%"}},
      {"type":"button","id":"right","text":"Map","action":"map","style":{"width":"50%"}}]}}
    JSON
  panel = Panel.mount(doc, context, PG::RenderTarget.new(240, 120), world_width: 2_f32)
  world = Garnet::World.new
  registration = Panel.register(world)
  root = world.create
  camera = world.spawn(PS::Camera3D.orthographic(8), PS::Transform3D.new(0, 0, 6), parent: root)
  parent = world.spawn(PS::Transform3D.new(1, 0, 0, scale: PM::Vec3.new(2, 1, 1)), parent: root)
  sign = world.spawn(Panel::Component.new(panel), PS::Transform3D.new(0, 1, 0), parent: parent)
  scene = Garnet::Scene.new
  target = PG::RenderTarget.new(800, 600)
  draws = [] of Tuple(Garnet::Entity, PG::Draw3D)
  frame = scene.extract_3d(root, camera, target) { |owner, draw| draws << {owner, draw} }
  view = PG::ViewportProjection.new(PM::Rect.new(40_f32, 10_f32, 400_f32, 300_f32), frame)
  yield panel, sign, view, draws, events, scene, root, camera
ensure
  registration.try(&.close)
  panel.try(&.close)
end

describe Garnet::UI::WorldUI3D do
  it "extracts the mounted frame as a surface and picks both controls in a scaled scene and letterboxed viewport" do
    with_sign do |panel, sign, view, draws, events|
      draws.size.should eq(1)
      owner, draw = draws.first
      owner.should be(sign)
      surface = draw.surface || fail("no surface")
      surface.drawing.should be((panel.frame || fail("no UI frame")).drawing)
      surface.target.width.should eq(240)
      draw.material.casts_shadow?.should be_false
      draw.material.unlit?.should be_true
      left = view.project(PM::Vec3.new(0, 1, 0)) || fail("point outside camera")
      right = view.project(PM::Vec3.new(2, 1, 0)) || fail("point outside camera")
      input = Panel::PointerRouter.new
      hit = input.move(view, draws, *left) || fail("missing panel")
      hit.hit.local_x.should be_close(60, 0.01)
      hit.hit.local_y.should be_close(60, 0.01)
      input.down(view, draws, *left)
      input.up(view, draws, *left)
      input.down(view, draws, *right)
      input.up(view, draws, *right)
      events.should eq(%w[port map])
      input.move(view, draws, 0, 0).should be_nil
    end
  end

  it "cancels a pressed button when an opaque object moves in front, and ignores closed panels" do
    with_sign do |panel, _, view, draws, events|
      point = view.project(PM::Vec3.new(0, 1, 0)) || fail("point outside camera")
      input = Panel::PointerRouter.new
      input.down(view, draws, *point).should_not be_nil
      blocker = PG::Draw3D.new(PG::Mesh3D::UNIT_BOX, PM::Mat4.identity.translate(0, 1, 2))
      draws << {Garnet::Entity.new, blocker}
      input.up(view, draws, *point).should be_nil
      draws.pop
      input.up(view, draws, *point)
      events.should be_empty
      panel.close
      input.down(view, draws, *point).should be_nil
    end
  end

  it "uses the rendered pose for back faces and rejects old frames after a document replacement" do
    with_sign do |panel, sign, view, draws, _, scene, root, camera|
      point = view.project(PM::Vec3.new(0, 1, 0)) || fail("point outside camera")
      sign << PS::Transform3D.new(0, 1, 0, rotation: PM::Quaternion.axis_angle(PM::Vec3.new(0, 1, 0), Math::PI))
      refresh = -> {
        draws.clear
        scene.extract_3d(root, camera, view.target) { |owner, draw| draws << {owner, draw} }
      }
      refresh.call
      Panel.pick(view, draws, *point).should be_nil
      panel.double_sided = true
      refresh.call
      target = Panel.pick(view, draws, *point) || fail("back face not picked")
      target.hit.local_x.should be_close(180, 0.01)
      replacement = Panel.new(Garnet::UI::Widgets.panel, 240_f32, 120_f32)
      begin
        replacement.layout
        sign << Panel::Component.new(replacement)
        Panel.pick(view, draws, *point).should be_nil
      ensure
        replacement.close
      end
    end
  end

  it "selects the nearer panel in either draw order and cancels presses between owners" do
    with_sign do |_, sign, view, draws, events, scene, root, camera|
      point = view.project(PM::Vec3.new(0, 1, 0)) || fail("point outside camera")
      input = Panel::PointerRouter.new
      input.down(view, draws, *point).try(&.owner).should be(sign)
      front = Panel.new(Garnet::UI::Widgets.panel, 100_f32, 50_f32)
      begin
        overlay = Garnet::Entity.new
        overlay << Panel::Component.new(front)
        overlay << PS::Transform3D.new(0, 1, 2)
        root << overlay
        draws.clear
        scene.extract_3d(root, camera, view.target) { |owner, draw| draws << {owner, draw} }
        Panel.pick(view, draws, *point).try(&.owner).should be(overlay)
        Panel.pick(view, draws.reverse, *point).try(&.owner).should be(overlay)
        input.up(view, draws, *point).should be_nil
        events.should be_empty
        overlay << Panel::Component.new(front, interactive: false)
        Panel.pick(view, draws, *point).try(&.owner).should be(sign)
        input.blur
      ensure
        front.close
      end
    end
  end

  it "uses the camera-facing billboard matrix for input and culls a panel behind the camera" do
    with_sign do |_, sign, _, draws, _, scene, root, camera|
      sign << PS::Billboard3D.new
      camera << PS::Transform3D.look_at(PM::Vec3.new(6, 1, 0), PM::Vec3.new(1, 1, 0))
      target = PG::RenderTarget.new(800, 600)
      draws.clear
      frame = scene.extract_3d(root, camera, target) { |owner, draw| draws << {owner, draw} }
      view = PG::ViewportProjection.new(PM::Rect.new(0_f32, 0_f32, 800_f32, 600_f32), frame)
      hit = Panel.pick(view, draws, 400, 300) || fail("missing billboard")
      hit.hit.local_x.should be_close(120, 0.01)
      hit.hit.local_y.should be_close(60, 0.01)
      sign << PS::Transform3D.new(20, 1, 0)
      scene.extract_3d(root, camera, target).draws.should be_empty
    end
  end
end

describe "World UI under camera motion" do
  it "tracks the live projection through a dolly, cancels a stationary press and recovers after occlusion" do
    with_sign do |_, sign, view, draws, events, scene, root, camera|
      camera << PS::Camera3D.perspective(1.0)
      input = Panel::PointerRouter.new
      project = ->(x : Int32, z : Int32) {
        camera << PS::Transform3D.new(x, 1, z)
        draws.clear
        frame = scene.extract_3d(root, camera, view.target) { |owner, draw| draws << {owner, draw} }
        PG::ViewportProjection.new(PM::Rect.new(40.25_f32, 10.5_f32, 400.5_f32, 300.375_f32), frame)
      }
      port = PM::Vec3.new(0, 1, 0)
      first = project.call(0, 6)
      point = first.project(port) || fail("port outside camera")
      input.down(first, draws, *point).try(&.owner).should be(sign)
      last = first
      1.upto(8) do |step|
        last = project.call(step % 3, 6 + step)
        cursor = last.project(port) || fail("lost sign")
        hit = input.move(last, draws, *cursor) || fail("missed moving sign")
        hit.hit.local_x.should be_close(60, 0.02)
        hit.hit.local_y.should be_close(60, 0.02)
      end
      input.up(last, draws, *(last.project(port) || fail("lost port")))
      events.should eq(["port"])
      first = project.call(0, 6)
      input.down(first, draws, *point)
      last = project.call(2, 6)
      input.up(last, draws, *point)
      events.should eq(["port"])
      input.down(last, draws, *point)
      draws << {Garnet::Entity.new, PG::Draw3D.new(PG::Mesh3D::UNIT_BOX, PM::Mat4.identity.translate(2, 1, 2))}
      input.move(last, draws, *point).should be_nil
      last = project.call(2, 9)
      input.up(last, draws, *point)
      events.should eq(["port"])
      input.down(last, draws, *point)
      input.up(last, draws, *point)
      events.should eq(%w[port map])
    end
  end
end
