require "garnet-ui"
require "garnet-renderer-gl"
require "garnet-platform-glfw"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"

alias G = Garnet::Graphics
alias UI = Garnet::UI
alias Layout = Garnet::Layout

family = Garnet::Text::FontFamily.new([Garnet::Text::HarfBuzzFont.new(
  Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS)).as(Garnet::Text::Font)])
world = Garnet::World.new
panel = UI::Widgets.scroll_view(Layout::Style.new(padding: 20_f32, gap: 8_f32))
panel << UI::Style.new(layout: panel[UI::Style].layout,
  background: Garnet::Color.new(0.035_f32, 0.055_f32, 0.09_f32, 1_f32))
10.times do |index|
  style = UI::Style.new(layout: Layout::Style.new(height: Layout::Length.points(48), shrink: 0_f32, padding: 10_f32),
    background: Garnet::Color.new(0.08_f32, 0.19_f32, 0.27_f32, 1_f32), clip: true)
  item = UI::Widgets.button(UI::Label.new("Item #{index + 1}", family), style)
  item[UI::Interactive].state.on(:click) do |_event|
    item << UI::Style.new(layout: style.layout, background: Garnet::Color.new(0.1_f32, 0.4_f32, 0.26_f32, 1_f32), clip: true)
  end
  panel << item
end

world.adopt(panel)
root = UI::Root.new(panel)
router = UI::Router.new
smoke = ENV["GARNET_SCROLL_SMOKE"]? == "1"
Garnet::Platform::GLFWHost.open(400, 280, "Garnet • Scroll view", visible: !smoke) do |host|
  renderer = Garnet::OpenGL::Renderer.new
  begin
    host.window.on_cursor_position { |x, y| router.move(x.to_f32, y.to_f32) }
    host.window.on_mouse_button do |button, action, _mods|
      if button == GLFW::MouseButton::Button1
        x, y = host.window.cursor_position
        router.move(x.to_f32, y.to_f32)
        router.down if action.press?
        router.up if action.release?
      end
    end
    host.window.on_scroll do |_horizontal, vertical|
      x, y = host.window.cursor_position
      router.wheel(x.to_f32, y.to_f32, (-vertical * 36).to_f32)
    end
    frames = 0
    world.schedule.add(:input) { |_, _| host.poll_events }
    last = Time.instant
    until host.closed?
      now = Time.instant
      world.schedule.advance((now - last).total_seconds.to_f32)
      last = now
      break if host.closed?
      width, height = host.framebuffer_size
      logical_width, logical_height = host.window.size
      next unless width > 0 && height > 0 && logical_width > 0 && logical_height > 0
      frame = root.layout(logical_width.to_f32, logical_height.to_f32)
      drawing = G::Drawing.record do |canvas|
        canvas.scale(width.to_f32 / logical_width, height.to_f32 / logical_height)
        canvas.draw(frame.drawing)
      end
      output = renderer.render(drawing, G::RenderTarget.new(width, height))
      renderer.present(output, width, height)
      host.swap_buffers
      router.present(frame)
      renderer.collect
      frames += 1
      if smoke && frames == 1
        raise "Scroll input did not reach the view" unless router.wheel(40_f32, 40_f32, 180_f32) == 180_f32
      elsif smoke
        raise "Scrolled scene was not published" unless panel[UI::Scroll].position.offset == 180_f32
        puts "Presented two scroll frames with a 180-point wheel offset"
        break
      end
    end
  ensure
    host.window.clear_scroll_callback
    host.window.clear_mouse_button_callback
    host.window.clear_cursor_position_callback
    router.close
    root.close
    renderer.close
  end
end
