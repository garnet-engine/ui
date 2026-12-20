module Garnet::UI::Declarative
  # Runtime targets can wrap ECS fields, read-only computations or editable
  # preview data. The same key may feed several properties on different widgets.
  class Model
    getter numbers = {} of String => Target(Float32)
    getter flags = {} of String => Target(Bool)
    getter choices = {} of String => Target(Int32?)
    getter collections = {} of String => Collection
    getter lists = {} of String => Target(Array(String))
    getter commands = Set(String).new

    def initialize(@strict = false)
    end

    def wire(node : Entity, spec : NodeSpec, ctx : MountContext, *, commands_checked = false) : Nil
      if @strict && !commands_checked && (action = spec.action) && !commands.includes?(action)
        raise ArgumentError.new("Unknown command '#{action}' on #{spec.id}")
      end
      condition(spec, "bind_visible") { |target, key| UI.bind(node, Bind.compute(Shown) { target.read }.named("Visible · #{key}")) }
      condition(spec, "bind_enabled") do |target, key|
        UI.bind(node, Bind.apply(-> { target.read }) { |entity, value| entity << entity[Style].with_enabled(value) }.named("Enabled · #{key}"))
      end
      condition(spec, "bind_selected") { |target, key| UI.bind(node, Bind.compute(Checked) { target.read }.named("Selected · #{key}")) }
      return if spec.type == "collection"
      return unless key = spec.bind
      link(node, spec, key, ctx)
    end

    private def condition(spec, property, &)
      if key = spec.attributes[property]?.try(&.as_s)
        if target = flags[key]?
          yield target, key
        elsif @strict
          raise ArgumentError.new("Missing boolean '#{key}' for #{spec.id}.#{property}")
        end
      end
    end

    private def link(node, spec, key, ctx)
      if spec.type == "image"
        return if ctx.values.has_key?(key)
      elsif spec.type == "list"
        return if lists.has_key?(key)
      elsif spec.type.in?("label", "button", "rich_text")
        return if ctx.values.has_key?(key)
        if (value = numbers[key]?) && spec.type != "rich_text"
          pattern = spec.attributes["format"]?.try(&.as_s) || "{}"
          return UI.bind(node, Bind.text { format_number(pattern, value.read) }.named("Text · #{key}"))
        end
      elsif binding = control(spec, key, ctx)
        return UI.bind(node, binding.named(control_label(spec, key)))
      end
      raise ArgumentError.new("Missing or incompatible binding '#{key}' on #{spec.id}") if @strict
    end

    private def control_label(spec, key)
      return "Value · #{key}" unless spec.type == "progress"
      divisor = spec.attributes["bind_divisor"]?.try(&.as_s)
      divisor ? "Fill · #{key} / #{divisor}" : "Fill · #{key}"
    end

    private def format_number(pattern, number)
      return pattern.gsub("{}", number.to_s) unless pattern.includes?("{:.0f}")
      pattern.gsub("{:.0f}", "%.0f" % number)
    end

    private def progress(spec, number)
      if key = spec.attributes["bind_divisor"]?.try(&.as_s)
        maximum = numbers[key]?
        raise ArgumentError.new("Missing numeric '#{key}' on #{spec.id}") if @strict && !maximum
      end
      fallback = spec.number("divisor", 1_f32)
      Bind.value(Amount, ComputedTarget(Float32).new do
        limit = maximum.try(&.read) || fallback
        limit > 0 ? (number.read / limit).clamp(0_f32, 1_f32) : 0_f32
      end)
    end

    private def control(spec, key, ctx)
      case spec.type
      when "slider" then numbers[key]?.try { |target| Bind.value(Amount, target) }
      when "progress"
        numbers[key]?.try { |number| progress(spec, number) }
      when "checkbox", "switch"            then flags[key]?.try { |target| Bind.value(Checked, target) }
      when "radio_group", "tabs", "select" then choices[key]?.try { |target| Bind.value(Choice, target) }
      when "text_field"                    then ctx.values[key]?.try { |target| Bind.new(TextSync.new(target)) }
      end
    end
  end

  private class TextSync < Binding
    @last : String?

    def initialize(@source : Target(String))
    end

    def sync(entity : Entity) : Bool
      buffer = entity[Editable].field.buffer
      return false if buffer.composition
      if @last && buffer.text != @last && @source.writable?
        @source.write(buffer.text)
      end
      value = @source.read
      changed = value != buffer.text
      buffer.replace_all(value) if changed
      @last = value
      changed
    end

    def fingerprint : UInt64?
      @last.try(&.hash)
    end
  end
end
