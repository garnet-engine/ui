module Garnet::UI
  # Names a UI element for `Attention`, the way an HTML id names an anchor.
  # Ids needn't be unique: every visible element with the id takes part.
  struct ElementId < Garnet::Component
    getter id : String

    def initialize(@id : String)
    end
  end

  # Draws the eye to UI elements that changed while nobody was looking at
  # them, typically because the change came from outside (an agent, a file
  # changed on disk, a finished build).
  #
  # Attention is kept apart from the UI tree, so what changed doesn't have to
  # be on screen, or even exist, when it is marked: a field of an entity
  # that isn't selected, or a panel in another mode. Each `Root#layout`
  # matches it against the `ElementId`s laid out visible (on screen, not
  # clipped away):
  #
  # * `#reveal` makes the elements anchored at an id glow briefly the next
  #   time one is visible, then forgets it.
  # * `#notify` puts a dot on the elements anchored at an id (a tab, say)
  #   until an element anchored at its *until* id (that tab's panel) has been
  #   visible, or until `#clear`.
  #
  # ```
  # attention = root.attention
  # attention.reveal("field:rotor/transform/position")
  # attention.notify(DockLayout.tab_anchor(:inspector), until: DockLayout.panel_anchor(:inspector))
  # ```
  class Attention
    # How long a revealed element glows.
    GLOW = 1.4.seconds

    @clock = Time::Span.zero
    @reveals = {} of String => Time::Span
    @glows = {} of String => Time::Span
    @badges = {} of String => String?

    # Makes elements anchored at *id* glow the next time one is visible.
    # The request lapses after *expires_in* of UI time.
    def reveal(id : String, *, expires_in : Time::Span = 10.minutes) : Nil
      raise ArgumentError.new("Attention must not expire immediately") unless expires_in > Time::Span.zero
      @reveals[id] = @clock + expires_in
    end

    # Marks elements anchored at *id* with a dot until an element anchored at
    # *cleared_by* is visible (never, if nil) or `#clear` is called.
    def notify(id : String, *, until cleared_by : String? = nil) : Nil
      @badges[id] = cleared_by
    end

    # Removes the dot from elements anchored at *id*.
    def clear(id : String) : Nil
      @badges.delete(id)
    end

    # Whether elements anchored at *id* will glow when next visible.
    def pending?(id : String) : Bool
      @reveals.has_key?(id)
    end

    # Whether elements anchored at *id* show a dot.
    def notified?(id : String) : Bool
      @badges.has_key?(id)
    end

    # Whether elements anchored at *id* are glowing now.
    def glowing?(id : String) : Bool
      !glow(id).nil?
    end

    # Ids waiting to be revealed.
    def pending : Array(String)
      @reveals.keys
    end

    # Whether a glow is fading, so the UI needs frames.
    def animating? : Bool
      !@glows.empty?
    end

    # Advances glows and expiry by *delta* of UI time; `Root#advance` calls it.
    def advance(delta : Time::Span) : Nil
      @clock += delta
      @reveals.reject! { |_, expiry| expiry <= @clock }
      @glows.reject! { |_, started| @clock - started >= GLOW }
    end

    # Takes the anchors visible in a layout: starts their glows and clears
    # the dots they were waiting for.
    protected def observe(visible : Set(String)) : Nil
      visible.each { |id| @glows[id] = @clock if @reveals.delete(id) }
      @badges.reject! { |_, cleared_by| cleared_by && visible.includes?(cleared_by) }
    end

    # The glow's strength for *id*, from 1 when it starts to 0, if it glows.
    protected def glow(id : String) : Float32?
      started = @glows[id]? || return
      progress = ((@clock - started) / GLOW).to_f32.clamp(0_f32, 1_f32)
      (1_f32 - progress) ** 2
    end

    # Decorations for the visible anchored elements, drawn over the UI.
    protected def overlay(anchors : Array(Tuple(String, Layout::Rect)), theme : Theme) : Graphics::Drawing?
      marks = anchors.select { |(id, _)| @glows.has_key?(id) || @badges.has_key?(id) }
      return if marks.empty?
      ring = theme.color(:ring)
      dot = theme.color(:primary)
      Graphics::Drawing.record do |canvas|
        marks.each do |(id, rect)|
          if strength = glow(id)
            outline = Vector::Path.build { |pen| pen.round_rect(rect.x + 1, rect.y + 1, {rect.width - 2, 0_f32}.max, {rect.height - 2, 0_f32}.max, 4) }
            canvas.fill(outline, ring.with_alpha(0.22_f32 * strength))
            canvas.stroke(outline, ring.with_alpha(strength), Vector::Stroke.new(width: 2.0))
          end
          if @badges.has_key?(id)
            radius = {3.5_f32, rect.height / 4}.min
            canvas.fill(Vector::Path.build { |pen| pen.circle(rect.x + rect.width - radius - 3, rect.y + radius + 3, radius) }, dot)
          end
        end
      end
    end
  end
end
