require "spec"
require "../src/garnet-ui"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias StyleUI = Garnet::UI
alias StyleLayout = Garnet::Layout

module StyleSheetSpec
  struct Button < Garnet::Component
  end

  struct Danger < Garnet::Component
  end

  RED   = Garnet::Color.new(1_f32, 0_f32, 0_f32, 1_f32)
  GREEN = Garnet::Color.new(0_f32, 1_f32, 0_f32, 1_f32)
  BLUE  = Garnet::Color.new(0_f32, 0_f32, 1_f32, 1_f32)
  GREY  = Garnet::Color.new(0.5_f32, 0.5_f32, 0.5_f32, 1_f32)

  def self.world_with(root : Garnet::Entity) : {Garnet::World, StyleUI::Root}
    world = Garnet::World.new
    world.adopt(root)
    view = StyleUI::Root.new(root)
    world.add_plugin(StyleUI::Systems.new(view))
    {world, view}
  end

  def self.fill(entity : Garnet::Entity) : StyleUI::Paint?
    entity[StyleUI::BoxStyle]?.try(&.fill)
  end

  def self.sheet : StyleUI::StyleSheet
    StyleUI.stylesheet do
      rule ".Button" { |style| style.box(fill: GREY).foreground(GREEN) }
      rule(".Button:hover", &.box(fill: BLUE))
      rule(".Button.Danger", &.foreground(RED))
      rule("#save", &.spacing(padding: 9))
    end
  end
end

private alias S = StyleSheetSpec

describe "UI.selector" do
  it "turns CSS-style strings into selectors with real types" do
    selector = StyleUI.selector("#save.StyleSheetSpec::Button.StyleSheetSpec::Danger:hover")
    selector.id.should eq("save")
    selector.requirements.map(&.type).should eq([S::Button.name, S::Danger.name, StyleUI::Hovered.name])
    selector.specificity.should eq(130)
    StyleUI.selector(":selected").requirements.map(&.type).should eq([StyleUI::Current.name])
    StyleUI.selector(".StyleUI::Dialog").requirements.map(&.type).should eq([StyleUI::Dialog.name])

    entity = Garnet::Entity.new
    entity << S::Button.new
    entity << StyleUI::ElementId.new("save")
    selector.matches?(entity).should be_false
    entity << S::Danger.new
    entity << StyleUI::Hovered.new
    selector.matches?(entity).should be_true
    StyleUI::Selector.new(components: {S::Button}).matches?(entity).should be_true
  end
end

