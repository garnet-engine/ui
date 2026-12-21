module Garnet::UI
  # Curves share the animation editor's time units, interpolation and tangents.
  class MotionClip
    LAYOUT   = %w[width height padding gap]
    CHANNELS = %w[x y rotation scale_x scale_y opacity fill] + LAYOUT
    getter? layout : Bool
    getter fill_color : (Garnet::Color | Symbol)?
    TRIGGERS = %w[enter hover press focus selected flag manual]
    getter tracks : Hash(String, Animation::Curve)
    getter trigger : String
    getter duration : Float64

    def initialize(data : JSON::Any)
      @trigger = data["trigger"]?.try(&.as_s) || "enter"
      raise ArgumentError.new("Unknown motion trigger #{@trigger}") unless TRIGGERS.includes?(@trigger)
      tracks = data["tracks"]?.try(&.as_h?) || raise ArgumentError.new("Motion needs tracks")
      @tracks = tracks.to_h do |name, keys|
        raise ArgumentError.new("Unknown motion property #{name}") unless CHANNELS.includes?(name)
        curve = Animation::Curve.from_json_any(keys)
        raise ArgumentError.new("Empty motion track #{name}") if curve.empty?
        curve.keys.each { |key| validate(name, key) }
        {name, curve}
      end
      @layout = LAYOUT.any? { |name| @tracks.has_key?(name) }
      if @tracks.has_key?("fill")
        color = data["fill_color"]?.try(&.as_s) || "accent"
        @fill_color = resolve_fill(color)
      end
      @duration = @tracks.values.max_of?(&.keys.last.time) || 0.0
      raise ArgumentError.new("Motion needs a key after time zero") unless @duration > 0
    end

    private def resolve_fill(color)
      if color.starts_with?('#')
        return Text::RichText.parse_hex_color(color) || raise ArgumentError.new("Invalid motion color '#{color}'")
      end
      token = ThemeAsset::KNOWN_TOKENS[color]?
      return token if token && Theme.dark.color?(token)
      raise ArgumentError.new("Unknown motion color '#{color}'")
    end

    private def validate(name, key)
      range = case name
              when "opacity", "fill"    then 0.0..1.0
              when .in?(LAYOUT)         then 0.0..1e6
              when "scale_x", "scale_y" then 0.001..1000.0
              else                           -1e6..1e6
              end
      unless key.time.in?(0.0..3600.0) && key.value.in?(range)
        raise ArgumentError.new("Invalid motion key on #{name} at #{key.time}s")
      end
    end

    def sample(name, time, fallback = 0_f32) : Float32
      curve = tracks[name]? || return fallback
      value = curve.sample(time)
      return fallback unless value.finite?
      value.clamp(-1e6, 1e6).to_f32
    end
  end

  struct Motion < Garnet::Component
    getter player : MotionPlayer

    def initialize(@player)
    end
  end

  class MotionPlayer
    getter clip : MotionClip
    getter time = 0.0
    @goal = 0.0
    @override = false
    @shown = false

    def initialize(@clip, @reduced : Bool = false, @flag : Target(Bool)? = nil)
    end

    def playing?
      @goal != time
    end

    def seek(seconds : Float64) : Nil
      raise ArgumentError.new("Invalid motion time") unless seconds.finite?
      @override = true
      @goal = @time = seconds.clamp(0.0, clip.duration)
    end

    def play(reverse = false) : Nil
      @override = true
      target(!reverse)
    end

    def resume_trigger : Nil
      @override = false
    end

    private def target(forward)
      @goal = forward ? clip.duration : 0.0
      @time = @goal if @reduced
    end

    private def active?(entity)
      state = entity[Interactive]?.try(&.state)
      case clip.trigger
      when "enter"    then true
      when "press"    then state.try(&.pressed?)
      when "hover"    then state.try(&.hovered?)
      when "focus"    then state.try(&.focused?)
      when "selected" then entity[Checked]?.try(&.checked?)
      when "flag"     then @flag.try(&.read)
      else                 false
      end
    end

    def observe(entity, visible) : Nil
      @shown = visible
      return if @override
      unless visible
        @time = @goal = 0.0
        return
      end
      target(active?(entity))
    end

    def advance(entity, delta) : Nil
      return unless @shown
      target(active?(entity)) unless @override
      seconds = delta.total_seconds
      @time = @goal > time ? {time + seconds, @goal}.min : {time - seconds, @goal}.max
    end

    @pose : Tuple(Float64, Float32, Float32)?
    @muted : Set(String)?

    def muted=(names : Set(String)?) : Nil
      return if names == @muted
      @muted = names.try(&.dup)
      @pose = nil
      @spacing_time = nil
    end

    private def sample(name, fallback = 0_f32)
      @muted.try(&.includes?(name)) ? fallback : clip.sample(name, time, fallback)
    end

    def opacity
      sample("opacity", 1_f32).clamp(0_f32, 1_f32)
    end

    # Sample once per pose, before measurement. The same overrides apply to
    # parent minimums, the solver, content insets and pointer geometry.
    @spacing_time : Float64?
    getter spacing : Spacing?

    def prepare_layout(entity, visible) : Nil
      observe(entity, visible)
      return if @spacing_time == time
      @spacing_time = time
      @spacing = Spacing.new(width: length("width"), height: length("height"),
        padding: length("padding"), gap: length("gap"))
    end

    private def length(name)
      return unless clip.tracks.has_key?(name)
      return if @muted.try(&.includes?(name))
      sample(name).clamp(0_f32, 1e6_f32)
    end

    # Blend over the current theme or interaction state without changing it.
    def decoration(base : BoxStyle?, background, theme)
      color = clip.fill_color || return base
      amount = sample("fill").clamp(0_f32, 1_f32)
      return base if amount.zero?
      (base || BoxStyle.new).mix_fill(background, color, amount, theme)
    end

    # Compose around the solved box's center. Only layout tracks move siblings.
    def transform(entity, box) : Nil
      pose = {time, box.width, box.height}
      return if pose == @pose
      @pose = pose
      if clip.tracks.has_key?("opacity")
        alpha = opacity
        entity << Graphics::Components::Layer.new(alpha) unless entity[Graphics::Components::Layer]?.try(&.opacity) == alpha
      end
      cx, cy = box.width * 0.5_f32, box.height * 0.5_f32
      sx = sample("scale_x", 1_f32).clamp(0.001_f32, 1000_f32)
      sy = sample("scale_y", 1_f32).clamp(0.001_f32, 1000_f32)
      angle = sample("rotation") * (::Math::PI / 180)
      matrix = Garnet::Math::Mat4.identity.translate(cx + sample("x"), cy + sample("y"))
        .rotate_z(angle).scale(sx, sy).translate(-cx, -cy)
      entity << Scene::Components::Affine.new(matrix) unless entity[Scene::Components::Affine]?.try(&.matrix) == matrix
    end
  end
end
