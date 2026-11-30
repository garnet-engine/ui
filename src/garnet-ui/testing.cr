require "../garnet-ui"

module Garnet::UI
  # Exercises the same frame, hit testing, focus and timers used by a host.
  class TestDriver
    getter root : Root, router : Router, frame : Frame

    def initialize(entity : Entity, @width : Float32, @height : Float32, theme : Theme = Theme.dark)
      @root = Root.new(entity, theme)
      @router = Router.new
      @frame = @root.layout(@width, @height)
      @router.present(@frame)
    end

    def refresh : Frame
      @frame = root.layout(@width, @height)
      router.present(@frame)
      @frame
    end

    def click(*, role : Role? = nil, label : String? = nil, test_id : String? = nil) : Nil
      matches = refresh.accessibility.select do |node|
        (!role || role == node.role) && (!label || label == node.label) && (!test_id || test_id == node.test_id)
      end
      raise ArgumentError.new("Expected one UI match, found #{matches.size}") unless matches.size == 1
      node = matches.first
      bounds = node.bounds
      x, y = bounds.x + bounds.width / 2, bounds.y + bounds.height / 2
      unless frame.hit(x, y).try(&.entity).same?(node.entity)
        raise ArgumentError.new("Selected UI node does not receive clicks at its visible center")
      end
      pointer_click(x, y)
    end

    def pointer_click(x : Float32, y : Float32) : Nil
      router.move(x, y)
      router.down
      router.up
      refresh
    end

    def key(key : Symbol) : Nil
      case key
      when :tab                      then router.tab
      when :backtab                  then router.tab(reverse: true)
      when :enter, :space            then router.activate
      when :escape                   then router.escape
      when :left, :right, :up, :down then router.navigate(FocusDirection.parse(key.to_s))
      else
        raise ArgumentError.new("Unknown UI test key #{key}")
      end
      refresh
    end

    def escape : Bool
      handled = router.escape
      refresh
      handled
    end

    def type(text : String) : Bool
      handled = router.text_input(text)
      refresh
      handled
    end

    def tick(delta : Time::Span) : Nil
      root.advance(delta)
      refresh
    end

    # Closes the router and the root.
    def close : Nil
      router.close
      root.close
    end

    # Reports whether `#close` has run.
    def closed? : Bool
      root.closed?
    end
  end
end
