require "garnet-ui"
require "garnet-ui-glfw"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "garnet-renderer-gl"
require "garnet-platform-glfw"

alias UI = Garnet::UI
alias L = Garnet::Layout
alias S = Garnet::Signals
alias G = Garnet::Graphics

font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
title = ->(text : String) { UI::Label.new(text, family, 16_f32) }
root = UI::Widgets.panel(UI::Style.new(layout: L::Style.new(padding: 18_f32, gap: 12_f32)))
root << UI::BoxStyle.new(fill: :background)
view = UI::Root.new(root)
router = UI::Router.new
toolbar = UI::Widgets.toolbar
root << toolbar
heading = UI::Widgets.label(UI::Label.new("Garnet UI", family, 25_f32), UI::Style.new(layout: L::Style.new(grow: 1_f32)))
heading << UI::Foreground.new(:foreground)
toolbar << heading

button_style = UI::Style.new(layout: L::Style.new(height: L::Length.points(34_f32), padding: 6_f32))
dialog_shown = S::State(Bool).new(false)
commands_shown = S::State(Bool).new(false)
commands = [
  UI::MenuAction.new(title.call("Use dark theme"), -> { view.theme = UI::Theme.dark; nil }),
  UI::MenuAction.new(title.call("Use light theme"), -> { view.theme = UI::Theme.light; nil }),
  UI::MenuAction.new(title.call("Show confirmation"), -> { dialog_shown.set(true); nil }),
]
{ {"Commands", commands_shown}, {"Dialog", dialog_shown} }.each do |text, state|
  action = UI::Widgets.button(title.call(text), button_style)
  action << UI::Foreground.new(:foreground)
  action << UI::BoxStyle.new(fill: :accent, radius: 6_f32)
  action[UI::Interactive].state.on(:click) { |event| event.defer { state.set(true); nil } }
  toolbar << action
end
UI::Widgets.command_palette(root, commands_shown, commands, family)

dialog = UI::Widgets.dialog(root, dialog_shown, 340_f32, 115_f32, label: "Confirmation")
message = UI::Widgets.label(title.call("Save these settings?"))
message << UI::Foreground.new(:foreground)
dialog << message
confirm = UI::Widgets.button(title.call("Save"), button_style)
confirm << UI::Foreground.new(:foreground)
confirm[UI::Interactive].state.on(:click) do |event|
  event.defer do
    dialog_shown.set(false)
    UI::Widgets.toast(root, title.call("Settings saved"))
    nil
  end
end
dialog << confirm

controls = UI::Widgets.scroll_view(L::Style.new(grow: 1_f32, gap: 6_f32, padding: 12_f32))
checked = S::State(Bool).new(false)
amount = S::State(Float32).new(0.6_f32)
controls << UI::Widgets.checkbox(checked, title.call("Enable hints"))
controls << UI::Widgets.switch(S::State(Bool).new(true), title.call("Sound"))
controls << UI::Widgets.slider(amount)
controls << UI::Widgets.progress(amount, label: "Volume")
controls << UI::Widgets.number_input(S::State(Float32).new(3_f32), family, minimum: 0_f32, maximum: 10_f32)
controls << UI::Widgets.text_field(UI::TextField.new("", family))
mode = UI::Widgets.select(root, [:windowed, :fullscreen], [title.call("Windowed"), title.call("Fullscreen")], S::State(Symbol).new(:windowed))
controls << mode
UI::Widgets.tooltip(root, mode, title.call("Choose display mode"), width: 200_f32)
controls << UI::Widgets.radio_group([:fast, :fine], [title.call("Fast"), title.call("Fine")], S::State(Symbol).new(:fine))
controls << UI::Widgets.toggle_group([:music, :voice], [title.call("Music"), title.call("Voice")], S::State(Set(Symbol)).new(Set{:music}))
controls << UI::Widgets.accordion(
  [title.call("Advanced"), title.call("About")],
  [UI::Widgets.label(title.call("Input settings")), UI::Widgets.label(title.call("Garnet’s retained flex layout"))],
  S::State(Int32?).new(nil)
)

table = UI::Widgets.panel(UI::Style.new(layout: L::Style.new(grow: 1_f32, padding: 12_f32)))
columns = [
  UI::TableColumn(Tuple(String, Int32)).new("Asset", ->(row : Tuple(String, Int32)) { row[0] }),
  UI::TableColumn(Tuple(String, Int32)).new("Size", ->(row : Tuple(String, Int32)) { "#{row[1]} KB" },
    ->(a : Tuple(String, Int32), b : Tuple(String, Int32)) { a[1] <=> b[1] }),
]
rows = Array.new(250) { |i| {"Material #{i.to_s.rjust(3, '0')}", (i * 13 % 173) + 5} }
table << UI::Widgets.data_table(rows, columns, family, height: 350_f32)

tree = UI::Widgets.tree([
  UI::TreeItem.new(:project, title.call("Project"), [
    UI::TreeItem.new(:scenes, title.call("Scenes")),
    UI::TreeItem.new(:models, title.call("Models")),
  ]),
], S::State(Symbol?).new(nil))

dock = UI::DockLayout.new([
  UI::DockPanel.new(:controls, title.call("Controls"), controls),
  UI::DockPanel.new(:table, title.call("Assets"), table),
  UI::DockPanel.new(:tree, title.call("Hierarchy"), tree),
])
root << dock.entity
dock.dock(:table, :controls, :right)
root << UI::Widgets.status_bar(title.call("Drag a tab to dock it. Resize with the divider."))

smoke = ENV["GARNET_UI_GALLERY_SMOKE"]? == "1"
frames = 0
Garnet::Platform::GLFWHost.open(920, 620, "Garnet UI Gallery", visible: !smoke) do |host|
  renderer = Garnet::OpenGL::Renderer.new
  input = UI::GLFWInput.new(host.window, router)
  previous = Time.instant
  begin
    until host.closed?
      host.poll_events
      now = Time.instant
      view.advance(now - previous)
      previous = now
      width, height = host.framebuffer_size
      logical_width, logical_height = host.window.size
      next unless width > 0 && height > 0 && logical_width > 0 && logical_height > 0
      frame = view.layout(logical_width.to_f32, logical_height.to_f32)
      input.present(frame)
      drawing = G::Drawing.record do |canvas|
        canvas.scale(width.to_f32 / logical_width, height.to_f32 / logical_height)
        canvas.draw(frame.drawing)
      end
      texture = renderer.render(drawing, G::RenderTarget.new(width, height))
      renderer.present(texture, width, height)
      host.swap_buffers
      frames += 1
      break if smoke && frames >= 3
    end
  ensure
    input.close
    renderer.close
  end
end
router.close
view.close
puts "Rendered #{frames} UI gallery frames" if smoke
