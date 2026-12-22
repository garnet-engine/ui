require "./component_inputs"

module Garnet::UI::Declarative
  # One opt-in measurement per applied style layer. This measures merging
  # the declaration, excluding child expansion, layout and painting.
  class StyleTrace
    record Entry, id : String, kind : String, name : String, duration : Time::Span
    getter entries = [] of Entry

    def measure(id, kind, name, &)
      started = Time.instant
      yield
      @entries << Entry.new(id, kind, name, Time.instant - started)
    end
  end

  # Resolve without mutating the authored tree. Child IDs, automation IDs
  # and internal navigation links are local to the component instance.
  class Templates
    private alias Map = Hash(String, JSON::Any)
    private record Instance, prefix : String, root : String, variant_name : String?, variant : Map, inputs : Map, overrides : Map, slots : Map
    @contracts = {} of String => ComponentInputs
    @ids = Set(String).new
    @active = Set(String).new

    def initialize(@document : JSON::Any, @size_class : String? = nil, @style_trace : StyleTrace? = nil)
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
      context = Instance.new(prefix, source["id"].as_s, fields["variant"]?.try(&.as_s), variant, inputs, fields["overrides"]?.try(&.as_h) || Map.new,
        fields["slots"]?.try(&.as_h) || Map.new)
      expanded = resolve(source, depth + 1, context)
      @active.delete(name)
      merge(expanded.as_h, fields.reject("type", "component", "variant", "overrides", "slots", "props", "children"), "instance", name)
      apply_styles(expanded.as_h)
      expanded
    end

    private def apply_instance(fields, local, instance)
      fields["id"] = JSON::Any.new(qualified(local, instance))
      if patch = instance.variant[local]?
        merge(fields, patch.as_h, "variant", instance.variant_name || local)
      end
      if patch = instance.inputs[local]?
        merge(fields, patch.as_h, "input", local)
      end
      if patch = instance.overrides[local]?
        merge(fields, patch.as_h, "override", local)
      end
      if slot = instance.slots[local]?
        fields["children"] = slot
      end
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

    private def merge(dest, changes, kind, name)
      changes.each do |key, value|
        next if key == "id" # The instance owns the fully qualified ID.
        if key == "style"
          apply_layer(dest, kind, name) do
            original = dest[key]?
            dest[key] = original ? JSON::Any.new(original.as_h.merge(value.as_h)) : value
          end
        elsif key == "props" && (props = dest[key]?)
          dest[key] = JSON::Any.new(props.as_h.merge(value.as_h))
        else
          dest[key] = value
        end
      end
    end

    private def apply_layer(fields, kind, name, &)
      if trace = @style_trace
        trace.measure(fields["id"].as_s, kind, name) { yield }
      else
        yield
      end
    end

    private def apply_styles(fields)
      if name = fields["class"]?.try(&.as_s)
        apply_layer(fields, "class", name) do
          style = @document["styles"]?.try(&.[name]?) || raise ArgumentError.new("Missing UI class '#{name}'")
          fields["style"] = JSON::Any.new(style.as_h.merge(fields["style"]?.try(&.as_h) || Map.new))
        end
      end
      if variants = fields["sizes"]?
        variants.as_h.each do |size, patch|
          Catalog.check_style(patch.as_h)
          merge(fields, {"style" => patch}, "size", size) if @size_class == size
        end
      end
    end
  end
end
