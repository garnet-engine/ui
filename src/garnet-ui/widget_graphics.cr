module Garnet::UI::Declarative
  class Document
    private def graphic(spec, ctx, style)
      node = Widgets.panel(Style.new(style.layout, nil, style.clip?, style.visible?, style.enabled?))
      if spec.type == "shape"
        node << graphic_paint(spec, ctx, nil)
      else
        source = spec.attributes["source"].as_s
        fallback = ctx.textures[source]? || raise ArgumentError.new("Missing texture '#{source}' on #{spec.id}")
        geometry = spec.image_geometry
        fallback = geometry.resolve!(fallback)
        node << Semantics.new(:image)
        if (key = spec.bind) && (target = ctx.values[key]?)
          UI.bind(node, Bind.new(Apply(String).new(target) do |image, name|
            region = ctx.textures[name]?.try { |texture| geometry.resolve(texture) }
            set_image(image, spec, ctx, region || fallback)
          end).named("Image · #{key}"))
        else
          set_image(node, spec, ctx, fallback)
        end
      end
      node
    end

    private def set_image(node, spec, ctx, region)
      if spec.attributes["mask"]?
        node << graphic_paint(spec, ctx, region)
      else
        edges = spec.image_geometry.slices
        node << BoxStyle.new(nine_patch: Graphics::NinePatch.new(region, edges.left, edges.top, edges.right, edges.bottom))
      end
    end

    private def graphic_paint(spec, ctx, region)
      kind = spec.attributes[region ? "mask" : "shape"]?.try(&.as_s) || "rectangle"
      style = spec.style
      color = style.to_ui_style(ctx.theme).background
      color ||= style.resolved_foreground(ctx.theme) unless region
      last = spec.attributes["gradient_end"]?.try { |value| StyleSpec.new(foreground: value.as_s).resolved_foreground(ctx.theme) }
      border = style.border || 0_f32
      stroke = StyleSpec.new(foreground: style.border_color || "border").resolved_foreground(ctx.theme) if border > 0
      cached_paint do |canvas, width, height|
        path = graphic_path(kind, width, height)
        canvas.fill(path, graphic_fill(color, last, width)) if color
        canvas.clip(path) { canvas.draw_image(region, width, height) } if region
        canvas.stroke(path, stroke, Vector::Stroke.new(border)) if stroke
      end
    end

    # Keep a single drawing per bound value. The layout callback runs each
    # frame but clip geometry only needs recording when the bounds change.
    private def cached_paint(&paint : Graphics::Recorder, Float32, Float32 ->)
      previous = {0_f32, 0_f32}
      drawing = nil.as(Graphics::Drawing?)
      ContentPaint.new do |canvas, width, height|
        next unless width > 0 && height > 0
        if previous != {width, height}
          drawing = Graphics::Drawing.record { |record| paint.call(record, width, height) }
          previous = {width, height}
        end
        drawing.try { |cached| canvas.draw(cached) }
      end
    end

    private def graphic_fill(color, last, width)
      return color unless last
      Graphics::LinearGradient.new(0, 0, width, 0, [Graphics::GradientStop.new(0, color), Graphics::GradientStop.new(1, last)])
    end

    private def graphic_path(kind, width, height)
      case kind
      when "circle" then Vector::Path.circle(width / 2, height / 2, {width, height}.min / 2)
      when "diamond", "triangle"
        Vector::Path.build do |pen|
          pen.move_to(width / 2, 0)
          pen.line_to(width, kind == "triangle" ? height : height / 2)
          pen.line_to(width / 2, height) if kind == "diamond"
          pen.line_to(0, kind == "triangle" ? height : height / 2)
          pen.close
        end
      else Vector::Path.rect(0, 0, width, height)
      end
    end
  end
end
