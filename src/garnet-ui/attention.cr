module Garnet::UI
  # What an element shows, reduced to a number that changes when it does
  # (usually `value.hash`). Takes precedence over any `Bind` on the same
  # element; elements without `Fingerprint` fall back to their first
  # value binding's fingerprint.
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

  # One link between an element and a value elsewhere, held by a `Bind`
  # and synced by `Root#layout` and `BindingSystem`. See `ValueSync`,
  # `Apply` and `ValueBinding`.
  abstract class Binding
    property trace_label : String?

    # Brings *entity* (the element the `Bind` is on) and the bound value in
    # step. Returns whether it changed either.
    abstract def sync(entity : Entity) : Bool

    # The fingerprint of the value shown, or `nil` if this binding does not
    # track an attention-worthy data value (e.g. one-way styling callbacks).
    abstract def fingerprint : UInt64?

    # Whether the most recent value change came from a direct user edit on
    # this control, so `Attention` can absorb it without glowing.
    def user_written? : Bool
      false
    end

    # Clears the `#user_written?` flag after `Attention` has observed it.
    def clear_user_written : Nil
    end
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
  # Put it on the element with `Bind`; give that a `Garnet::Name` and
  # `Attention` makes it glow when the value changes in view, or changed
  # while out of view.
  class ValueBinding(T) < Binding
    getter value : T
    @seen : UInt64
    @user_written = false

    def initialize(*, @revision : Proc(UInt64), @read : Proc(T), @show : Proc(T, Nil),
                   @write : Proc(T, Nil)? = nil, @editing : Proc(Bool)? = nil)
      @seen = @revision.call
      @value = @read.call
    end

    def sync(entity : Entity) : Bool
      sync
    end

    # Pulls the source as `#sync(entity)` does.
    def sync : Bool
      revision = @revision.call
      return false if revision == @seen || @editing.try(&.call)
      @seen = revision
      value = @read.call
      return false if value == @value
      @value = value
      @user_written = false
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
      @user_written = true
      @show.call(@value) unless @value == value
    end

    def fingerprint : UInt64?
      @value.hash
    end

    def user_written? : Bool
      @user_written
    end

    def clear_user_written : Nil
      @user_written = false
    end
  end

  # Remembers what elements looked like when last visible, to tell what
  # changed since the user last saw it. The `ui.attention` system consults
  # it every frame with the elements the previous layout showed (every
  # visible element with a `Garnet::Name`, fingerprinted by its `Bind` value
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
    @acknowledged = {} of String => Int32
    @badge_seen = {} of String => UInt64
    @dots = Set(String).new

    # Marks the next fingerprint change on element *id* as initiated directly
    # by the user, so it updates `#seen` silently without glowing. Expires
    # automatically if no change arrives within two observations.
    def acknowledge(id : String) : Nil
      @acknowledged[id] = 2
    end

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
        if ticks = @acknowledged[id]?
          if previous.nil? || previous != fingerprint
            @glows.delete(id)
            @acknowledged.delete(id)
          elsif ticks <= 1
            @acknowledged.delete(id)
          else
            @acknowledged[id] = ticks - 1
          end
        elsif previous && previous != fingerprint
          @glows[id] = @clock
        end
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
