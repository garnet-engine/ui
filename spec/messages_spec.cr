require "spec"
require "../src/garnet-ui"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

it "reflows and paints a retained localized caption when its locale changes" do
  messages = Garnet::UI::Messages.new("en", {
    "en" => {"go" => "Go"},
    "fr" => {"go" => "Aller au prochain village"},
  })
  locale = Garnet::Signals::State.new("en")
  text = Garnet::Signals::Computed.new { messages.format(locale.get, "go") }
  font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
  family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
  root = Garnet::UI::Widgets.panel
  entity = Garnet::UI::Components.mount(root) do |scope|
    Garnet::UI::Widgets.label(scope, text, family)
  end
  ui = Garnet::UI::Root.new(root)
  short = ui.layout(80_f32, 200_f32)
  short.find(role: :text, label: "Go").should eq([entity])

  locale.set("fr")
  long = ui.layout(80_f32, 200_f32)
  long.find(role: :text, label: "Aller au prochain village").should eq([entity])
  long.box(entity).height.should be > short.box(entity).height
  painted = entity[Garnet::Graphics::Components::Picture].drawing.last.as(Garnet::Graphics::PictureOp)
  painted.content.same?(entity[Garnet::UI::Caption].label.drawing(long.box(entity).width)).should be_true

  ui.close
  locale.set("en")
  entity[Garnet::UI::Caption].label.text.should eq("Aller au prochain village")
end
