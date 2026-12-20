module Garnet::UI
  # Draws the element's `Amount` (0..1) as a filled bar.
  private struct ProgressIndicator < Garnet::Component
    def fraction(entity : Entity) : Float32
      value = entity[Amount]?.try(&.value) || 0_f32
      value.nan? ? 0_f32 : value.clamp(0_f32, 1_f32)
    end

    def value(entity : Entity) : String
      "#{(fraction(entity) * 100).round.to_i}%"
    end

    protected def draw(canvas, entity : Entity, width, height, theme) : Nil
      return unless width > 0 && height > 0
      amount = fraction(entity) * width
      if amount > 0
        x = entity[Box].writing_direction.rtl? ? width - amount : 0_f32
        path = Vector::Path.build { |pen| pen.round_rect(x, 0_f32, amount, height, height / 2) }
        canvas.fill(path, theme.resolve(entity[Foreground]?.try(&.color) || :primary))
      end
    end
  end

  module Widgets
    # A progress bar showing its `Amount` (0..1, *value* initially).
    def self.progress(value : Float32 = 0_f32, *, label : String, height = 12_f32) : Entity
      node = panel(Style.new(layout: Layout::Style.new(height: Layout::Length.points(height)), clip: true))
      node << Progress.new
      node << Amount.new(value)
      node << ProgressIndicator.new
      node << Semantics.new(:progress_bar, label)
      node
    end

    # A small label in a pill (`Pill`). A *fill* overrides the stylesheet's.
    def self.badge(text : Label, *, fill : Paint? = nil) : Entity
      node = label(text, Style.new(layout: Layout::Style.new(padding: 4_f32), clip: true))
      node << Pill.new
      fill.try { |paint| node << BoxStyle.new(fill: paint, radius: 6_f32) }
      node
    end

    def self.keyboard_key(text : Label) : Entity
      node = badge(text)
      node << KeyCap.new
      node
    end

    def self.avatar(initials : Label, *, name : String, size = 36_f32) : Entity
      node = label(initials, Style.new(layout: Layout::Style.new(width: Layout::Length.points(size),
        height: Layout::Length.points(size), padding: 4_f32), clip: true))
      node << Avatar.new
      node << Semantics.new(:image, name)
      node
    end

    def self.skeleton(width : Float32, height : Float32) : Entity
      node = panel(Style.new(layout: Layout::Style.new(width: Layout::Length.points(width), height: Layout::Length.points(height))))
      node << Skeleton.new
      node
    end

    def self.breadcrumb(items : Indexable(MenuAction)) : Entity
      trail = panel(Style.new(layout: Layout::Style.new(direction: :row, gap: 6_f32)))
      trail << Semantics.new(:navigation, "Breadcrumb")
      items.each_with_index do |item, index|
        trail << label(Label.new("›", item.label.family, item.label.size)) if index > 0
        link = button(item.label, control_style.with_enabled(item.enabled))
        link << Link.new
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
