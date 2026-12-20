module Garnet::UI::Declarative
  # A stack owns its immediate pages. Keep each page mounted to preserve
  # input, selection and scroll state. Modal pages retain the page below.
  class ScreenStack
    getter current : String
    @history = [] of Tuple(String, Entity?)
    @pages = {} of String => Entity
    @modals = Set(String).new
    @defaults = {} of String => Entity

    def initialize(spec : NodeSpec, pages : Array(Entity), nodes : Hash(String, Entity))
      spec.children.each_with_index do |child, index|
        page = pages[index]
        @pages[child.id] = page
        if child.flag?("modal")
          @modals << child.id
          page << Modal.new
          page << page[Style].with_layout(page[Style].layout.as_absolute)
          page << Semantics.new(:dialog, child.attributes["accessible_name"]?.try(&.as_s) || child.id, test_id: child.test_id)
        end
      end
      @current = spec.attributes["start"]?.try(&.as_s) || @pages.keys.first
      raise ArgumentError.new("Start page must be a non-modal child of #{spec.id}") if !@pages.has_key?(@current) || @modals.includes?(@current)
      spec.children.each { |page| connect(page, page.id, nodes) }
      show
    end

    def push(page : String, source : Entity? = nil) : Bool
      return false unless @pages.has_key?(page) && page != @current
      return back if @history.last?.try(&.[0]) == page
      return false if @history.any? { |entry| entry[0] == page }
      return false if @modals.includes?(@current) && @modals.includes?(page)
      @history << {@current, source}
      @current = page
      show
      true
    end

    def back : Bool
      previous = @history.pop? || return false
      @current, trigger = previous
      show(trigger)
      true
    end

    private def connect(spec, page, nodes)
      return if spec.type == "stack"
      node = nodes[spec.id]
      if node[Interactive]?
        @defaults[page] = node if spec.flag?("initial_focus") || !@defaults.has_key?(page)
        if destination = spec.attributes["navigate"]?.try(&.as_s)
          unless destination == "back" || @pages.has_key?(destination)
            raise ArgumentError.new("Unknown destination '#{destination}' on #{spec.id}")
          end
          node[Interactive].state.on(:click) do |event|
            next if event.default_prevented?
            event.defer { destination == "back" ? back : push(destination, node) }
          end
        end
      end
      spec.children.each { |child| connect(child, page, nodes) }
    end

    private def show(trigger : Entity? = nil)
      visible = Set{@current}
      if @modals.includes?(@current)
        @history.reverse_each do |page, _|
          visible << page
          break unless @modals.includes?(page)
        end
      end
      @pages.each do |name, page|
        page << Shown.new(visible.includes?(name))
        page.delete(Dismissible)
      end
      if !@history.empty?
        @pages[@current] << Dismissible.new(false) { back }
      end
      (trigger || @defaults[@current]?).try { |focus| focus << RequestFocus.new }
    end
  end

  struct Navigation < Garnet::Component
    getter stack : ScreenStack

    def initialize(@stack)
    end
  end
end
