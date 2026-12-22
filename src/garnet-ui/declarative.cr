require "./writing_direction"
require "./widget_flow"
require "./widget_templates"
require "./widget_catalog"
require "./widget_mount"
require "./model_schema"
require "./collection"
require "./collection_mount"

module Garnet::UI
  # Versioned `.theme.json` (`garnet-theme-v1`) design-token document.
  class ThemeAsset
    SCHEMA  = "garnet-theme-v1"
    VERSION = 1

    getter base : String
    getter colors : Hash(String, String)
    getter spacing : Hash(String, Float32)
    getter radii : Hash(String, Float32)
    getter typography : Hash(String, Float32)

    def initialize(@base : String = "dark",
                   @colors : Hash(String, String) = {} of String => String,
                   @spacing : Hash(String, Float32) = {} of String => Float32,
                   @radii : Hash(String, Float32) = {} of String => Float32,
                   @typography : Hash(String, Float32) = {} of String => Float32)
      unless @base == "dark" || @base == "light"
        raise ArgumentError.new("Theme base must be 'dark' or 'light'")
      end
    end

    def self.from_json(json : String) : self
      from_any(JSON.parse(json))
    end

    def self.from_any(any : JSON::Any) : self
      obj = any.as_h? || raise ArgumentError.new("Theme document must be a JSON object")
      schema = obj["schema"]?.try(&.as_s?)
      raise ArgumentError.new("Expected schema #{SCHEMA}") unless schema == SCHEMA
      base = obj["base"]?.try(&.as_s?) || "dark"
      colors = parse_string_map(obj["colors"]?)
      spacing = parse_float_map(obj["spacing"]?)
      radii = parse_float_map(obj["radii"]?)
      typography = parse_float_map(obj["typography"]?)
      new(base, colors, spacing, radii, typography)
    end

    def to_theme : Theme
      seed = @base == "light" ? Theme.light : Theme.dark
      color_map = {} of Symbol => Garnet::Color
      @colors.each do |name, hex|
        parsed = Text::RichText.parse_hex_color(hex) || raise ArgumentError.new("Invalid hex color '#{hex}' for token '#{name}'")
        color_map[token_symbol(name)] = parsed
      end
      seed.with_tokens(
        colors: color_map,
        spacing: symbol_float_map(@spacing),
        radii: symbol_float_map(@radii),
        typography: symbol_float_map(@typography)
      )
    end

    def to_json(io : IO) : Nil
      JSON.build(io) do |json|
        json.object do
          json.field "schema", SCHEMA
          json.field "version", VERSION
          json.field "base", @base
          json.field "colors", @colors
          json.field "spacing", @spacing
          json.field "radii", @radii
          json.field "typography", @typography
        end
      end
    end

    private def self.parse_string_map(any : JSON::Any?) : Hash(String, String)
      result = {} of String => String
      any.try(&.as_h?).try &.each do |k, v|
        result[k] = v.as_s? || raise ArgumentError.new("Theme color '#{k}' must be a hex string")
      end
      result
    end

    private def self.parse_float_map(any : JSON::Any?) : Hash(String, Float32)
      result = {} of String => Float32
      any.try(&.as_h?).try &.each do |k, v|
        num = v.as_f? || v.as_i?.try(&.to_f64) || raise ArgumentError.new("Theme numeric token '#{k}' must be a number")
        result[k] = num.to_f32
      end
      result
    end

    private def symbol_float_map(map : Hash(String, Float32)) : Hash(Symbol, Float32)
      out = {} of Symbol => Float32
      map.each { |k, v| out[token_symbol(k)] = v }
      out
    end

    private def token_symbol(name : String) : Symbol
      KNOWN_TOKENS[name]? || raise ArgumentError.new("Unsupported theme token '#{name}'")
    end

    KNOWN_TOKENS = {
      "background"         => :background,
      "surface"            => :surface,
      "popover"            => :popover,
      "foreground"         => :foreground,
      "muted"              => :muted,
      "primary"            => :primary,
      "primary_foreground" => :primary_foreground,
      "accent"             => :accent,
      "border"             => :border,
      "input"              => :input,
      "ring"               => :ring,
      "destructive"        => :destructive,
      "none"               => :none,
      "xs"                 => :xs,
      "sm"                 => :sm,
      "md"                 => :md,
      "lg"                 => :lg,
      "xl"                 => :xl,
      "pill"               => :pill,
    }
  end

  # Declarative `.ui.json` (`garnet-ui-v1`) retained widget tree format with
  # value bindings, localization keys, theme tokens, and action links.
  module Declarative
    SCHEMA  = "garnet-ui-v1"
    VERSION = 1

    VALID_TYPES = Catalog::ENTRIES.keys

    # Runtime environment passed when instantiating a `Document` into entities.
    class MountContext
      getter fonts : Text::RichFontSet
      getter theme : Theme
      # The values nodes with a `"bind"` key show, by key. Each becomes a
      # `Bind` on the node, read when its revision moves.
      getter values : Hash(String, Target(String))
      getter messages : Garnet::Localization::Messages?
      getter locale : String
      getter writing_direction : Layout::WritingDirection?
      getter on_action : Proc(String, Nil)?
      getter on_item : Proc(String, String, Nil)?
      getter textures : Hash(String, Graphics::TextureRegion)
      getter model : Model
      getter? reduced_motion : Bool

      def initialize(fonts : Text::RichFontSet | Text::FontFamily,
                     @theme : Theme = Theme.dark,
                     @values : Hash(String, Target(String)) = {} of String => Target(String),
                     @messages : Garnet::Localization::Messages? = nil,
                     locale : String? = nil,
                     @on_action : Proc(String, Nil)? = nil,
                     @model = Model.new, @textures = {} of String => Graphics::TextureRegion,
                     @reduced_motion = false, @on_item : Proc(String, String, Nil)? = nil,
                     writing_direction : Layout::WritingDirection? = nil)
        @locale = locale || "en"
        @writing_direction = writing_direction || locale.try { |tag| UI.writing_direction(tag) }
        @fonts = fonts.is_a?(Text::RichFontSet) ? fonts : Text::RichFontSet.new(fonts)
      end

      def resolve_text(spec : NodeSpec) : String
        if (key = spec.locale_key) && (msgs = @messages)
          return msgs.format(@locale, key)
        end
        spec.markup || spec.text || ""
      end
    end

    # Declarative style properties parsed from JSON.
    struct StyleSpec
      getter direction : String?
      getter align : String?
      getter justify : String?
      getter width : Float32?
      getter height : Float32?
      getter width_percent : Float32?
      getter height_percent : Float32?
      getter grow : Float32?
      getter shrink : Float32?
      getter gap : Float32?
      getter gap_token : String?
      getter padding : Float32?
      getter padding_token : String?
      getter margin : Float32?
      getter border : Float32?
      getter radius : Float32?
      getter radius_token : String?
      getter font_size : Float32?
      getter font_size_token : String?
      getter background : String?
      getter foreground : String?
      getter border_color : String?
      getter? clip : Bool
      getter extra : Hash(String, JSON::Any)
      getter? visible : Bool
      getter? enabled : Bool

      def initialize(@direction = nil, @align = nil, @justify = nil,
                     @width = nil, @height = nil, @width_percent = nil, @height_percent = nil,
                     @grow = nil, @shrink = nil, @gap = nil, @gap_token = nil,
                     @padding = nil, @padding_token = nil, @margin = nil, @border = nil,
                     @radius = nil, @radius_token = nil, @font_size = nil, @font_size_token = nil,
                     @background = nil, @foreground = nil, @border_color = nil,
                     @clip = false, @visible = true, @enabled = true, @extra = {} of String => JSON::Any)
      end

      def self.from_any(any : JSON::Any?) : self
        return new unless any
        h = any.as_h
        Catalog.check_style(h)
        w, wp = parse_dim(h["width"]?)
        ht, hp = parse_dim(h["height"]?)
        gap_n, gap_t = parse_num_or_token(h["gap"]?)
        pad_n, pad_t = parse_num_or_token(h["padding"]?)
        rad_n, rad_t = parse_num_or_token(h["radius"]?)
        fs_n, fs_t = parse_num_or_token(h["font_size"]?)
        new(
          direction: h["direction"]?.try(&.as_s?),
          align: h["align"]?.try(&.as_s?),
          justify: h["justify"]?.try(&.as_s?),
          width: w, height: ht, width_percent: wp, height_percent: hp,
          grow: opt_f32(h["grow"]?), shrink: opt_f32(h["shrink"]?),
          gap: gap_n, gap_token: gap_t, padding: pad_n, padding_token: pad_t,
          margin: opt_f32(h["margin"]?), border: opt_f32(h["border"]?),
          radius: rad_n, radius_token: rad_t, font_size: fs_n, font_size_token: fs_t,
          background: h["background"]?.try(&.as_s?),
          foreground: h["foreground"]?.try(&.as_s?),
          border_color: h["border_color"]?.try(&.as_s?),
          clip: h["clip"]?.try(&.as_bool?) || false,
          visible: h["visible"]?.try(&.as_bool?) != false,
          enabled: h["enabled"]?.try(&.as_bool?) != false, extra: h
        )
      end

      def to_ui_style(theme : Theme, default_direction : Layout::Direction = Layout::Direction::Column) : UI::Style
        layout = Layout::Style.new(
          width: resolve_dim(@width, @width_percent),
          height: resolve_dim(@height, @height_percent),
          direction: parse_direction(@direction, default_direction),
          writing_direction: @extra["writing_direction"]?.try { |value| Layout::WritingDirection.parse?(value.as_s) },
          padding_start: scalar("padding_start"), padding_end: scalar("padding_end"),
          margin_start: scalar("margin_start"), margin_end: scalar("margin_end"),
          min_width: dimension("min_width"), max_width: dimension("max_width"),
          min_height: dimension("min_height"), max_height: dimension("max_height"), basis: dimension("basis"),
          pin_right: @extra["pin_right"]?.try(&.as_bool) || false,
          pin_bottom: @extra["pin_bottom"]?.try(&.as_bool) || false,
          absolute: @extra["absolute"]?.try(&.as_bool) || false, wrap: @extra["wrap"]?.try(&.as_bool) || false,
          x: scalar("x") || 0, y: scalar("y") || 0,
          padding_left: scalar("padding_left"), padding_right: scalar("padding_right"),
          padding_top: scalar("padding_top"), padding_bottom: scalar("padding_bottom"),
          margin_left: scalar("margin_left"), margin_right: scalar("margin_right"),
          margin_top: scalar("margin_top"), margin_bottom: scalar("margin_bottom"),
          align: parse_align(@align),
          justify: parse_justify(@justify),
          grow: @grow || 0_f32,
          shrink: @shrink || 1_f32,
          gap: resolve_spacing_value(@gap, @gap_token, theme),
          padding: resolve_spacing_value(@padding, @padding_token, theme),
          margin: @margin || 0_f32,
          border: @border || 0_f32
        )
        bg = @background.try { |spec| resolve_color(spec, theme) }
        UI::Style.new(layout: layout, background: bg, clip: @clip, visible: @visible, enabled: @enabled)
      end

      private def dimension(key)
        resolve_dim(*StyleSpec.parse_dim(@extra[key]?))
      end

      private def scalar(key)
        @extra[key]?.try { |value| value.raw.as(Int64 | Float64).to_f32 }
      end

      private def resolve_dim(points : Float32?, pct : Float32?) : Layout::Length?
        return Layout::Length.percent(pct) if pct
        points.try { |val| Layout::Length.points(val) }
      end

      private def resolve_spacing_value(num : Float32?, token : String?, theme : Theme) : Float32
        num || token.try { |tok| resolve_spacing(tok, theme) } || 0_f32
      end

      def resolved_font_size(theme : Theme, default : Float32 = 16_f32) : Float32
        return @font_size.as(Float32) if @font_size
        if tok = @font_size_token
          if sym = ThemeAsset::KNOWN_TOKENS[tok]?
            return theme.font_size(sym)
          end
        end
        default
      end

      def resolved_foreground(theme : Theme) : Garnet::Color
        if spec = @foreground
          return resolve_color(spec, theme)
        end
        theme.color?(:foreground) || Garnet::Color::WHITE
      end

      def to_box_style(theme : Theme) : BoxStyle?
        rad = @radius || @radius_token.try { |tok| resolve_radius(tok, theme) } || 0_f32
        border_w = @border || 0_f32
        return if rad == 0_f32 && border_w == 0_f32 && @border_color.nil? && !decorated?
        bg = @background.try { |spec| resolve_color(spec, theme) }
        bc = @border_color.try { |spec| resolve_color(spec, theme) } || theme.color?(:border)
        bdr = (border_w > 0 && bc) ? Border.new(border_w, bc) : nil
        BoxStyle.new(fill: bg, radius: rad, opacity: scalar("opacity") || 1_f32,
          left: edge("left", bdr, theme), right: edge("right", bdr, theme),
          top: edge("top", bdr, theme), bottom: edge("bottom", bdr, theme))
      end

      private def decorated?
        @extra.has_key?("opacity") || @extra.each_key.any?(&.starts_with?("border_"))
      end

      private def edge(side, fallback, theme)
        return fallback unless value = @extra["border_#{side}"]?
        width = value["width"].raw.as(Int64 | Float64).to_f32
        Border.new(width, resolve_color(value["color"].as_s, theme))
      end

      def resolve_color(spec : String, theme : Theme) : Garnet::Color
        if spec.starts_with?('#')
          return Text::RichText.parse_hex_color(spec) || raise ArgumentError.new("Invalid color '#{spec}'")
        end
        if sym = ThemeAsset::KNOWN_TOKENS[spec]?
          return theme.color(sym)
        end
        raise ArgumentError.new("Unknown color token '#{spec}'")
      end

      private def resolve_spacing(token : String, theme : Theme) : Float32
        sym = ThemeAsset::KNOWN_TOKENS[token]? || raise ArgumentError.new("Unknown spacing token '#{token}'")
        theme.spacing(sym)
      end

      private def resolve_radius(token : String, theme : Theme) : Float32
        sym = ThemeAsset::KNOWN_TOKENS[token]? || raise ArgumentError.new("Unknown radius token '#{token}'")
        theme.radius(sym)
      end

      private def parse_direction(val : String?, fallback : Layout::Direction) : Layout::Direction
        case val
        when "row"            then Layout::Direction::Row
        when "row_reverse"    then Layout::Direction::RowReverse
        when "column"         then Layout::Direction::Column
        when "column_reverse" then Layout::Direction::ColumnReverse
        else                       fallback
        end
      end

      private def parse_align(val : String?) : Layout::Align
        case val
        when "start"   then Layout::Align::Start
        when "center"  then Layout::Align::Center
        when "end"     then Layout::Align::End
        when "stretch" then Layout::Align::Stretch
        else                Layout::Align::Stretch
        end
      end

      private def parse_justify(val : String?) : Layout::Justify
        case val
        when "center"        then Layout::Justify::Center
        when "end"           then Layout::Justify::End
        when "space_between" then Layout::Justify::SpaceBetween
        when "space_around"  then Layout::Justify::SpaceAround
        when "space_evenly"  then Layout::Justify::SpaceEvenly
        else                      Layout::Justify::Start
        end
      end

      private def self.opt_f32(any : JSON::Any?) : Float32?
        any.try { |v| (v.as_f? || v.as_i?.try(&.to_f64)).try(&.to_f32) }
      end

      protected def self.parse_dim(any : JSON::Any?) : Tuple(Float32?, Float32?)
        return {nil, nil} unless any
        if str = any.as_s?
          if str.ends_with?('%')
            return {nil, str.rchop('%').to_f32?}
          end
          return {str.to_f32?, nil}
        end
        {opt_f32(any), nil}
      end

      private def self.parse_num_or_token(any : JSON::Any?) : Tuple(Float32?, String?)
        return {nil, nil} unless any
        if str = any.as_s?
          return {nil, str}
        end
        {opt_f32(any), nil}
      end
    end

    # One node inside a declarative `.ui.json` tree.
    class NodeSpec
      getter id : String
      getter type : String
      getter test_id : String?
      getter text : String?
      getter markup : String?
      getter locale_key : String?
      getter bind : String?
      getter action : String?
      getter value : Float32?
      getter style : StyleSpec
      getter children : Array(NodeSpec)
      getter motion : MotionClip?
      getter attributes : Hash(String, JSON::Any)

      def initialize(@id : String, @type : String, @test_id : String? = nil,
                     @text : String? = nil, @markup : String? = nil, @locale_key : String? = nil,
                     @bind : String? = nil, @action : String? = nil, @value : Float32? = nil,
                     @style : StyleSpec = StyleSpec.new,
                     @children : Array(NodeSpec) = [] of NodeSpec, @attributes = {} of String => JSON::Any)
        validate_fields
        @motion = @attributes["motion"]?.try { |data| MotionClip.new(data) }
        if (@motion.try(&.trigger) == "flag") != !!@attributes["bind_motion"]?.try(&.as_s.presence)
          raise ArgumentError.new("A flag motion needs bind_motion on #{@id}, other triggers must omit it")
        end
      end

      def self.from_any(any : JSON::Any) : self
        h = any.as_h? || raise ArgumentError.new("UI node must be a JSON object")
        id = h["id"]?.try(&.as_s?) || raise ArgumentError.new("UI node missing 'id'")
        type = h["type"]?.try(&.as_s?) || raise ArgumentError.new("UI node '#{id}' missing 'type'")
        children = (h["children"]?.try(&.as_a?) || [] of JSON::Any).map { |child| from_any(child) }
        val = h["value"]?.try { |v| (v.as_f? || v.as_i?.try(&.to_f64)).try(&.to_f32) }
        new(
          id: id,
          type: type,
          test_id: h["test_id"]?.try(&.as_s?),
          text: h["text"]?.try(&.as_s?),
          markup: h["markup"]?.try(&.as_s?),
          locale_key: h["locale_key"]?.try(&.as_s?),
          bind: h["bind"]?.try(&.as_s?),
          action: h["action"]?.try(&.as_s?),
          value: val,
          style: StyleSpec.from_any(h["style"]?),
          children: children, attributes: h
        )
      end
    end

    # Parsed `.ui.json` (`garnet-ui-v1`) document.
    class Document
      getter theme_path : String?
      getter root : NodeSpec

      getter model_name : String?

      def initialize(@root : NodeSpec, @theme_path : String? = nil, @model_name : String? = nil)
      end

      def self.from_json(json : String, *, size_class : String? = nil, style_trace : StyleTrace? = nil) : self
        from_any(JSON.parse(json), size_class: size_class, style_trace: style_trace)
      end

      def self.from_any(any : JSON::Any, *, size_class : String? = nil, style_trace : StyleTrace? = nil) : self
        h = any.as_h? || raise ArgumentError.new("UI document must be a JSON object")
        schema = h["schema"]?.try(&.as_s?)
        raise ArgumentError.new("Expected schema #{SCHEMA}") unless schema == SCHEMA
        root_any = h["root"]? || raise ArgumentError.new("UI document missing 'root'")
        new(NodeSpec.from_any(Templates.new(any, size_class, style_trace).resolve(root_any)), h["theme"]?.try(&.as_s?), h["model"]?.try(&.as_s))
      end

      # Instantiates the declarative tree into live `Garnet::Entity` widgets
      # wired with value bindings, localization, theme tokens, and action handlers.
      def instantiate(context : MountContext) : Tuple(Entity, Scope)
        validate_bindings!(context)
        scope = Scope.new
        pending = [] of Tuple(Entity, NodeSpec)
        root_entity = build_node(@root, context, scope, pending, {} of String => Entity)
        # Set direction once on the mounted subtree, including when embedded
        # in an editor or HUD with a different direction.
        if direction = context.writing_direction
          style = root_entity[Style]
          root_entity << style.with_layout(style.layout.with_writing_direction(direction)) unless style.layout.writing_direction
        end
        pending.each { |node, spec| overlays(root_entity, node, spec, context) }
        root_entity << Retained.new(scope)
        {root_entity, scope}
      rescue ex
        scope.try(&.close)
        raise ex
      end

      private def build_node(spec : NodeSpec, ctx : MountContext, scope : Scope, pending : Array(Tuple(Entity, NodeSpec)), nodes : Hash(String, Entity)) : Entity
        children = [] of Entity
        if spec.type == "collection"
          entity = build_collection(spec, ctx, scope)
        else
          children = spec.children.map { |child| build_node(child, ctx, scope, pending, nodes) }
          entity = create_widget(spec, ctx, children)
        end
        entity << Garnet::Name.new(spec.id)
        children.each { |child| entity << child } unless spec.type == "tabs"
        nodes[spec.id] = entity
        entity << Navigation.new(ScreenStack.new(spec, children, nodes)) if spec.type == "stack"
        # State paint must observe this frame's selection and enabled values.
        ctx.model.wire(entity, spec, ctx, commands_checked: !!@model_name)
        bind_warning(entity, spec, ctx.theme) if spec.attributes.has_key?("warning_below_percent")
        decorate(entity, spec, ctx, scope)
        if clip = spec.motion
          flag = spec.attributes["bind_motion"]?.try { |key| ctx.model.flags[key.as_s]? }
          raise ArgumentError.new("Missing motion target on #{spec.id}") if clip.trigger == "flag" && !flag
          entity << Motion.new(MotionPlayer.new(clip, ctx.reduced_motion?, flag))
        end
        pending << {entity, spec} if spec.type == "select" || spec.attributes.has_key?("tooltip")
        entity
      end

      private def create_widget(spec : NodeSpec, ctx : MountContext, children : Array(Entity)) : Entity
        case spec.type
        when "row"                                then Widgets.panel(spec.style.to_ui_style(ctx.theme, Layout::Direction::Row))
        when "column", "panel", "spacer", "stack" then Widgets.panel(spec.style.to_ui_style(ctx.theme))
        when "label"                              then build_label(spec, ctx)
        when "rich_text"                          then build_rich_text(spec, ctx)
        when "button"                             then build_button(spec, ctx)
        when "progress"                           then build_progress(spec, ctx)
        else                                           build_control(spec, ctx, children)
        end
      end

      private def build_label(spec : NodeSpec, ctx : MountContext) : Entity
        style = spec.style.to_ui_style(ctx.theme)
        if (bind_key = spec.bind) && (target = ctx.values[bind_key]?)
          entity = Widgets.label(caption(spec, ctx, target.read), style)
          entity << Bind.value(LabelText, target).named("Text · #{bind_key}")
          return entity
        end
        Widgets.label(caption(spec, ctx, ctx.resolve_text(spec)), style)
      end

      private def build_rich_text(spec : NodeSpec, ctx : MountContext) : Entity
        style = spec.style.to_ui_style(ctx.theme)
        size = spec.style.resolved_font_size(ctx.theme)
        color = spec.style.resolved_foreground(ctx.theme)
        on_action = ctx.on_action
        make_label = ->(raw : String) { RichLabel.markup(raw, spec.style.fonts(ctx), size, color, typography: spec.style.typography(ctx)) }
        entity = if on_action
                   Widgets.rich_text(make_label.call(ctx.resolve_text(spec)), style) { |target| on_action.call(target) }
                 else
                   Widgets.rich_text(make_label.call(ctx.resolve_text(spec)), style)
                 end
        if (bind_key = spec.bind) && (target = ctx.values[bind_key]?)
          entity << Bind.new(Apply(String).new(target) { |node, value| node << RichCaption.new(make_label.call(value), on_action) }).named("Text · #{bind_key}")
        end
        entity
      end

      private def build_button(spec : NodeSpec, ctx : MountContext) : Entity
        style = spec.style.to_ui_style(ctx.theme)
        text = ctx.resolve_text(spec)
        label = text.empty? && !spec.bind ? nil : caption(spec, ctx, text)
        entity = Widgets.button(label, style)
        if (bind_key = spec.bind) && (target = ctx.values[bind_key]?)
          entity << Bind.new(Apply(String).new(target) { |node, value| node << Caption.new(caption(spec, ctx, value)) }).named("Text · #{bind_key}")
        end
        if route = command_route(spec, ctx)
          entity[Interactive].state.on(:click) { |event| route.call(nil, event) }
        elsif (action = spec.action) && (handler = ctx.on_action)
          entity[Interactive].state.on(EventKind::Click) { |_| handler.call(action) }
        end
        attach_drop(entity, spec, ctx) if spec.attributes["drop_collection"]?
        entity
      end

      # Read the same normalized fraction as the fill after the value binding runs.
      private def bind_warning(entity, spec, theme)
        limit = spec.number("warning_below_percent") / 100_f32
        color = spec.attributes["warning_color"]?.try(&.as_s) || "destructive"
        warning = Foreground.new(spec.style.resolve_color(color, theme))
        normal = entity[Foreground]? || Foreground.new(:primary)
        binding = Bind.apply(-> { entity[Amount].value < limit }) do |node, low|
          node << (low ? warning : normal)
        end
        UI.bind(entity, binding.named("Warning color"))
      end

      private def build_progress(spec : NodeSpec, ctx : MountContext) : Entity
        entity = Widgets.panel(spec.style.to_ui_style(ctx.theme))
        entity << Amount.new((spec.value || 0_f32).clamp(0_f32, 1_f32))
        entity << ProgressIndicator.new
        entity << Foreground.new(spec.style.resolved_foreground(ctx.theme)) if spec.style.foreground
        entity << Semantics.new(:progress_bar)
        entity
      end
    end
  end

  # `Content::Importer` for `.theme.json` (`garnet-theme-v1`) assets.
  class ThemeImporter < Garnet::Content::Importer
    def kind : String
      "theme"
    end

    def extensions : Array(String)
      [".theme.json"]
    end

    def import(source : Garnet::Content::Source, settings : JSON::Any, output : IO) : Nil
      text = source.open(&.gets_to_end)
      asset = ThemeAsset.from_json(text)
      asset.to_theme
      output << text
    end
  end

  # `Content::Importer` for `.ui.json` (`garnet-ui-v1`) assets.
  class DeclarativeUIImporter < Garnet::Content::Importer
    def kind : String
      "ui"
    end

    def extensions : Array(String)
      [".ui.json"]
    end

    def import(source : Garnet::Content::Source, settings : JSON::Any, output : IO) : Nil
      text = source.open(&.gets_to_end)
      Declarative::Document.from_json(text)
      output << text
    end

    def dependencies(source : Garnet::Content::Source, settings : JSON::Any) : Array(String)
      doc = Declarative::Document.from_json(source.open(&.gets_to_end))
      references = [] of String
      doc.theme_path.try { |theme| references << theme }
      pending = [doc.root]
      while node = pending.pop?
        if node.type == "image"
          node.attributes["source"]?.try { |ref| references << ref.as_s }
        end
        pending.concat(node.children)
      end
      references.uniq
    end
  end

  Garnet::Content::Importer.register(ThemeImporter.new)
  Garnet::Content::Importer.register(DeclarativeUIImporter.new)
end
