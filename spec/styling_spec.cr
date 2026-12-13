require "spec"
require "../src/garnet-ui"

alias StyledUI = Garnet::UI
alias StyledLayout = Garnet::Layout

it "clips hit testing at rounded corners and exposes presented bounds and semantics" do
  root = StyledUI::Widgets.panel
  button = StyledUI::Widgets.button(style: StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40), height: StyledLayout::Length.points(40)),
    clip: true))
  button << StyledUI::BoxStyle.new(fill: :accent, radius: 16_f32)
  button << StyledUI::Semantics.new(:button, "Accept", test_id: "accept")
  bounds = StyledUI::Bounds.new
  button << bounds
  root << button
  ui = StyledUI::Root.new(root, theme: StyledUI::Theme.new({:accent => Garnet::Color::WHITE}))
  router = StyledUI::Router.new
  clicks = 0
  button[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  frame = ui.layout(100_f32, 100_f32)
  frame.find(role: :button, test_id: "accept").should eq([button])
  button[StyledUI::Bounds].rect.not_nil!.width.should eq(40)
  router.present(frame)
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(0)
  router.move(20_f32, 20_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end

it "uses authored corner radii for both paint and pointer clipping" do
  root = StyledUI::Widgets.panel
  node = StyledUI::Widgets.button(style: StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40_f32), height: StyledLayout::Length.points(40_f32)),
    clip: true))
  node << StyledUI::BoxStyle.new(fill: Garnet::Color::WHITE, corners: {18_f32, 0_f32, 0_f32, 0_f32})
  child = StyledUI::Widgets.button(style: StyledUI::Style.new(layout: StyledLayout::Style.new(grow: 1_f32)))
  node << child
  root << node
  clicks = 0
  child[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  ui = StyledUI::Root.new(root)
  router = StyledUI::Router.new
  router.present(ui.layout(100_f32, 100_f32))
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(0)
  router.move(39_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end

it "can clip children to square bounds inside a rounded decoration" do
  root = StyledUI::Widgets.panel
  node = StyledUI::Widgets.panel(StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(40_f32), height: StyledLayout::Length.points(40_f32)),
    clip: true, rounded_clip: false))
  node << StyledUI::BoxStyle.new(fill: Garnet::Color::WHITE, radius: 16_f32)
  child = StyledUI::Widgets.button(style: StyledUI::Style.new(layout: StyledLayout::Style.new(grow: 1_f32)))
  node << child
  root << node
  clicks = 0
  child[StyledUI::Interactive].state.on(:click) { |_event| clicks += 1 }
  ui = StyledUI::Root.new(root)
  router = StyledUI::Router.new
  router.present(ui.layout(100_f32, 100_f32))
  node[Garnet::Graphics::Components::Clip].primitive.should be_a(Garnet::Graphics::RectangleClip)
  router.move(1_f32, 1_f32)
  router.down
  router.up
  clicks.should eq(1)
ensure
  router.try &.close
  ui.try &.close
end

it "reuses cached rounded box meshes and paths across layouts with unchanged geometry" do
  root = StyledUI::Widgets.panel
  node = StyledUI::Widgets.panel(StyledUI::Style.new(
    layout: StyledLayout::Style.new(width: StyledLayout::Length.points(64_f32), height: StyledLayout::Length.points(28_f32))))
  node << StyledUI::BoxStyle.new(
    fill: Garnet::Color::WHITE,
    radius: 6_f32,
    border: StyledUI::Border.new(1_f32, Garnet::Color::BLACK))
  root << node
  ui = StyledUI::Root.new(root)
  meshes_of = ->(drawing : Garnet::Graphics::Drawing) {
    result = [] of Garnet::Graphics::Mesh
    stack = [drawing]
    while current = stack.pop?
      current.each do |op|
        case op
        when Garnet::Graphics::PrimitiveOp
          op.primitive.each_draw(0.25) { |draw| result << draw.mesh }
        when Garnet::Graphics::PictureOp
          stack << op.content
        end
      end
    end
    result
  }
  first_meshes = meshes_of.call(ui.layout(100_f32, 100_f32).drawing)
  second_meshes = meshes_of.call(ui.layout(100_f32, 100_f32).drawing)
  first_meshes.size.should eq(2)
  second_meshes.size.should eq(2)
  first_meshes[0].positions.same?(second_meshes[0].positions).should be_true
  first_meshes[0].indices.same?(second_meshes[0].indices).should be_true
  first_meshes[1].positions.same?(second_meshes[1].positions).should be_true
ensure
  ui.try &.close
end

it "ends each solid border at the same diagonal joins as a painted square box" do
  edge = StyledUI::Border.new(4_f32, Garnet::Color::WHITE)
  {
    {StyledUI::BoxStyle.new(top: edge), {20.0, 2.0}, {0.5, 2.0}},
    {StyledUI::BoxStyle.new(right: edge), {38.0, 12.0}, {38.0, 0.5}},
    {StyledUI::BoxStyle.new(bottom: edge), {20.0, 22.0}, {0.5, 22.0}},
    {StyledUI::BoxStyle.new(left: edge), {2.0, 12.0}, {2.0, 0.5}},
  }.each do |style, middle, corner|
    root = StyledUI::Widgets.panel
    root << style
    view = StyledUI::Root.new(root)
    begin
      paths = [] of Garnet::Vector::Path
      stack = [view.layout(40_f32, 24_f32).drawing]
      while drawing = stack.pop?
        drawing.each do |op|
          case op
          when Garnet::Graphics::PictureOp
            stack << op.content
          when Garnet::Graphics::PrimitiveOp
            if shape = op.primitive.as?(Garnet::Vector::Shape)
              paths << shape.path
            end
          end
        end
      end
      paths.size.should eq(1)
      paths.first.contains?(*middle).should be_true
      paths.first.contains?(*corner).should be_false
      paths.first.contains?(20.0, 12.0).should be_false
    ensure
      view.close
    end
  end
end
