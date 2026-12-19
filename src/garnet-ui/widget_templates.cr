require "./component_inputs"

module Garnet::UI::Declarative
  # Resolve without mutating the authored tree. Child IDs, automation IDs
  # and internal navigation links are local to the component instance.
  class Templates
    private alias Map = Hash(String, JSON::Any)
    private record Instance, prefix : String, root : String, variant : Map, inputs : Map, overrides : Map, slots : Map
    @contracts = {} of String => ComponentInputs
    @ids = Set(String).new
    @active = Set(String).new

    def initialize(@document : JSON::Any, @size_class : String? = nil)
    end

    def resolve(node : JSON::Any, depth = 0, instance : Instance? = nil) : JSON::Any
      raise ArgumentError.new("Expanded UI exceeds the runtime limit") if depth >= 64 || @ids.size >= 9999
      fields = node.as_h.dup
      local = fields["id"].as_s
      apply_instance(fields, local, instance) if instance
      if fields["type"].as_s == "instance"
        return expand(fields, depth)
      end
      id = fields["id"].as_s
      raise ArgumentError.new("Duplicate or blank widget ID '#{id}'") if id.blank? || !@ids.add?(id)
      apply_styles(fields)
      if children = fields["children"]?
        fields["children"] = JSON::Any.new(children.as_a.map { |child| resolve(child, depth + 1, instance) })
      end
      JSON::Any.new(fields)
    end

    private def expand(fields, depth)
      name = fields["component"].as_s
      raise ArgumentError.new("Recursive component '#{name}'") unless @active.add?(name)
      definition = @document["components"]?.try(&.[name]?) || raise ArgumentError.new("Missing component '#{name}'")
      source = definition["root"]
      variant = if key = fields["variant"]?
                  definition["variants"]?.try(&.[key.as_s]?).try(&.as_h) || raise ArgumentError.new("Missing variant '#{key}'")
                else
                  Map.new
                end
      prefix = fields["id"].as_s
      contract = @contracts[name] ||= ComponentInputs.new(definition, @document)
      inputs = contract.patches(fields["props"]?.try(&.as_h))
      context = Instance.new(prefix, source["id"].as_s, variant, inputs, fields["overrides"]?.try(&.as_h) || Map.new,
        fields["slots"]?.try(&.as_h) || Map.new)
      expanded = resolve(source, depth + 1, context)
      @active.delete(name)
      merge(expanded.as_h, fields.reject("type", "component", "variant", "overrides", "slots", "props", "children"))
      apply_styles(expanded.as_h)
      expanded
    end

    private def apply_instance(fields, local, instance)
      {instance.variant, instance.inputs, instance.overrides}.each do |patches|
        if patch = patches[local]?
          merge(fields, patch.as_h)
        end
      end
      if slot = instance.slots[local]?
        fields["children"] = slot
      end
      fields["id"] = JSON::Any.new(qualified(local, instance))
      if test = fields["test_id"]?
        fields["test_id"] = JSON::Any.new("#{instance.prefix}.#{test.as_s}")
      end
      %w[start navigate].each do |route|
        if (target = fields[route]?.try(&.as_s)) && target != "back"
          fields[route] = JSON::Any.new(qualified(target, instance))
        end
      end
      if links = fields["focus"]?
        fields["focus"] = JSON::Any.new(links.as_h.transform_values { |v| JSON::Any.new(qualified(v.as_s, instance)) })
      end
    end

    private def qualified(key, instance)
      key == instance.root ? instance.prefix : "#{instance.prefix}/#{key}"
    end

    private def merge(dest, changes)
      changes.each do |key, value|
        if key.in?("style", "props") && (style = dest[key]?)
          dest[key] = JSON::Any.new(style.as_h.merge(value.as_h))
        else
          dest[key] = value
        end
      end
    end

    private def apply_styles(fields)
      if name = fields["class"]?.try(&.as_s)
        style = @document["styles"]?.try(&.[name]?) || raise ArgumentError.new("Missing UI class '#{name}'")
        fields["style"] = JSON::Any.new(style.as_h.merge(fields["style"]?.try(&.as_h) || Map.new))
      end
      if variants = fields["sizes"]?
        variants.as_h.each do |size, patch|
          Catalog.check_style(patch.as_h)
          merge(fields, {"style" => patch}) if @size_class == size
        end
      end
    end
  end
end
