module Garnet::UI
  private struct ProgressIndicator < Garnet::Component
    def initialize(@value : Proc(Float32))
    end

    def fraction : Float32
      value = @value.call
      value.nan? ? 0_f32 : value.clamp(0_f32, 1_f32)
    end

    def value : String
      "#{(fraction * 100).round.to_i}%"
    end

    protected def draw(canvas, width, height, theme) : Nil
      return unless width > 0 && height > 0
      amount = fraction * width
      if amount > 0
        path = Vector::Path.build { |pen| pen.round_rect(0_f32, 0_f32, amount, height, height / 2) }
        canvas.fill(path, theme.color(:primary))
      end
    end
  end

  module Widgets
    def self.progress(value : Signals::Readable(Float32), *, label : String, height = 12_f32) : Entity
      node = panel(Style.new(layout: Layout::Style.new(height: Layout::Length.points(height)), clip: true))
      node << BoxStyle.new(fill: :accent, radius: height / 2)
      node << ProgressIndicator.new(-> { value.get })
      node << Semantics.new(:progress_bar, label)
      node
    end

    def self.badge(text : Label, *, fill : Paint = :accent) : Entity
      node = label(text, Style.new(layout: Layout::Style.new(padding: 4_f32), clip: true))
      node << BoxStyle.new(fill: fill, radius: 6_f32)
      node << Foreground.new(:foreground)
      node
    end

    def self.keyboard_key(text : Label) : Entity
      node = badge(text, fill: :surface)
      node << BoxStyle.new(fill: :surface, border: Border.new(1_f32, :border), radius: 4_f32)
      node
    end

    def self.avatar(initials : Label, *, name : String, size = 36_f32) : Entity
      node = label(initials, Style.new(layout: Layout::Style.new(width: Layout::Length.points(size),
        height: Layout::Length.points(size), padding: 4_f32), clip: true))
      node << Foreground.new(:foreground)
      node << BoxStyle.new(fill: :accent, radius: size / 2)
      node << Semantics.new(:image, name)
      node
    end

    def self.skeleton(width : Float32, height : Float32) : Entity
      node = panel(Style.new(layout: Layout::Style.new(width: Layout::Length.points(width), height: Layout::Length.points(height))))
      node << BoxStyle.new(fill: :accent, radius: height / 2)
      node
    end

    def self.breadcrumb(items : Indexable(MenuAction)) : Entity
      trail = panel(Style.new(layout: Layout::Style.new(direction: :row, gap: 6_f32)))
      trail << Semantics.new(:navigation, "Breadcrumb")
      items.each_with_index do |item, index|
        trail << label(Label.new("›", item.label.family, item.label.size)) if index > 0
        link = button(item.label, control_style.with_enabled(item.enabled))
        link << Foreground.new(:foreground)
        link[Interactive].state.on(:click) { |event| event.defer { item.run.call } }
        trail << link
      end
      trail
    end

    def self.toolbar(style : Style = Style.new(layout: Layout::Style.new(direction: :row, gap: 6_f32))) : Entity
      node = panel(style)
      node << Semantics.new(:toolbar)
      node
    end

    def self.status_bar(text : Label) : Entity
      node = badge(text, fill: :surface)
      node << Semantics.new(:status, text.text)
      node
    end
  end
end
