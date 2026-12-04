require "garnet-ui"
require "garnet-ui-glfw"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "garnet-renderer-gl"
require "garnet-platform-glfw"

alias UI = Garnet::UI
alias L = Garnet::Layout
alias G = Garnet::Graphics

font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
title = ->(text : String) { UI::Label.new(text, family, 16_f32) }
root = UI::Widgets.panel(UI::Style.new(layout: L::Style.new(padding: 18_f32, gap: 12_f32)))
root << UI::BoxStyle.new(fill: :background)
view = UI::Root.new(root)
router = UI::Router.new

# Overlays attach to the root, so they come first; the builder then spawns
# the visible tree under the root in reading order.
dialog = UI::Widgets.dialog(root, 340_f32, 115_f32, label: "Confirmation")
commands = [
  UI::MenuAction.new(title.call("Use dark theme"), -> { view.theme = UI::Theme.dark; nil }),
  UI::MenuAction.new(title.call("Use light theme"), -> { view.theme = UI::Theme.light; nil }),
  UI::MenuAction.new(title.call("Show confirmation"), -> { dialog << UI::Shown.new(true); nil }),
]
palette = UI::Widgets.command_palette(root, commands, family)

# A template: a toolbar action that opens *target*.
def open_button(gui : UI::Builder, text : String, target : Garnet::Entity) : Garnet::Entity
  gui.button(text, foreground: :foreground, box: UI::BoxStyle.new(fill: :accent, radius: 6_f32), height: 34, padding: 6) do |event|
    event.defer { target << UI::Shown.new(true); nil }
  end
end

UI.build(dialog, family, text_size: 16) do |gui|
  gui.label("Save these settings?", foreground: :foreground)
  gui.button("Save", foreground: :foreground, height: 34, padding: 6) do |event|
    event.defer do
      dialog << UI::Shown.new(false)
      UI::Widgets.toast(root, title.call("Settings saved"))
      nil
    end
  end
end

controls = UI.build(family, text_size: 16) do |gui|
  gui.scroll(grow: 1, gap: 6, padding: 12) do
    gui.checkbox("Enable hints")
    gui.switch("Sound", checked: true)
    volume = gui.slider(0.6)
    # The progress bar follows the slider's `Amount` through a field binding.
    gui.add(UI::Widgets.progress(0.6_f32, label: "Volume"), bind: UI::Bind.value(UI::Amount, UI.field(volume, UI::Amount, value)))
    gui.add(UI::Widgets.number_input(3_f32, family, minimum: 0_f32, maximum: 10_f32))
    gui.text_field
    mode = gui.add(UI::Widgets.select(root, [title.call("Windowed"), title.call("Fullscreen")]))
    UI::Widgets.tooltip(root, mode, title.call("Choose display mode"), width: 200_f32)
    gui.add(UI::Widgets.radio_group([title.call("Fast"), title.call("Fine")], selected: 1))
    gui.add(UI::Widgets.toggle_group([title.call("Music"), title.call("Voice")], selected: [0]))
    gui.add(UI::Widgets.accordion(
      [title.call("Advanced"), title.call("About")],
      [UI::Widgets.label(title.call("Input settings")), UI::Widgets.label(title.call("Garnet’s retained flex layout"))]
    ))
  end
end

columns = [
  UI::TableColumn(Tuple(String, Int32)).new("Asset", ->(row : Tuple(String, Int32)) { row[0] }),
  UI::TableColumn(Tuple(String, Int32)).new("Size", ->(row : Tuple(String, Int32)) { "#{row[1]} KB" },
    ->(a : Tuple(String, Int32), b : Tuple(String, Int32)) { a[1] <=> b[1] }),
]
rows = Array.new(250) { |i| {"Material #{i.to_s.rjust(3, '0')}", (i * 13 % 173) + 5} }
table = UI.build(family) do |gui|
  gui.panel(grow: 1, padding: 12) { gui.add(UI::Widgets.data_table(rows, columns, family, height: 350_f32)) }
end

tree = UI::Widgets.tree([
  UI::TreeItem.new(:project, title.call("Project"), [
    UI::TreeItem.new(:scenes, title.call("Scenes")),
    UI::TreeItem.new(:models, title.call("Models")),
  ]),
])

dock = UI::DockLayout.new([
  UI::DockPanel.new(:controls, title.call("Controls"), controls),
  UI::DockPanel.new(:table, title.call("Assets"), table),
  UI::DockPanel.new(:tree, title.call("Hierarchy"), tree),
])
dock.dock(:table, :controls, :right)

UI.build(root, family, text_size: 16) do |gui|
  gui.add(UI::Widgets.toolbar) do
    gui.label("Garnet UI", size: 25, foreground: :foreground, grow: 1)
    open_button(gui, "Commands", palette)
    open_button(gui, "Dialog", dialog)
  end
  gui.add(dock.entity)
  gui.add(UI::Widgets.status_bar(title.call("Drag a tab to dock it. Resize with the divider.")))
end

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
