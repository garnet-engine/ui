module Garnet::UI::Declarative
  # Shared, stateless field definitions. Game and Workshop each bind their own
  # draft. The validator is pure and must not require a live game world.
  class FormDefinition
    alias Values = Hash(String, JSON::Any)
    STATUS  = {"form.valid" => "boolean", "form.dirty" => "boolean", "form.can_apply" => "boolean", "form.error" => "text"}
    ACTIONS = {"Apply" => "Form.apply", "Cancel" => "Form.cancel"}

    @fields : Hash(String, WidgetProperty)
    @validate : Proc(Values, String?)?

    def initialize(fields : Array(WidgetProperty), &@validate : Values -> String?)
      @fields = index(fields)
    end

    def initialize(fields : Array(WidgetProperty))
      @fields = index(fields)
    end

    private def index(fields)
      raise ArgumentError.new("Empty settings form") if fields.empty?
      fields.to_h do |field|
        raise ArgumentError.new("Reserved form field '#{field.key}'") if STATUS.has_key?(field.key)
        {field.key, field}
      end.tap do |indexed|
        raise ArgumentError.new("Duplicate form field") if indexed.size != fields.size
      end
    end

    def fields
      @fields.values
    end

    def expose(types, definitions) : Nil
      entries = @fields.transform_values do |field|
        case field.kind
        when .boolean? then "boolean"
        when .choice?  then "choice"
        when .text?    then "text"
        else                "number"
        end
      end
      entries.merge(STATUS).each do |key, kind|
        raise ArgumentError.new("Duplicate form field '#{key}'") if types.has_key?(key)
        types[key] = kind
      end
      ACTIONS.each do |name, destination|
        if definitions.has_key?(name) || definitions.values.any?(&.destination.==(destination))
          raise ArgumentError.new("Duplicate form command '#{name}'")
        end
        definitions[name] = CommandDefinition.new(destination)
      end
    end

    def sample(key : String, text : String) : JSON::Any?
      field = @fields[key]? || return
      if field.kind.choice?
        index = text.to_i?
        raise ArgumentError.new("Invalid option for #{key}") unless index && index >= 0 && index < field.choices.size
        return JSON::Any.new(field.choices[index])
      end
      text = text.in?("true", "1", "on").to_s if field.kind.boolean? && ModelSchema.valid_value?("boolean", text)
      field.parse(text)
    end

    def inspect_binding(node, issues) : Nil
      key = node.bind || return
      if STATUS.has_key?(key) && node.type.in?("text_field", "checkbox", "switch")
        issues << {node.id, "#{key} is read-only"}
      end
      field = @fields[key]? || return
      if field.kind.choice? && node.strings("options").size != field.choices.size
        issues << {node.id, "#{key} requires #{field.choices.size} options"}
      end
    end

    def error(values : Values) : String?
      @fields.each { |key, field| field.validate(values[key], "settings") }
      @validate.try(&.call(values.dup))
    rescue error : ArgumentError
      error.message || "Invalid form"
    end

    def bind(ctx : MountContext, initial = Values.new, &commit : Values -> String?) : FormSession
      ACTIONS.each_value do |destination|
        raise ArgumentError.new("Duplicate UI handler '#{destination}'") if ctx.model.handler(destination)
      end
      initial.each_key { |key| raise ArgumentError.new("Unknown form field '#{key}'") unless @fields.has_key?(key) }
      seed = @fields.to_h do |key, field|
        value = initial[key]? || field.default
        field.validate(value, "settings")
        {key, value}
      end
      FormSession.new(self, ctx, seed, commit)
    end
  end

  class FormSession
    alias Values = FormDefinition::Values
    property on_change : Proc(String, Nil)?
    property on_action : Proc(String, Nil)?
    @revision = 0_u64
    @saving = false
    getter? dirty = false
    @error : String?
    @save_error : String?

    def initialize(@definition : FormDefinition, ctx : MountContext, @saved : Values, @commit : Proc(Values, String?))
      @draft = @saved.dup
      @error = @definition.error(@draft)
      @definition.fields.each { |field| connect(ctx, field) }
      ctx.model.flags["form.dirty"] = ComputedTarget(Bool).new { dirty? }
      ctx.model.flags["form.valid"] = ComputedTarget(Bool).new { @error.nil? }
      ctx.model.flags["form.can_apply"] = ComputedTarget(Bool).new { can_apply? }
      ctx.values["form.error"] = ComputedTarget(String).new { @error || @save_error || "" }
      ctx.model.handle("Form.apply") do |command|
        if apply
          @on_action.try(&.call(command.action))
        else
          command.activation.try(&.prevent_default)
        end
      end
      ctx.model.handle("Form.cancel") do |command|
        cancel
        @on_action.try(&.call(command.action))
      end
    end

    def can_apply? : Bool
      !@saving && !@error && dirty?
    end

    def apply : Bool
      return false unless can_apply?
      @saving = true
      begin
        @save_error = @commit.call(@draft.dup)
        return false if @save_error
        @saved = @draft.dup
        @dirty = false
        true
      ensure
        @saving = false
      end
    end

    def cancel : Nil
      return if @saving
      @draft = @saved.dup
      changed
    end

    private def changed
      @revision &+= 1
      @dirty = @draft != @saved
      @save_error = nil
      @error = @definition.error(@draft)
    end

    private def target(key, read : Proc(JSON::Any, T), encode : Proc(T, JSON::Any)) : Target(T) forall T
      ProcTarget(T).new(revision: -> { @revision.as(UInt64?) }, read: -> { read.call(@draft[key]) },
        write: ->(edit : T) {
          value = encode.call(edit)
          unless @saving || @draft[key] == value
            @draft[key] = value
            changed
            @on_change.try(&.call(key))
          end
          nil
        })
    end

    private def number(field, value)
      original = @saved[field.key]
      # UI sliders use Float32. Restoring a displayed value must also
      # restore the original JSON number, including its precision.
      return original if original.raw.as(Int64 | Float64).to_f32 == value
      if field.kind.integer? && value.finite? && value == value.round && value.to_f64.in?(Int32::MIN..Int32::MAX)
        JSON::Any.new(value.to_i64)
      else
        JSON::Any.new(value.to_f64)
      end
    end

    private def connect(ctx, field)
      key = field.key
      case field.kind
      when .text?
        ctx.values[key] = target(key, ->(v : JSON::Any) { v.as_s }, ->(v : String) { JSON::Any.new(v) })
      when .boolean?
        ctx.model.flags[key] = target(key, ->(v : JSON::Any) { v.as_bool }, ->(v : Bool) { JSON::Any.new(v) })
      when .choice?
        options = field.choices
        ctx.model.choices[key] = target(key, ->(v : JSON::Any) { options.index(v.as_s?) },
          ->(i : Int32?) { JSON::Any.new(i && i >= 0 ? options[i]? : nil) })
      else
        ctx.model.numbers[key] = target(key, ->(v : JSON::Any) { v.raw.as(Int64 | Float64).to_f32 },
          ->(v : Float32) { number(field, v) })
      end
    end
  end
end
