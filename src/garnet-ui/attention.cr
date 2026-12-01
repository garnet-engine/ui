module Garnet::UI
  # Names a UI element, the way an HTML id names an anchor, so `Attention`
  # can recognise it across rebuilds. Ids needn't be unique: every visible
  # element with the id takes part.
  struct ElementId < Garnet::Component
    getter id : String

    def initialize(@id : String)
    end
  end

  # What an element shows, reduced to a number that changes when it does
  # (usually `value.hash`). Elements with a `Bound` value use the binding's
  # instead.
  struct Fingerprint < Garnet::Component
    getter value : UInt64

    def initialize(@value : UInt64)
    end

    # The fingerprint of *value*.
    def self.of(value) : self
      new(value.hash)
    end
  end

  # A dot on an element (a tab, say) while what it stands for has changed
  # since that was last on screen: *fingerprint* is read every layout and
  # compared with its value when an element with id *watch* (the tab's
  # panel) was last visible.
  struct Badge < Garnet::Component
    getter watch : String
    getter fingerprint : Proc(UInt64)

    def initialize(@watch : String, &@fingerprint : -> UInt64)
    end
  end

  # A control's link to a value it shows and edits, checked by every layout.
  # See `ValueBinding`.
  abstract class Binding
    # Reads the source if it may have changed and shows a new value, unless
    # the control is being edited. Returns whether it showed one.
    abstract def sync : Bool

    # The fingerprint of the value shown.
    abstract def fingerprint : UInt64
  end

  # Ties a control to a value that lives elsewhere (a component of a game
  # entity, a document property) in both directions, by pulling:
  #
  # * every layout asks the source for its *revision*, a number that changes
  #   whenever the value may have (`Garnet::ComponentRef#revision`, a
  #   document's revision). When it moves, the value is *read* and, if it
  #   differs, handed to the control to *show*, unless the control reports
  #   it is *editing* (focused, being dragged), in which case it waits;
  # * the control's commits go through `#write`, which writes the source and
  #   takes the result as seen, so it doesn't bounce back.
  #
  # Put it on the element with `Bound`; give that an `ElementId` and
  # `Attention` makes it glow when the value changes in view, or changed
  # while out of view.
  class ValueBinding(T) < Binding
    getter value : T
    @seen : UInt64

    def initialize(*, @revision : Proc(UInt64), @read : Proc(T), @show : Proc(T, Nil),
                   @write : Proc(T, Nil)? = nil, @editing : Proc(Bool)? = nil)
      @seen = @revision.call
      @value = @read.call
    end

    def sync : Bool
      revision = @revision.call
      return false if revision == @seen || @editing.try(&.call)
      @seen = revision
      value = @read.call
      return false if value == @value
      @value = value
      @show.call(value)
      true
    end

    # Writes *value* to the source. If the source keeps something else
    # (clamped, rejected in part), the control is shown that.
    def write(value : T) : Nil
      writer = @write || raise Error.new("This value binding is read-only")
      writer.call(value)
      @seen = @revision.call
      @value = @read.call
      @show.call(@value) unless @value == value
    end

    def fingerprint : UInt64
      @value.hash
    end
  end

  # Puts a `Binding` on an element, for `Root#layout` to sync.
  struct Bound < Garnet::Component
    getter binding : Binding

    def initialize(@binding : Binding)
    end
  end

  # Draws the eye to what changed since the user last saw it, by looking
  # rather than being told: each `Root#layout` compares the fingerprint of
  # every visible element that has an `ElementId` (from its `Bound` value or
  # `Fingerprint`) with the one it had when last visible.
  #
  # * An element whose fingerprint differs glows briefly. That covers a value
  #   changing in view (the game moved it, an agent edited it) and one that
  #   changed while scrolled away, collapsed, in another mode or not even
  #   built, as soon as it is shown again. An element seen for the first
  #   time doesn't glow: there is nothing to compare.
  # * A `Badge` shows a dot while its fingerprint differs from the one it had
  #   when its watched element was last visible.
  #
  # Whatever made the change, nobody has to report it.
  class Attention
    # How long a changed element glows.
    GLOW = 1.4.seconds

    @clock = Time::Span.zero
    @seen = {} of String => UInt64
    @glows = {} of String => Time::Span
    @badge_seen = {} of String => UInt64
    @dots = Set(String).new

    # The fingerprint element *id* had when last visible.
    def seen(id : String) : UInt64?
      @seen[id]?
    end

    # Whether elements with *id* are glowing now.
    def glowing?(id : String) : Bool
      !glow(id).nil?
    end

    # Whether the badge watching element *watch* shows a dot.
    def dot?(watch : String) : Bool
      @dots.includes?(watch)
    end

    # Whether a glow is fading, so the UI needs frames.
    def animating? : Bool
      !@glows.empty?
    end

    # Forgets what elements with ids starting with *prefix* looked like, so
    # they count as first seen again.
    def forget(prefix : String) : Nil
      @seen.reject! { |id, _| id.starts_with?(prefix) }
    end

    # Advances glows by *delta* of UI time; `Root#advance` calls it.
    def advance(delta : Time::Span) : Nil
      @clock += delta
      @glows.reject! { |_, started| @clock - started >= GLOW }
    end

    # Takes the elements visible in a layout, with their fingerprints, and
    # the badges with their current fingerprints and whether they are
    # visible.
    protected def observe(visible : Array(Tuple(String, UInt64?)), badges : Array(Tuple(String, UInt64))) : Nil
      shown = Set(String).new
      visible.each do |(id, fingerprint)|
        shown << id
        next unless fingerprint
        previous = @seen[id]?
        @glows[id] = @clock if previous && previous != fingerprint
        @seen[id] = fingerprint
      end
      @dots.clear
      badges.each do |(watch, fingerprint)|
        seen = @badge_seen[watch]?
        if seen.nil? || shown.includes?(watch)
          @badge_seen[watch] = fingerprint
        elsif seen != fingerprint
          @dots << watch
        end
      end
    end

    # The glow's strength for *id*, from 1 when it starts to 0, if it glows.
    protected def glow(id : String) : Float32?
      started = @glows[id]? || return
      progress = ((@clock - started) / GLOW).to_f32.clamp(0_f32, 1_f32)
      (1_f32 - progress) ** 2
    end

    # Decorations drawn over the UI: glows on *elements* and dots on
    # *badged* elements (by the id they watch), with their visible bounds.
    protected def overlay(elements : Array(Tuple(String, Layout::Rect)), badged : Array(Tuple(String, Layout::Rect)),
                          theme : Theme) : Graphics::Drawing?
      glowing = elements.select { |(id, _)| @glows.has_key?(id) }
      dotted = badged.select { |(watch, _)| @dots.includes?(watch) }
      return if glowing.empty? && dotted.empty?
      Graphics::Drawing.record do |canvas|
        ring = theme.color(:ring)
        glowing.each do |(id, rect)|
          strength = glow(id) || next
          outline = Vector::Path.build { |pen| pen.round_rect(rect.x + 1, rect.y + 1, {rect.width - 2, 0_f32}.max, {rect.height - 2, 0_f32}.max, 4) }
          canvas.fill(outline, ring.with_alpha(0.22_f32 * strength))
          canvas.stroke(outline, ring.with_alpha(strength), Vector::Stroke.new(width: 2.0))
        end
        dot = theme.color(:primary)
        dotted.each do |(_, rect)|
          radius = {3.5_f32, rect.height / 4}.min
          canvas.fill(Vector::Path.build { |pen| pen.circle(rect.x + rect.width - radius - 3, rect.y + radius + 3, radius) }, dot)
        end
      end
    end
  end
end
