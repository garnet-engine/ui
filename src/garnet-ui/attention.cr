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

  # Remembers what elements looked like when last visible, to tell what
  # changed since the user last saw it. The `ui.attention` system consults
  # it every frame with the elements the previous layout showed (every
  # visible element with an `ElementId`, fingerprinted by its `Bound` value
  # or `Fingerprint`):
  #
  # * An element whose fingerprint differs gets `Changed` for `#duration`
  #   (through `Garnet::Expiry`). That covers a value changing in view and
  #   one that changed while scrolled away, collapsed, in another mode or
  #   not even built, as soon as it is shown again. An element seen for the
  #   first time has nothing to compare with.
  # * An element with a `Badge` gets `Badged` while the badge's fingerprint
  #   differs from its value when its watched element was last visible.
  #
  # What either looks like is up to the stylesheet (`:changed` and
  # `:badged` rules); nobody has to report a change.
  class Attention
    # How long an element stays `Changed`.
    property duration : Time::Span = 1.4.seconds

    @clock = Time::Span.zero
    @seen = {} of String => UInt64
    @glows = {} of String => Time::Span
    @badge_seen = {} of String => UInt64
    @dots = Set(String).new

    # The fingerprint element *id* had when last visible.
    def seen(id : String) : UInt64?
      @seen[id]?
    end

    # How much longer elements with *id* stay `Changed`, if they are.
    def remaining(id : String) : Time::Span?
      started = @glows[id]? || return
      left = @duration - (@clock - started)
      left if left > Time::Span.zero
    end

    # Whether elements with *id* are `Changed` now.
    def changed?(id : String) : Bool
      !remaining(id).nil?
    end

    # Whether the badge watching element *watch* shows.
    def dot?(watch : String) : Bool
      @dots.includes?(watch)
    end

    # Forgets what elements with ids starting with *prefix* looked like, so
    # they count as first seen again.
    def forget(prefix : String) : Nil
      @seen.reject! { |id, _| id.starts_with?(prefix) }
    end

    # Takes the elements visible in the last layout, with their
    # fingerprints, and every badge with its current fingerprint, *elapsed*
    # after the previous call.
    def observe(visible : Enumerable(Tuple(String, UInt64?)), badges : Enumerable(Tuple(String, UInt64)), elapsed : Time::Span) : Nil
      @clock += elapsed
      @glows.reject! { |_, started| @clock - started >= @duration }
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
  end
end
