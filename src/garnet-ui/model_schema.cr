require "./command_definition"
require "./settings_form"

module Garnet::UI::Declarative
  # Projects register their model once in shared startup code. A schema
  # describes the allowed keys without instantiating a game or reading ECS data.
  class ModelSchema
    alias Samples = Hash(String, String)
    alias Issues = Array(Tuple(String, String))
    KINDS = %w[text texture number boolean choice list]
    @@schemas = {} of String => ModelSchema

    getter name : String
    getter fields : Hash(String, String)
    getter collections : Hash(String, CollectionSchema)
    getter commands : Array(String)
    getter definitions : Hash(String, CommandDefinition)
    getter form : FormDefinition?
    getter scenarios : Hash(String, Samples)

    def self.register(name : String, fields : Hash(String, String), commands = [] of String,
                      *, form : FormDefinition? = nil, definitions = {} of String => CommandDefinition, scenarios = {} of String => Samples, collections = {} of String => CollectionSchema) : ModelSchema
      raise ArgumentError.new("Duplicate or blank UI model '#{name}'") if name.blank? || @@schemas.has_key?(name)
      types = fields.dup
      routes = definitions.dup
      form.try(&.expose(types, routes))
      @@schemas[name] = new(name, types, commands + routes.keys, scenarios.clone, collections.dup, routes, form)
    end

    def self.find(name : String?) : ModelSchema?
      @@schemas[name]? if name
    end

    def self.names
      @@schemas.keys.sort!
    end

    def self.all
      @@schemas.values
    end

    private def initialize(@name, @fields, @commands, @scenarios, @collections, @definitions, @form)
      fields.each do |key, kind|
        raise ArgumentError.new("Invalid field '#{key}' of type '#{kind}'") if key.blank? || !KINDS.includes?(kind)
      end
      collections.each_key do |key|
        raise ArgumentError.new("Invalid or duplicate collection '#{key}'") if key.blank? || fields.has_key?(key)
        fields[key] = "collection"
      end
      if commands.any?(&.blank?) || commands.uniq.size != commands.size
        raise ArgumentError.new("Invalid commands for #{name}")
      end
      scenarios.each do |title, samples|
        raise ArgumentError.new("Blank scenario name") if title.blank?
        samples.each do |key, sample|
          raise ArgumentError.new("Invalid #{title} sample for '#{key}'") unless valid_sample?(key, sample)
        end
      end
    end

    def valid_sample?(key, sample)
      return false unless ModelSchema.valid_value?(fields[key]?, sample)
      if form = @form
        return false if FormDefinition::STATUS.has_key?(key)
        form.sample(key, sample)
      end
      true
    rescue ArgumentError
      false
    end

    def self.valid_value?(kind, sample)
      case kind
      when "number"       then !!sample.to_f32?.try(&.finite?)
      when "boolean"      then sample.in?("true", "false", "1", "0", "on", "off")
      when "choice"       then !!sample.to_i?.try(&.>= 0)
      when "texture"      then !sample.blank?
      when "collection"   then sample.in?("empty", "loading", "error", "1000")
      when "list", "text" then true
      else                     false
      end
    end

    # Inspector suggestions and validation use the same property types.
    def self.kinds_for(kind, key)
      return ["boolean"] if key.in?("bind_motion", "bind_selected", "bind_enabled", "bind_visible")
      return ["number"] if key == "bind_divisor"
      return ["text"] if key == "bind_filter"
      return ["collection"] if key == "drop_collection"
      case kind
      when "slider", "progress"            then ["number"]
      when "switch", "checkbox"            then ["boolean"]
      when "tabs", "select", "radio_group" then ["choice"]
      when "collection"                    then ["collection"]
      when "list"                          then ["list"]
      when "image"                         then ["texture"]
      when "button", "label"               then %w[text number]
      else                                      ["text"]
      end
    end

    def inspect_node(node : NodeSpec, issues : Issues, context : MountContext?, row : Hash(String, String)? = nil) : Nil
      check_properties(node, issues)
      inspect_fields(node, issues, context, row)
      inspect_command(node, issues, context)
      @form.try(&.inspect_binding(node, issues))
      row = inspect_collection(node, issues, context) if node.type == "collection"
      node.children.each { |child| inspect_node(child, issues, context, row) }
    end

    private def inspect_collection(node, issues, context)
      key = node.bind || ""
      definition = collections[key]?
      issues << {node.id, "Choose a collection source"} if key.empty?
      if field = node.attributes["sort_by"]?.try(&.as_s)
        issues << {node.id, "Unknown sort field '#{field}'"} unless definition.try(&.fields.has_key?(field))
      end
      if actual = context.try(&.model.collections[key]?)
        issues << {node.id, "Incompatible collection '#{key}'"} unless definition.try(&.fields) == actual.schema.fields
      end
      definition.try(&.bindings) || {} of String => String
    end

    private def check_properties(node, issues)
      fields = Catalog.lookup(node.type).fields
      node.attributes.each_key do |key|
        next unless key.starts_with?("bind_") || key.in?("bind", "action")
        if !key.in?("bind_motion", "bind_visible", "bind_enabled") && !fields.includes?(key)
          issues << {node.id, "Unsupported #{key} on #{node.type}"}
        elsif key == "bind_divisor" && !node.bind
          issues << {node.id, "A bound maximum also needs a bound value"}
        end
      end
    end

    private def inspect_fields(node, issues, context, row)
      %w[bind bind_motion bind_visible bind_enabled bind_selected bind_divisor bind_filter drop_collection].each do |key|
        path = key == "bind" ? node.bind : node.attributes[key]?.try(&.as_s)
        next unless path
        expected = ModelSchema.kinds_for(node.type, key)
        scoped = row && path.starts_with?("item.")
        kind = scoped ? row.try(&.[path]?) : fields[path]?
        if !kind
          issues << {node.id, "Unknown #{name} field '#{path}' for #{key}"}
        elsif !expected.includes?(kind)
          issues << {node.id, "#{key} needs #{expected.join(" or ")}, '#{path}' is #{kind}"}
        elsif context && !scoped && !available?(context, path, kind)
          issues << {node.id, "Missing #{kind} target '#{path}' for #{key}"}
        end
      end
    end

    private def inspect_command(node, issues, context)
      if node.attributes["drop_collection"]? && !node.action
        issues << {node.id, "A drop target needs a command"}
      end
      if action = node.action
        if definition = definitions[action]?
          inspect_route(node, definition, issues, context)
        elsif !commands.includes?(action) || (context && !context.model.commands.includes?(action))
          issues << {node.id, "Unknown command '#{action}' in #{name}"}
        elsif node.attributes.has_key?("arguments")
          issues << {node.id, "#{action} does not accept arguments"}
        end
      elsif node.attributes.has_key?("arguments")
        issues << {node.id, "Arguments need a command"}
      end
    end

    private def inspect_route(node, definition, issues, context)
      definition.resolve(node)
      if context && !context.model.handler(definition.destination)
        issues << {node.id, "Missing handler '#{definition.destination}' for #{node.action}"}
      end
    rescue error : ArgumentError
      issues << {node.id, error.message.to_s}
    end

    private def available?(ctx, key, kind)
      case kind
      when "number"     then ctx.model.numbers.has_key?(key) && !ctx.values.has_key?(key)
      when "boolean"    then ctx.model.flags.has_key?(key)
      when "choice"     then ctx.model.choices.has_key?(key)
      when "collection" then ctx.model.collections.has_key?(key)
      when "list"       then ctx.model.lists.has_key?(key)
      else                   ctx.values.has_key?(key)
      end
    end
  end

  class Document
    def binding_issues(context : MountContext? = nil) : ModelSchema::Issues
      issues = ModelSchema::Issues.new
      if name = @model_name
        if schema = ModelSchema.find(name)
          schema.inspect_node(root, issues, context)
        else
          issues << {root.id, "Unknown UI model '#{name}'"}
        end
      else
        check_unscoped_arguments(root, issues)
      end
      issues
    end

    private def check_unscoped_arguments(node, issues)
      issues << {node.id, "Arguments need a registered model"} if node.attributes.has_key?("arguments")
      node.children.each { |child| check_unscoped_arguments(child, issues) }
    end

    def validate_bindings!(context : MountContext? = nil) : Nil
      if problem = binding_issues(context).first?
        raise ArgumentError.new("#{problem[0]} · #{problem[1]}")
      end
    end
  end
end
