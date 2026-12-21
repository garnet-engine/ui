require "spec"
require "../src/garnet-ui/testing"

private alias SliderUI = Garnet::UI

describe "slider pointer mapping" do
  it "round trips a logical position through a translated mirrored track with asymmetric padding" do
    layout = Garnet::Layout::Style.new(writing_direction: :rtl, padding_start: 20)
    slider = SliderUI::Widgets.slider(step: 0.1_f32, style: SliderUI::Style.new(layout))
    slider << Garnet::Scene::Components::Transform.new(x: 5_f32)
    driver = SliderUI::TestDriver.new(slider, 120_f32, 40_f32)
    frame = driver.frame
    point = frame.slider_point(slider, 0.8_f32) || fail("Missing track")
    point[0].should be_close(25_f32, 0.001)
    point[1].should eq(20)
    frame.pointer_target(*point).should be(slider)
    (frame.slider_position(slider, *point) || fail("Missing fraction"))[0].should be_close(0.8_f32, 0.001)
    driver.pointer_click(*point)
    slider[SliderUI::Amount].value.should be_close(0.8_f32, 0.001)
    (frame.slider_position(slider, -40_f32, 20_f32) || fail("Missing track"))[0].should be_close(1.45_f32, 0.001)
    (frame.slider_position(slider, 180_f32, 20_f32) || fail("Missing track"))[0].should be_close(-0.75_f32, 0.001)
    outside = frame.slider_position(slider, 25_f32, 60_f32) || fail("Missing track")
    outside[1].should eq(1.5_f32)
    projected = frame.slider_point(slider, *outside) || fail("Missing point")
    projected[1].should eq(60)
    frame.pointer_target(*projected).should be_nil
    frame.slider_point(slider, Float32::NAN).should be_nil
    frame.slider_position(slider, Float32::INFINITY, 0_f32).should be_nil
  ensure
    driver.try &.close
  end

  it "separates track geometry from the actual hit target and rejects stale controls" do
    root = SliderUI::Widgets.panel
    slider = SliderUI::Widgets.slider(style: SliderUI::Style.new(Garnet::Layout::Style.new(width: 160, height: 40)))
    cover = SliderUI::Widgets.button(style: SliderUI::Style.new(Garnet::Layout::Style.new(absolute: true, width: 80, height: 40)))
    root << slider
    root << cover
    driver = SliderUI::TestDriver.new(root, 160_f32, 40_f32)
    frame = driver.frame
    frame.pointer_target(*(frame.slider_point(slider, 0.25_f32) || fail("Missing track"))).should be(cover)
    frame.pointer_target(*(frame.slider_point(slider, 0.75_f32) || fail("Missing track"))).should be(slider)
    frame.slider_point(cover, 0.5_f32).should be_nil
    slider.kill!
    frame.slider_point(slider, 0.5_f32).should be_nil
    frame.pointer_target(120_f32, 20_f32).should be_nil
  ensure
    driver.try &.close
  end
end
