require "garnet-ui"

root = Garnet::UI::Widgets.panel
button = Garnet::UI::Widgets.button(style: Garnet::UI::Style.new(layout: Garnet::Layout::Style.new(height: Garnet::Layout::Length.points(30))))
root << button
ui = Garnet::UI::Root.new(root)
router = Garnet::UI::Router.new
button[Garnet::UI::Interactive].state.on(:click) { |_event| puts "Activated without a window, renderer or font provider" }
router.present(ui.layout(200_f32, 100_f32))
router.tab
router.activate
router.close
ui.close
