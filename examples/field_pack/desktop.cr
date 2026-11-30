require "./view"
require "garnet-ui-glfw"
require "garnet-text-harfbuzz"
require "harfbuzz/testing"
require "garnet-renderer-gl"
require "garnet-platform-glfw"

module Garnet::Examples::FieldPack
  alias G = Garnet::Graphics

  class Desktop
    private STANDARD = U::Theme.palette(0x151d1f, 0x222e30, 0xece6d6, 0xa9b8b4, 0xe7ab66, 0x3d4943, 0x566360, 0xec8375)
    private CONTRAST = U::Theme.palette(0x080e0e, 0x122222, 0xffffff, 0xe0efe6, 0xffcd80, 0x28413e, 0x8eada6, 0xff918a)

    @router = U::Router.new
    @layout_ms = [] of Float64
    @render_ms = [] of Float64

    def run : Nil
      font = Garnet::Text::HarfBuzzFont.new(Garnet::Content::FileSource.new(HarfBuzz::Testing::SANS))
      view = View.new(Garnet::Text::FontFamily.new([font.as(Garnet::Text::Font)]))
      ui = U::Root.new(view.entity, STANDARD)
      capture = ENV["GARNET_FIELD_PACK_SMOKE"]?
      Dir.mkdir_p(capture) if capture
      Garnet::Platform::GLFWHost.open(900, 560, "Field Pack", visible: capture.nil?) do |host|
        demo(host, view, ui, capture)
      end
    ensure
      @router.close
      ui.try &.close
    end

    private def demo(host, view, ui, capture) : Nil
      renderer = Garnet::OpenGL::Renderer.new
      on_key = ->(key : GLFW::Key, action : GLFW::Action, _mods : GLFW::Modifiers) do
        view.show_settings if key.f2? && action.press?
      end
      input = U::GLFWInput.new(host.window, @router, on_unhandled_key: on_key)
      host.window.size_limits(670, 520, LibGLFW::DONT_CARE, LibGLFW::DONT_CARE)
      gamepad = (0..15).map { |index| GLFW::Joystick.new(index) }.find(&.gamepad?)
      index = 0
      clock = Time.instant
      until host.closed?
        host.poll_events
        input.poll_gamepad(gamepad) if gamepad
        width, height = host.window.size
        pixels, rows = host.framebuffer_size
        next unless width > 0 && height > 0 && pixels > 0 && rows > 0
        now = Time.instant
        ui.advance(now - clock)
        clock = now
        ui.theme = view.high_contrast.get ? CONTRAST : STANDARD
        layout_start = Time.instant
        frame = ui.layout(width.to_f32, height.to_f32)
        @layout_ms << (Time.instant - layout_start).total_milliseconds if capture
        draw_start = Time.instant
        drawing = G::Drawing.record do |canvas|
          canvas.scale(pixels.to_f32 / width, rows.to_f32 / height)
          canvas.draw(frame.drawing)
        end
        image = renderer.render(drawing, G::RenderTarget.new(pixels, rows), samples: 1)
        renderer.present(image, pixels, rows)
        @render_ms << (Time.instant - draw_start).total_milliseconds if capture
        host.swap_buffers
        input.present(frame)
        if capture
          verify(index, view, frame, input, host.window, renderer, image, capture)
          index += 1
          break if index == 90
        end
      end
      if capture
        raise "Inventory smoke stopped early" unless index == 90
        puts "FIELD_PACK_PASS items=#{View::ITEM_COUNT} frames=#{index} pinned=#{view.pinned.get.try(&.id)} traveler=#{view.traveler.buffer.text}"
        report("layout", @layout_ms)
        report("render_and_present", @render_ms)
      end
    ensure
      input.try &.close
      renderer.try &.close
    end

    private def verify(index, view, frame, input, window, renderer, image, directory) : Nil
      case index
      when 0
        capture(renderer, image, File.join(directory, "inventory.ppm"))
        click(frame, "search")
        key(input, :f2)
        raise "Text focus forwarded F2 to the game" if view.settings.get
        @router.text_input("Tideglass Charm 0002")
        key(input, :z, :control)
        raise "Undo failed" unless view.search.buffer.text.empty?
        key(input, :z, GLFW::Modifiers::Control | GLFW::Modifiers::Shift)
      when 1
        click(frame, "item-2")
        click(frame, "pin")
        raise "Quick slot did not retain the item ID" unless view.pinned.get.try(&.id) == 2
        key(input, :f2)
        raise "Unclaimed F2 did not open settings" unless view.settings.get
      when 2
        click(frame, "traveler")
        key(input, :a, :control)
        @router.text_preedit("仮")
        raise "Preedit changed committed name" unless view.traveler.buffer.text == "Avery"
        @router.text_input("Marin")
        click(frame, "theme")
        raise "Setting did not change" unless view.high_contrast.get
      when 3
        capture(renderer, image, File.join(directory, "settings.ppm"))
        key(input, :escape)
        raise "Modal did not dismiss" if view.settings.get
      when 4
        click(frame, "clear")
      else
        if index == 31 || index == 61
          expected = index == 31 ? {760_f32, 540_f32} : {900_f32, 560_f32}
          raise "Inventory missed the resized viewport" unless {frame.width, frame.height} == expected
        end
        if index == 89
          raise "Inventory did not scroll" unless frame.find(test_id: "item-1").empty?
          raise "Scrolling changed the quick slot" unless view.pinned.get.try(&.id) == 2
        end
        node = frame.accessibility.find(&.role.scroll_view?).not_nil!
        bounds = node.bounds
        @router.wheel(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 46_f32)
        window.size = {760, 540} if index == 30
        window.size = {900, 560} if index == 60
      end
    end

    private def key(input, key : GLFW::Key, mods : GLFW::Modifiers = :none) : Nil
      input.key_event(key, :press, mods)
      input.key_event(key, :release, mods)
    end

    private def click(frame, id) : Nil
      node = frame.accessibility.find { |entry| entry.test_id == id } || raise "Missing #{id}"
      bounds = node.bounds
      @router.move(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
      @router.down
      @router.up
    end

    private def report(stage, samples) : Nil
      sorted = samples.sort
      p50 = sorted[((sorted.size - 1) * 0.50).ceil.to_i]
      p95 = sorted[((sorted.size - 1) * 0.95).ceil.to_i]
      puts "#{stage} took #{p50.round(2)} ms p50 and #{p95.round(2)} ms p95"
    end

    private def capture(renderer, texture, path) : Nil
      image = renderer.readback(texture)
      rgba = image.pixels.to_a
      rgb = Bytes.new(image.width * image.height * 3)
      table = Array(UInt8).new(256) do |index|
        value = index / 255.0
        color = value <= 0.0031308 ? value * 12.92 : 1.055 * value ** (1.0 / 2.4) - 0.055
        (color * 255).round.to_u8
      end
      linear = image.color_space.linear?
      image.height.times do |y|
        image.width.times do |x|
          source = y * image.row_stride + x * 4
          destination = (y * image.width + x) * 3
          3.times do |channel|
            value = rgba[source + channel]
            rgb[destination + channel] = linear ? table[value] : value
          end
        end
      end
      File.open(path, "wb") do |io|
        io << "P6\n#{image.width} #{image.height}\n255\n"
        io.write(rgb)
      end
    end
  end
end

Garnet::Examples::FieldPack::Desktop.new.run