describe StyleUI::StyleSheet do
  it "adds what matching rules call for, follows state, and leaves components set by hand" do
    root = StyleUI::Widgets.panel
    root << StyleUI::Styles.new(S.sheet)
    button = StyleUI::Widgets.panel
    button << S::Button.new
    custom = StyleUI::Widgets.panel
    custom << S::Button.new
    custom << StyleUI::BoxStyle.new(fill: S::RED) # set by hand
    root << button
    root << custom
    world, view = S.world_with(root)

    world.frame(0.1)
    S.fill(button).should eq(S::GREY)
    button[StyleUI::Foreground]?.try(&.color).should eq(S::GREEN)
    S.fill(custom).should eq(S::RED)
    custom[StyleUI::Foreground]?.try(&.color).should eq(S::GREEN) # missing, so added

    button << StyleUI::Hovered.new
    world.frame(0.1)
    S.fill(button).should eq(S::BLUE)
    button.delete(StyleUI::Hovered)
    world.frame(0.1)
    S.fill(button).should eq(S::GREY)

    # More specific wins; removing the marker restores the general rule.
    button << S::Danger.new
    world.frame(0.1)
    button[StyleUI::Foreground]?.try(&.color).should eq(S::RED)
    button.delete(S::Danger)
    world.frame(0.1)
    button[StyleUI::Foreground]?.try(&.color).should eq(S::GREEN)

    # No longer matching anything: what the sheet added goes.
    button.delete(S::Button)
    world.frame(0.1)
    button[StyleUI::BoxStyle]?.should be_nil
    button[StyleUI::Foreground]?.should be_nil
  ensure
    view.try &.close
  end

  it "cascades nested sheets, inner first, unless a sheet is isolated" do
    outer = StyleUI::Widgets.panel
    outer << StyleUI::Styles.new(S.sheet)
    inner = StyleUI::Widgets.panel
    inner << StyleUI::Styles.new(StyleUI.stylesheet { rule(".StyleSheetSpec::Button", &.box(fill: S::RED)) })
    nested = StyleUI::Widgets.panel
    nested << S::Button.new
    inner << nested
    island = StyleUI::Widgets.panel
    island << StyleUI::Styles.new(StyleUI::StyleSheet.new, isolated: true)
    stranded = StyleUI::Widgets.panel
    stranded << S::Button.new
    island << stranded
    outer << inner
    outer << island
    world, view = S.world_with(outer)

    world.frame(0.1)
    S.fill(nested).should eq(S::RED)                              # the inner sheet wins
    nested[StyleUI::Foreground]?.try(&.color).should eq(S::GREEN) # the outer still applies
    stranded[StyleUI::BoxStyle]?.should be_nil                    # isolated from the outer


  ensure
    view.try &.close
  end

  it "sets spacing over the layout, and interaction states from the router" do
    family = Garnet::Text::FontFamily.new([Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS)).as(Garnet::Text::Font)])
    root = StyleUI::Widgets.panel
    root << StyleUI::Styles.new(S.sheet)
    button = StyleUI::Widgets.button(StyleUI::Label.new("Save", family))
    button << S::Button.new
    button << StyleUI::ElementId.new("save")
    root << button
    world, view = S.world_with(root)
    router = StyleUI::Router.new

    world.frame(0.1)
    frame = view.layout(200_f32, 100_f32)
    router.present(frame)
    button[StyleUI::Spacing]?.try(&.padding).should eq(9_f32)
    frame.box(button).height.should be > 2 * 9

    box = frame.box(button)
    router.move(box.x + 1, box.y + 1)
    world.frame(0.1)
    button[StyleUI::Hovered]?.should_not be_nil
    S.fill(button).should eq(S::BLUE)
    router.move(-5_f32, -5_f32)
    world.frame(0.1)
    button[StyleUI::Hovered]?.should be_nil
    router.close
  ensure
    view.try &.close
  end

  it "gives the built-in widgets the standard look, by marker and state" do
    family = Garnet::Text::FontFamily.new([Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS)).as(Garnet::Text::Font)])
    root = StyleUI::Widgets.panel
    theme = StyleUI::Theme.dark
    root << StyleUI::Styles.new(StyleUI::StyleSheet.standard(theme))
    first = StyleUI::Widgets.panel
    second = StyleUI::Widgets.panel
    dock = StyleUI::DockLayout.new([
      StyleUI::DockPanel.new(:first, StyleUI::Label.new("First", family), first),
      StyleUI::DockPanel.new(:second, StyleUI::Label.new("Second", family), second),
    ])
    root << dock.entity
    pill = StyleUI::Widgets.badge(StyleUI::Label.new("New", family))
    root << pill
    world, view = S.world_with(root)
    world.frame(0.1)

    tabs = [] of Garnet::Entity
    world.query(StyleUI::Tab) { |entity, _| tabs << entity }
    active = tabs.find! { |tab| tab[StyleUI::Current]? }
    S.fill(active).should eq(theme.color(:accent))
    S.fill(tabs.find! { |tab| tab != active }).should eq(theme.color(:surface))
    S.fill(pill).should eq(theme.color(:accent))
    StyleUI::StyleSheet.light.rules.size.should eq(StyleUI::StyleSheet.dark.rules.size)
  ensure
    view.try &.close
  end
end
