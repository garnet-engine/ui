module Garnet::UI::Declarative
  # Compile a component's public inputs once per document resolution. Only
  # catalog properties can be targeted, never identity or tree structure.
  class ComponentInputs
    private alias Map = Hash(String, JSON::Any)
    private record Destination, id : String, field : String, format : String?
    private record Input, kind : String, fallback : JSON::Any?, destinations : Array(Destination)
    @inputs = {} of String => Input

    def self.fields(node : JSON::Any, document : JSON::Any) : Hash(String, String)
      fields = {} of String => String
      if node["type"].as_s == "instance"
        child = document["components"][node["component"].as_s]
        child["inputs"]?.try(&.as_h.each { |name, spec| fields["props.#{name}"] = spec["type"].as_s })
        return fields
      end
      Catalog.lookup(node["type"].as_s).fields.each do |key|
        case key
        when "value", "minimum", "maximum", "step", "divisor", "row_height"
          fields[key] = "number"
        when "checked", "multiline"
          fields[key] = "boolean"
        when "items", "options", "slice", "selected"
          next
        else
          fields[key] = "string"
        end
      end
      %w[accessible_name tooltip bind_visible bind_enabled].each { |key| fields[key] = "string" }
      %w[visible enabled clip].each { |key| fields["style.#{key}"] = "boolean" }
      %w[opacity font_size radius padding gap].each { |key| fields["style.#{key}"] = "number" }
      %w[foreground background border_color].each { |key| fields["style.#{key}"] = "string" }
      fields
    end

    def initialize(definition : JSON::Any, document : JSON::Any)
      inputs = definition["inputs"]?.try(&.as_h) || return
      nodes = {} of String => JSON::Any
      queue = [definition["root"]]
      while node = queue.pop?
        id = node["id"].as_s
        raise ArgumentError.new("Duplicate component child '#{id}'") if nodes.has_key?(id)
        nodes[id] = node
        node["children"]?.try { |children| queue.concat(children.as_a) }
      end
      claimed = Set(Tuple(String, String)).new
      inputs.each do |key, spec|
        raise ArgumentError.new("Invalid input name '#{key}'") if key.blank?
        kind = spec["type"].as_s
        raise ArgumentError.new("Unknown input type for '#{key}'") unless kind.in?("string", "boolean", "number")
        fallback = spec["default"]?
        check(key, kind, fallback) if fallback
        destinations = spec["targets"].as_a.map do |target|
          destination = destination_for(key, kind, target, nodes, document)
          unless claimed.add?({destination.id, destination.field})
            raise ArgumentError.new("Duplicate input target #{destination.id}.#{destination.field}")
          end
          destination
        end
        raise ArgumentError.new("Input '#{key}' needs a target") if destinations.empty?
        @inputs[key] = Input.new(kind, fallback, destinations)
      end
    end

    private def destination_for(key, kind, target, nodes, document)
      id, field = target["id"].as_s, target["field"].as_s
      node = nodes[id]? || raise ArgumentError.new("Missing input target '#{id}' for '#{key}'")
      expected = ComponentInputs.fields(node, document)[field]?
      format = target["format"]?.try(&.as_s)
      if format
        unless expected == "string" && format.includes?("{}")
          raise ArgumentError.new("Invalid input format for #{id}.#{field}")
        end
      elsif expected != kind
        raise ArgumentError.new("Incompatible input '#{key}' for #{id}.#{field}")
      end
      Destination.new(id, field, format)
    end

    private def check(key, kind, value)
      valid = case kind
              when "string"  then value.raw.is_a?(String)
              when "boolean" then value.raw.is_a?(Bool)
              when "number"  then (value.as_i64? || value.as_f?).try(&.to_f32.finite?)
              end
      raise ArgumentError.new("Expected #{kind} for input '#{key}'") unless valid
    end

    def patches(props : Map?) : Map
      props.try(&.each_key do |key|
        raise ArgumentError.new("Unknown component input '#{key}'") unless @inputs.has_key?(key)
      end)
      changes = Map.new
      @inputs.each do |key, input|
        value = props.try(&.[key]?) || input.fallback || next
        check(key, input.kind, value)
        input.destinations.each do |target|
          patch = changes[target.id] ||= JSON::Any.new(Map.new)
          field = target.field
          if field.starts_with?("props.") || field.starts_with?("style.")
            group, _, field = field.partition('.')
            patch = patch.as_h[group] ||= JSON::Any.new(Map.new)
          end
          patch.as_h[field] = (pattern = target.format) ? JSON::Any.new(pattern.gsub("{}") { value.to_s }) : value
        end
      end
      changes
    end
  end
end
