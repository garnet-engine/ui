module Garnet::UI::Declarative
  # Project controls declare their own scalar fields once. The editor can use
  # the same conversion and constraints that are checked on document load.
  struct WidgetProperty
    enum Kind
      Number
      Integer
      Boolean
      Text
      Choice
    end

    # These keys are consumed by the document even on project controls.
    # Existing common fields can still be exposed with Catalog.register's fields.
    private RESERVED = %w[id type children style class sizes states motion test_id text markup locale_key
      component props slot slots overrides variant bind action arguments value options role accessible_name reading_order focus initial_focus start
      bind_motion bind_enabled bind_selected bind_visible bind_divisor tooltip navigate format modal
      transition_ms row_height divisor checked multiline drop_collection]

    getter key : String
    getter label : String
    getter kind : Kind
    getter default : JSON::Any
    getter minimum : Float64?
    getter maximum : Float64?

    def self.number(key, default : Number, *, minimum : Number? = nil, maximum : Number? = nil, label = nil)
      new(key, label, :number, JSON::Any.new(default.to_f64), minimum.try(&.to_f64), maximum.try(&.to_f64))
    end

    def self.integer(key, default : Int32, *, minimum : Int32? = nil, maximum : Int32? = nil, label = nil)
      new(key, label, :integer, JSON::Any.new(default.to_i64), minimum.try(&.to_f64), maximum.try(&.to_f64))
    end

    def self.boolean(key, default : Bool, *, label = nil)
      new(key, label, :boolean, JSON::Any.new(default))
    end

    def self.text(key, default : String, *, label = nil)
      new(key, label, :text, JSON::Any.new(default))
    end

    def self.choice(key, default : String, choices : Array(String), *, label = nil)
      raise ArgumentError.new("Invalid choices for #{key}") if choices.any?(&.blank?) || choices.uniq.size != choices.size
      new(key, label, :choice, JSON::Any.new(default), choices: choices.dup)
    end

    private def initialize(@key, label : String?, @kind, @default, @minimum = nil, @maximum = nil, @choices = [] of String)
      @label = label || @key.tr("_", " ").capitalize
      if @key.blank? || @label.blank? || RESERVED.includes?(@key)
        raise ArgumentError.new("Invalid or reserved widget property '#{@key}'")
      end
      if @minimum.try { |limit| !limit.finite? } || @maximum.try { |limit| !limit.finite? }
        raise ArgumentError.new("Invalid bounds for #{@key}")
      end
      validate(@default, "default")
    end

    def choices
      @choices.dup
    end

    def schema : JSON::Any
      type = @kind.text? || @kind.choice? ? "string" : @kind.to_s.downcase
      fields = {"type" => JSON::Any.new(type), "title" => JSON::Any.new(@label), "default" => @default}
      @minimum.try { |limit| fields["minimum"] = JSON::Any.new(limit) }
      @maximum.try { |limit| fields["maximum"] = JSON::Any.new(limit) }
      fields["enum"] = JSON::Any.new(@choices.map { |item| JSON::Any.new(item) }) if @kind.choice?
      JSON::Any.new(fields)
    end

    def parse(text : String) : JSON::Any
      value = case @kind
              when .number?  then JSON::Any.new(text.strip.to_f64?)
              when .integer? then JSON::Any.new(text.strip.to_i32?.try(&.to_i64))
              when .boolean? then JSON::Any.new(text == "true" ? true : (text == "false" ? false : nil))
              else                JSON::Any.new(text)
              end
      validate(value, "input")
      value
    end

    def validate(value : JSON::Any, id : String) : Nil
      valid = case @kind
              when .number?  then in_range?(value.raw.as?(Int64 | Float64))
              when .integer? then in_range?(value.as_i64?) && value.as_i64.in?(Int32::MIN..Int32::MAX)
              when .boolean? then value.raw.is_a?(Bool)
              when .text?    then value.raw.is_a?(String)
              when .choice?  then @choices.includes?(value.as_s?)
              end
      return if valid
      expected = @kind.choice? ? @choices.join(" or ") : @kind.to_s.downcase
      @minimum.try { |limit| expected += " >= #{limit}" }
      @maximum.try { |limit| expected += " <= #{limit}" }
      raise ArgumentError.new("#{id}.#{@key} expects #{expected}")
    end

    private def in_range?(number)
      return false unless number && number.to_f32.finite?
      @minimum.try { |limit| return false unless number >= limit }
      @maximum.try { |limit| return false unless number <= limit }
      true
    end
  end
end
