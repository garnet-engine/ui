require "./image_geometry"

require "./widget_property"

module Garnet::UI::Declarative
  # One description for the palette, inspector, document validator and builder.
  record WidgetDefinition, group : String, fields : Array(String), container : Bool = false,
    builder : Proc(NodeSpec, MountContext, Entity)? = nil,
    properties : Array(WidgetProperty) = [] of WidgetProperty

  class Catalog
    TEXT    = %w[text locale_key bind]
    RANGE   = %w[value bind]
    ENTRIES = {
      "panel"       => WidgetDefinition.new("Layout", %w[bind_selected], true),
      "row"         => WidgetDefinition.new("Layout", %w[bind_selected], true),
      "column"      => WidgetDefinition.new("Layout", %w[bind_selected], true),
      "stack"       => WidgetDefinition.new("Layout", %w[start], true),
      "scroll_view" => WidgetDefinition.new("Layout", %w[bind_selected], true),
      "spacer"      => WidgetDefinition.new("Layout", [] of String),
      "label"       => WidgetDefinition.new("Content", TEXT + %w[format]),
      "rich_text"   => WidgetDefinition.new("Content", %w[markup locale_key bind]),
      "image"       => WidgetDefinition.new("Content", %w[source crop slice mask bind]),
      "shape"       => WidgetDefinition.new("Content", %w[shape gradient_end]),
      "progress"    => WidgetDefinition.new("Content", RANGE + %w[divisor bind_divisor warning_below_percent warning_color]),
      "button"      => WidgetDefinition.new("Controls", TEXT + %w[action navigate format bind_selected drop_collection]),
      "checkbox"    => WidgetDefinition.new("Controls", %w[text locale_key checked bind]),
      "switch"      => WidgetDefinition.new("Controls", %w[text locale_key checked bind]),
      "slider"      => WidgetDefinition.new("Controls", RANGE + %w[minimum maximum step]),
      "text_field"  => WidgetDefinition.new("Controls", %w[text bind multiline]),
      "radio_group" => WidgetDefinition.new("Controls", %w[options selected bind]),
      "select"      => WidgetDefinition.new("Controls", %w[options selected bind]),
      "tabs"        => WidgetDefinition.new("Controls", %w[options selected bind], true),
      "collection"  => WidgetDefinition.new("Content", %w[bind action columns min_cell_width row_height bind_filter sort_by descending draggable empty_text loading_text error_text], true),
      "list"        => WidgetDefinition.new("Content", %w[items row_height bind action]),
    }
    STYLE_KEYS = %w[direction writing_direction padding_start padding_end margin_start margin_end
      align justify width height min_width max_width min_height max_height basis
      wrap absolute pin_right pin_bottom x y gap grow shrink padding padding_top padding_left padding_right padding_bottom
      margin margin_top margin_left margin_right margin_bottom border radius border_color font_size
      text_align text_direction text_wrap line_height max_lines font_family
      background foreground visible clip enabled opacity border_left border_right border_top border_bottom]

    # Register project controls once at startup in both the game and Workshop.
    def self.register(kind : String, fields = [] of String, *, container = false,
                      properties = [] of WidgetProperty, &builder : NodeSpec, MountContext -> Entity) : Nil
      raise ArgumentError.new("Invalid or duplicate widget type #{kind}") if kind.blank? || ENTRIES.has_key?(kind)
      names = fields + properties.map(&.key)
      raise ArgumentError.new("Duplicate fields on #{kind}") unless names.uniq.size == names.size
      ENTRIES[kind] = WidgetDefinition.new("Project", names, container, builder, properties.dup)
      VALID_TYPES << kind
    end

    def self.lookup(kind : String) : WidgetDefinition
      ENTRIES[kind]? || raise ArgumentError.new("Unknown UI node type '#{kind}'")
    end

    def self.check_style(style)
      style.each_key do |key|
        if STYLE_KEYS.includes?(key)
          check_property(key, style[key])
          next
        end
        next if key.starts_with?("x-")
        raise ArgumentError.new("Unknown UI style property '#{key}'")
      end
    end

    private def self.check_property(key, value)
      case key
      when "text_align", "text_direction", "text_wrap", "line_height", "max_lines", "font_family"
        check_text(key, value)
      when "wrap", "visible", "clip", "enabled", "absolute", "pin_right", "pin_bottom"
        value.as_bool
      when "min_width", "min_height", "max_width", "max_height", "basis", "width", "height"
        length = value.to_s.rchop('%').to_f32?
        raise ArgumentError.new("Invalid #{key}") unless length && length.finite? && length >= 0
      when "padding_start", "padding_end", "margin_start", "margin_end"
        check_logical_spacing(key, value)
      else
        check_alignment(key, value)
      end
    end

    private def self.check_text(key, value)
      number = value.raw.as?(Int64 | Float64)
      valid = case key
              when "font_family"    then value.as_s?.try { |name| FontLibrary.fetch(name) }
              when "text_align"     then value.as_s?.in?("start", "center", "end")
              when "text_direction" then value.as_s?.in?("auto", "ltr", "rtl")
              when "text_wrap"      then value.as_s?.in?("word", "break_word")
              when "line_height"    then number && number.to_f32 > 0 && number <= 16_384
              when "max_lines"      then number && number.in?(1..4096) && number == number.floor
              end
      raise ArgumentError.new("Invalid #{key}") unless valid
    end

    private def self.check_logical_spacing(key, value)
      number = value.raw.as?(Int64 | Float64).try(&.to_f32)
      raise ArgumentError.new("Invalid #{key}") unless number && number.finite? && (key.starts_with?("margin") || number >= 0)
    end

    private def self.check_alignment(key, value)
      case key
      when "align"
        raise ArgumentError.new("Invalid alignment") unless value.as_s.in?("center", "start", "end", "stretch")
      when "writing_direction"
        raise ArgumentError.new("Invalid writing direction") unless value.as_s?.in?("ltr", "rtl", "inherit")
      when "direction"
        raise ArgumentError.new("Invalid direction") unless value.as_s.in?("column", "row", "column_reverse", "row_reverse")
      when "justify"
        raise ArgumentError.new("Invalid justification") unless value.as_s.in?("center", "start", "end", "space_between", "space_around", "space_evenly")
      end
    end
  end

  class NodeSpec
    @image_geometry : ImageGeometry?

    def image_geometry : ImageGeometry
      @image_geometry || raise ArgumentError.new("#{@id} is not an image")
    end

    def number(key, fallback = 0_f32)
      @attributes[key]?.try { |v| v.raw.as(Int64 | Float64).to_f32 } || fallback
    end

    def strings(key)
      @attributes[key]?.try(&.as_a.map(&.as_s)) || [] of String
    end

    def flag?(key)
      @attributes[key]?.try(&.as_bool) || false
    end

    def validate_fields
      definition = Catalog.lookup(@type)
      resolve_properties(definition.properties)
      if !definition.container && !@children.empty?
        raise ArgumentError.new("#{@id} cannot contain children")
      end
      if definition.fields.includes?("options")
        count = strings("options").size
        unless number("selected").to_i.in?(0...count)
          raise ArgumentError.new("#{@id} needs a valid selection and at least one option")
        end
        if @type == "tabs" && @children.size != count
          raise ArgumentError.new("#{@id} needs one page per tab")
        end
      end
      if @type == "slider"
        raise ArgumentError.new("Invalid slider range for #{@id}") unless number("minimum") < number("maximum", 1_f32) && number("step") >= 0
      end
      validate_warning
      validate_content
      check_inputs
      raise ArgumentError.new("A stack needs a page") if @type == "stack" && @children.empty?
    end

    private def validate_warning
      return unless @attributes.has_key?("warning_below_percent") || @attributes.has_key?("warning_color")
      raise ArgumentError.new("Only progress bars support warnings on #{@id}") unless @type == "progress"
      if limit = @attributes["warning_below_percent"]?
        value = limit.raw
        unless value.is_a?(Int64 | Float64) && value.in?(0..100)
          raise ArgumentError.new("Expected warning_below_percent in 0..100 on #{@id}")
        end
      end
      validate_warning_color(@attributes["warning_color"]) if @attributes.has_key?("warning_color")
    end

    private def validate_warning_color(color)
      @style.resolve_color(color.as_s? || "", Theme.dark)
    rescue error : ArgumentError
      raise ArgumentError.new("Invalid warning_color on #{@id} (#{error.message})")
    end

    private def resolve_properties(properties)
      return if properties.empty?
      @attributes = @attributes.dup
      properties.each do |property|
        if value = @attributes[property.key]?
          property.validate(value, @id)
        else
          @attributes[property.key] = property.default
        end
      end
    end

    # Effective number of cells in a collection's measured viewport.
    def collection_columns(width : Float32) : Int32
      return number("columns", 1_f32).to_i unless @attributes.has_key?("min_cell_width")
      (width / number("min_cell_width")).clamp(1_f32, number("columns", 16_f32)).to_i
    end

    private def check_collection
      columns = number("columns", 1_f32)
      raise ArgumentError.new("Use 1 to 16 columns") unless columns.in?(1_f32..16_f32) && columns == columns.floor
      raise ArgumentError.new("Invalid minimum cell width") unless number("min_cell_width", 1_f32).in?(1_f32..16384_f32)
      raise ArgumentError.new("Invalid row height") unless number("row_height", 44_f32).in?(1_f32..16384_f32)
      %w[bind_filter sort_by empty_text loading_text error_text].each { |key| @attributes[key]?.try(&.as_s) }
      %w[descending draggable].each { |key| @attributes[key]?.try(&.as_bool) }
      @children.each(&.check_cell)
    end

    protected def check_cell : Nil
      if @type == "select" || @attributes.has_key?("tooltip")
        raise ArgumentError.new("Place popup controls outside recycled cells: #{@id}")
      end
      raise ArgumentError.new("Cannot nest a collection inside a cell: #{@id}") if @type == "collection"
      if @bind.try(&.starts_with?("item.")) && @type.in?("text_field", "checkbox", "switch", "slider", "radio_group", "tabs")
        raise ArgumentError.new("Item fields are read-only: #{@id}. Use a button command instead")
      end
      @children.each(&.check_cell)
    end

    private def check_inputs
      check_collection if @type == "collection"
      %w[bind_visible bind_enabled bind_selected bind_divisor drop_collection tooltip accessible_name navigate format].each { |key| @attributes[key]?.try(&.as_s) }
      %w[initial_focus modal checked multiline].each { |key| @attributes[key]?.try(&.as_bool) }
      if order = @attributes["reading_order"]?
        unless (value = order.as_i64?) && Int32::MIN <= value <= Int32::MAX
          raise ArgumentError.new("reading_order on #{@id} must be a signed 32-bit integer")
        end
      end
      if links = @attributes["focus"]?
        links.as_h.each do |direction, target|
          raise ArgumentError.new("Invalid focus direction on #{@id}") unless direction.in?("left", "right", "up", "down")
          target.as_s
        end
      end
      strings("items") if @type == "list"
      if @attributes["bind_selected"]? && !@type.in?("button", "panel", "row", "column", "scroll_view")
        raise ArgumentError.new("Unsupported bind_selected on #{@id}")
      end
      validate_graphic if @type.in?("image", "shape")
    end

    private def validate_graphic
      if @type == "image"
        raise ArgumentError.new("Missing texture source on #{@id}") if @attributes["source"]?.try(&.as_s.presence).nil?
        @image_geometry = ImageGeometry.new(@attributes, @id)
      end
      key = @type == "image" ? "mask" : "shape"
      if kind = @attributes[key]?
        raise ArgumentError.new("Invalid #{key} on #{@id}") unless kind.as_s.in?("circle", "diamond", "rectangle", "triangle")
      end
      @attributes["gradient_end"]?.try { |color| StyleSpec.new(foreground: color.as_s).resolved_foreground(Theme.dark) }
    end

    private def validate_content
      Role.parse(@attributes["role"].as_s) if @attributes.has_key?("role")
      raise ArgumentError.new("Invalid row height") if number("row_height", 28_f32) <= 0
      raise ArgumentError.new("Invalid divisor") if number("divisor", 1_f32) <= 0
      raise ArgumentError.new("Invalid transition time") if number("transition_ms") < 0
      if states = @attributes["states"]?
        states.as_h.each do |state, changes|
          raise ArgumentError.new("Invalid state '#{state}'") unless state.in?("disabled", "focus", "pressed", "hover", "selected", "normal")
          changes.as_h.each_key do |key|
            raise ArgumentError.new("Invalid state paint '#{key}'") unless key.in?("background", "border", "border_color", "radius", "opacity")
          end
          StyleSpec.from_any(changes).to_box_style(Theme.dark)
        end
      end
    end
  end
end
