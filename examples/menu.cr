require "garnet-ui"
require "garnet-animation"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "garnet-renderer-gl"
require "garnet-platform-glfw"

alias UI = Garnet::UI
alias Layout = Garnet::Layout

# Application-owned animation; widgets and the layout engine own no clock.
class ButtonAnimation
  @value : Garnet::Signals::State(Float32) = Garnet::Signals::State.new(0_f32)
  @tween : Garnet::Animation::Tween(Float32)?
  @target = 0_f32

  def initialize(@entity : Garnet::Entity, @style : UI::Style)
  end

  def advance(delta : Time::Span)
    state = @entity[UI::Interactive].state
    target = state.pressed.get ? 1_f32 : (state.hovered.get ? 0.65_f32 : (state.focused.get ? 0.35_f32 : 0_f32))
    if target != @target
      @target = target
      @tween = Garnet::Animation::Tween(Float32).new(@value, @value.get, target, 120.milliseconds) { |from, to, amount| from + (to - from)*amount.to_f32 }
    end
    @tween.try(&.advance(delta))
    base = Garnet::Color.new(0.08_f32, 0.14_f32, 0.24_f32, 1_f32)
    highlight = Garnet::Color.new(0.14_f32, 0.4_f32, 0.54_f32, 1_f32)
    @entity << UI::Style.new(@style.layout, base.lerp(highlight, @value.get), clip: true)
    @entity << Garnet::Scene::Components::Transform.new(x: @value.get*2_f32)
  end
end

font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
family = Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)])
root = UI::Widgets.panel(UI::Style.new(layout: Layout::Style.new(padding: 28_f32, gap: 16_f32),
  background: Garnet::Color.new(0.018_f32, 0.028_f32, 0.045_f32, 1_f32), clip: true))
root << UI::Widgets.label(UI::Label.new("GARNET / PLAY", family, 30_f32))
root << UI::Widgets.label(UI::Label.new("A code-first menu. Resize the window, hover and click a button, or use Tab and Enter. Layout, input and animation share ordinary scene entities.", family, 16_f32))
row = UI::Widgets.panel(UI::Style.new(layout: Layout::Style.new(direction: :row, wrap: true, gap: 12_f32)))
root << row
status = UI::Widgets.label(UI::Label.new("Ready. All game behavior stays in Crystal.", family, 16_f32))
root << status
ui = UI::Root.new(root)
router = UI::Router.new
animations = [] of ButtonAnimation
buttons = [] of Garnet::Entity
activations = 0
smoke = ENV["GARNET_UI_SMOKE"]? == "1"
benchmark_frames = ENV["GARNET_UI_BENCHMARK_FRAMES"]?.try(&.to_i)
if benchmark_frames
  raise ArgumentError.new("Benchmark frame count must be within 6..100000") unless (6..100_000).includes?(benchmark_frames)
  raise ArgumentError.new("Run smoke and benchmark separately") if smoke
end

Garnet::Platform::GLFWHost.open(760, 420, "Garnet • flexbox UI", visible: benchmark_frames.nil?) do |host|
  renderer = Garnet::OpenGL::Renderer.new
  begin
    ["Start game", "Settings", "Quit"].each do |name|
      style = UI::Style.new(layout: Layout::Style.new(min_width: Layout::Length.points(140), height: Layout::Length.points(48), padding: 12_f32), clip: true)
      button = UI::Widgets.button(UI::Label.new(name, family, 16_f32), style: style)
      button[UI::Interactive].state.on(:click) do |_event|
        activations += 1
        status << UI::Caption.new(UI::Label.new("#{name} activated · #{activations} actions", family, 16_f32))
        host.window.should_close = true if name == "Quit"
      end
      row << button
      buttons << button
      animations << ButtonAnimation.new(button, style)
    end

    # GLFW callbacks are queued by the host and run outside native callbacks.
    host.window.on_cursor_position do |x, y|
      router.move(x.to_f32, y.to_f32)
    end
    host.window.on_mouse_button do |button, action, _mods|
      if button == GLFW::MouseButton::Button1
        router.down if action.press?
        router.up if action.release?
      end
    end
    host.window.on_key do |key, _scan, action, modifiers|
      if action.press?
        case key
        when GLFW::Key::Tab                     then router.tab(modifiers.includes?(GLFW::Modifiers::Shift))
        when GLFW::Key::Enter, GLFW::Key::Space then router.activate
        when GLFW::Key::Escape                  then host.window.should_close = true
        end
      end
    end
    host.window.on_focus { |focused| router.blur unless focused }
    host.window.on_cursor_enter { |entered| router.move(-1_f32, -1_f32) unless entered }
    previous = Time.instant
    frames = 0
    frame_times = [] of Float64
    until host.closed?
      host.poll_events
      break if host.closed?
      now = Time.instant
      delta = now - previous
      previous = now
      animations.each(&.advance(delta))
      width, height = host.framebuffer_size
      logical_width, logical_height = host.window.size
      if width > 0 && height > 0 && logical_width > 0 && logical_height > 0
        frame_start = benchmark_frames ? Time.instant : nil
        frame = ui.layout(logical_width.to_f32, logical_height.to_f32)
        drawing = Garnet::Graphics::Drawing.record do |canvas|
          canvas.scale(width.to_f32/logical_width, height.to_f32/logical_height)
          canvas.draw(frame.drawing)
        end
        texture = renderer.render(drawing, Garnet::Graphics::RenderTarget.new(width, height))
        if capture = ENV["GARNET_UI_CAPTURE"]?
          if frames == 12
            image = renderer.readback(texture)
            File.open(capture, "wb") do |file|
              file << "P6\n#{width} #{height}\n255\n"
              image.pixels.each_slice(4) { |rgba| file.write(Bytes[rgba[0], rgba[1], rgba[2]]) }
            end
          end
        end
        renderer.present(texture, width, height)
        host.swap_buffers
        router.present(frame)
        renderer.collect
        frame_times << (Time.instant - frame_start).total_milliseconds if frame_start
        if smoke
          host.window.size = {520, 400} if frames == 2
          if frames == 4
            box, parent = frame.box(buttons.first), frame.box(row)
            router.move(parent.x + box.x + 5_f32, parent.y + box.y + 5_f32)
            router.down
          end
          router.up if frames == 5
          if frames == 7
            router.tab
            router.activate
          end
        end
        frames += 1
        if benchmark_frames && frames % 60 == 0
          STDERR.puts "frame=#{frames} streams=#{renderer.cached_stream_count} scratch_allocations=#{renderer.transient_allocations} scratch_idle=#{renderer.transient_idle_bytes} scratch_peak=#{renderer.transient_peak_active_bytes}"
        end
      end
      break if smoke && frames >= 16
      break if benchmark_frames && frames >= benchmark_frames
    end
    raise "Menu smoke expected pointer and keyboard actions" if smoke && activations != 2
    puts "Presented #{frames} UI frames; #{activations} actions"
    if benchmark_frames
      steady = frame_times[5..].sort
      puts "median_ms=#{steady[steady.size//2]} p95_ms=#{steady[(steady.size*0.95).to_i]} first_ms=#{frame_times.first}"
    end
  ensure
    host.window.clear_cursor_position_callback
    host.window.clear_mouse_button_callback
    host.window.clear_key_callback
    host.window.clear_focus_callback
    host.window.clear_cursor_enter_callback
    router.close
    ui.close
    renderer.close
  end
end
