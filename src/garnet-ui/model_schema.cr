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
    getter commands : Array(String)
    getter scenarios : Hash(String, Samples)

    def self.register(name : String, fields : Hash(String, String), commands = [] of String,
                      *, scenarios = {} of String => Samples) : ModelSchema
      raise ArgumentError.new("Duplicate or blank UI model '#{name}'") if name.blank? || @@schemas.has_key?(name)
      @@schemas[name] = new(name, fields.dup, commands.dup, scenarios.clone)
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

    private def initialize(@name, @fields, @commands, @scenarios)
      fields.each do |key, kind|
        raise ArgumentError.new("Invalid field '#{key}' of type '#{kind}'") if key.blank? || !KINDS.includes?(kind)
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
      case fields[key]?
      when "number"       then !!sample.to_f32?.try(&.finite?)
      when "boolean"      then sample.in?("true", "false", "1", "0", "on", "off")
      when "choice"       then !!sample.to_i?.try(&.>= 0)
      when "texture"      then !sample.blank?
      when "list", "text" then true
      else                     false
      end
    end

    # Inspector suggestions and validation use the same property types.
    def self.kinds_for(kind, key)
      return ["boolean"] if key.in?("bind_selected", "bind_enabled", "bind_visible")
      return ["number"] if key == "bind_divisor"
      case kind
      when "slider", "progress"            then ["number"]
      when "switch", "checkbox"            then ["boolean"]
      when "tabs", "select", "radio_group" then ["choice"]
      when "list"                          then ["list"]
      when "image"                         then ["texture"]
      when "button", "label"               then %w[text number]
      else                                      ["text"]
      end
    end

    def inspect_node(node : NodeSpec, issues : Issues, context : MountContext?) : Nil
      fields = Catalog.lookup(node.type).fields
      node.attributes.each_key do |key|
        next unless key.starts_with?("bind_") || key.in?("bind", "action")
        if !key.in?("bind_visible", "bind_enabled") && !fields.includes?(key)
          issues << {node.id, "Unsupported #{key} on #{node.type}"}
        elsif key == "bind_divisor" && !node.bind
          issues << {node.id, "A bound maximum also needs a bound value"}
        end
      end
      inspect_fields(node, issues, context)
      inspect_command(node, issues, context)
      node.children.each { |child| inspect_node(child, issues, context) }
    end

    private def inspect_fields(node, issues, context)
      %w[bind bind_visible bind_enabled bind_selected bind_divisor].each do |key|
        path = key == "bind" ? node.bind : node.attributes[key]?.try(&.as_s)
        next unless path
        expected = ModelSchema.kinds_for(node.type, key)
        kind = fields[path]?
        if !kind
          issues << {node.id, "Unknown #{name} field '#{path}' for #{key}"}
        elsif !expected.includes?(kind)
          issues << {node.id, "#{key} needs #{expected.join(" or ")}, '#{path}' is #{kind}"}
        elsif context && !available?(context, path, kind)
          issues << {node.id, "Missing #{kind} target '#{path}' for #{key}"}
        end
      end
    end

    private def inspect_command(node, issues, context)
      if action = node.action
        if !commands.includes?(action) || (context && !context.model.commands.includes?(action))
          issues << {node.id, "Unknown command '#{action}' in #{name}"}
        end
      end
    end

    private def available?(ctx, key, kind)
      case kind
      when "number"  then ctx.model.numbers.has_key?(key) && !ctx.values.has_key?(key)
      when "boolean" then ctx.model.flags.has_key?(key)
      when "choice"  then ctx.model.choices.has_key?(key)
      when "list"    then ctx.model.lists.has_key?(key)
      else                ctx.values.has_key?(key)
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
      end
      issues
    end

    def validate_bindings!(context : MountContext? = nil) : Nil
      if problem = binding_issues(context).first?
        raise ArgumentError.new("#{problem[0]} · #{problem[1]}")
      end
    end
  end
end
