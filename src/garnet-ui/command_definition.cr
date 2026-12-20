module Garnet::UI::Declarative
  # Registered alongside the model, without importing game logic into Workshop.
  class CommandDefinition
    getter destination : String
    @keys : Array(String)
    @arguments : Array(WidgetProperty)

    def initialize(@destination, arguments : Array(WidgetProperty) = [] of WidgetProperty)
      raise ArgumentError.new("Blank UI command destination") if destination.blank?
      @arguments = arguments.dup
      @keys = arguments.map(&.key)
      raise ArgumentError.new("Duplicate argument for #{destination}") unless @keys.uniq.size == @keys.size
    end

    def arguments
      @arguments.dup
    end

    def resolve(node : NodeSpec) : Hash(String, JSON::Any)
      values = node.attributes["arguments"]?
      if values && !values.as_h?
        raise ArgumentError.new("#{node.action} arguments must be an object")
      end
      supplied = values.try(&.as_h)
      supplied.try &.each_key do |key|
        raise ArgumentError.new("Unknown argument '#{key}' for #{node.action}") unless @keys.includes?(key)
      end
      @arguments.to_h do |argument|
        value = supplied.try(&.[argument.key]?) || argument.default
        argument.validate(value, node.action || destination)
        {argument.key, value}
      end
    end
  end

  record CommandEvent, action : String, source : String, destination : String,
    arguments : Hash(String, JSON::Any), item_id : String? = nil, activation : Event? = nil

  class Model
    @handlers = {} of String => Proc(CommandEvent, Nil)

    def handle(destination : String, &handler : CommandEvent -> Nil) : Nil
      if destination.blank? || @handlers.has_key?(destination)
        raise ArgumentError.new("Invalid or duplicate UI handler '#{destination}'")
      end
      @handlers[destination] = handler
    end

    def handler(destination : String)
      @handlers[destination]?
    end

    def each_handler(&)
      @handlers.each { |destination, handler| yield destination, handler }
    end
  end

  class Document
    # Resolve routing at mount. Only the row identity can change during
    # recycling. Each activation owns its scalar argument map.
    private def command_route(spec, ctx) : Proc(String?, Event, Nil)?
      action = spec.action || return
      definition = ModelSchema.find(@model_name).try(&.definitions[action]?) || return
      destination = definition.destination
      handler = ctx.model.handler(destination) || raise ArgumentError.new("Missing handler '#{destination}'")
      values = definition.resolve(spec)
      ->(item_id : String?, event : Event) { handler.call(CommandEvent.new(action, spec.id, destination, values.dup, item_id, event)) }
    end
  end
end
