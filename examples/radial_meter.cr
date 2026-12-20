require "../src/garnet-ui"

# Call RadialMeter.register once from the shared editor and game startup.
module RadialMeter
  private alias UI = Garnet::UI
  private alias V = Garnet::Vector
  private alias Property = UI::Declarative::WidgetProperty
  private ORIGINS = %w[right bottom left top]

  def self.register
    properties = [
      Property.number("fraction", 0.75, minimum: 0, maximum: 1, label: "Fill"),
      Property.integer("segments", 8, minimum: 1, maximum: 64),
      Property.number("thickness", 6, minimum: 1, maximum: 64),
      Property.choice("origin", "top", ORIGINS),
      Property.boolean("clockwise", true),
      Property.text("caption", "Energy"),
    ]
    UI::Declarative::Catalog.register("radial_meter", properties: properties) do |spec, ctx|
      node = UI::Widgets.panel(spec.style.to_ui_style(ctx.theme))
      node << UI::Amount.new(spec.number("fraction"))
      node << UI::Semantics.new(:progress_bar, spec.attributes["caption"].as_s)
      node << paint(spec, ctx.theme)
      node
    end
  end

  private def self.paint(spec, theme)
    count = spec.attributes["segments"].as_i
    start = ORIGINS.index!(spec.attributes["origin"].as_s) * Math::PI / 2
    reverse = !spec.flag?("clockwise")
    step = (reverse ? -2 : 2) * Math::PI / count
    sweep = count == 1 ? step : step * 0.9
    filled = spec.number("fraction") * count
    thickness = spec.number("thickness")
    track = theme.color(:border)
    ink = spec.style.resolved_foreground(theme)
    UI::ContentPaint.new do |canvas, width, height|
      diameter = {width, height}.min
      next unless diameter > 0
      weight = {thickness, diameter / 2}.min
      stroke = V::Stroke.new(weight)
      radius = (diameter - weight) / 2
      count.times do |i|
        angle = start + i * step
        path = V::Path.build { |pen| pen.arc(width / 2, height / 2, radius, angle, angle + sweep, reverse) }
        canvas.stroke(path, track, stroke)
        portion = filled - i
        next unless portion > 0
        if portion < 1
          path = V::Path.build { |pen| pen.arc(width / 2, height / 2, radius, angle, angle + sweep * portion, reverse) }
        end
        canvas.stroke(path, ink, stroke)
      end
    end
  end
end
