module Garnet::UI
  alias Corners = Tuple(Float32, Float32, Float32, Float32)
  alias Paint = Garnet::Color | Symbol | Graphics::Gradient

  class Theme
    DEFAULT_SPACING = {
      :xs => 4_f32, :sm => 8_f32, :md => 12_f32, :lg => 16_f32, :xl => 24_f32,
    }
    DEFAULT_RADII = {
      :none => 0_f32, :sm => 4_f32, :md => 8_f32, :lg => 12_f32, :pill => 999_f32,
    }
    DEFAULT_TYPOGRAPHY = {
      :xs => 12_f32, :sm => 14_f32, :md => 16_f32, :lg => 20_f32, :xl => 28_f32,
    }

    @colors : Hash(Symbol, Garnet::Color)
    @spacing : Hash(Symbol, Float32)
    @radii : Hash(Symbol, Float32)
    @typography : Hash(Symbol, Float32)

    def initialize(colors : Hash(Symbol, Garnet::Color) = {} of Symbol => Garnet::Color,
                   spacing : Hash(Symbol, Float32) = DEFAULT_SPACING,
                   radii : Hash(Symbol, Float32) = DEFAULT_RADII,
                   typography : Hash(Symbol, Float32) = DEFAULT_TYPOGRAPHY)
      @colors = colors.dup
      @spacing = spacing.dup
      @radii = radii.dup
      @typography = typography.dup
    end

    def self.dark : Theme
      palette(0x171b22, 0x242b37, 0xe7ebf1, 0x90a0b5, 0x569ccc, 0x34445a, 0x47566a, 0xe77979)
    end

    def self.light : Theme
      palette(0xf4f6fa, 0xffffff, 0x17212e, 0x49566a, 0x16679f, 0xe4eaf2, 0x9aa9bd, 0xa12c41)
    end

    def self.palette(background, surface, foreground, muted, primary, accent, border, danger) : Theme
      Theme.new({
        :background => rgb(background), :surface => rgb(surface), :popover => rgb(surface),
        :foreground => rgb(foreground), :muted => rgb(muted), :primary => rgb(primary),
        :primary_foreground => Garnet::Color::WHITE, :accent => rgb(accent),
        :border => rgb(border), :input => rgb(border), :ring => rgb(primary), :destructive => rgb(danger),
      })
    end

    private def self.rgb(code : Int32) : Garnet::Color
      # Theme hex values are authored in sRGB. Drawing colors are linear.
      channel = ->(shift : Int32) do
        value = ((code >> shift) & 255) / 255_f32
        (value <= 0.04045_f32 ? value / 12.92_f32 : ((value + 0.055_f32) / 1.055_f32) ** 2.4_f32).to_f32
      end
      Garnet::Color.new(channel.call(16), channel.call(8), channel.call(0), 1_f32)
    end

    def colors : Hash(Symbol, Garnet::Color)
      @colors.dup
    end

    def spacing_tokens : Hash(Symbol, Float32)
      @spacing.dup
    end

    def radius_tokens : Hash(Symbol, Float32)
      @radii.dup
    end

    def typography_tokens : Hash(Symbol, Float32)
      @typography.dup
    end

    def with_colors(overrides : Hash(Symbol, Garnet::Color)) : Theme
      Theme.new(@colors.merge(overrides), @spacing, @radii, @typography)
    end

    def with_tokens(*, colors : Hash(Symbol, Garnet::Color)? = nil,
                    spacing : Hash(Symbol, Float32)? = nil,
                    radii : Hash(Symbol, Float32)? = nil,
                    typography : Hash(Symbol, Float32)? = nil) : Theme
      Theme.new(
        colors ? @colors.merge(colors) : @colors,
        spacing ? @spacing.merge(spacing) : @spacing,
        radii ? @radii.merge(radii) : @radii,
        typography ? @typography.merge(typography) : @typography
      )
    end

    def color(token : Symbol) : Garnet::Color
      @colors[token]? || raise ArgumentError.new("Unknown UI theme color #{token}")
    end

    def color?(token : Symbol) : Garnet::Color?
      @colors[token]?
    end

    def spacing(token : Symbol) : Float32
      @spacing[token]? || raise ArgumentError.new("Unknown UI theme spacing #{token}")
    end

    def radius(token : Symbol) : Float32
      @radii[token]? || raise ArgumentError.new("Unknown UI theme radius #{token}")
    end

    def font_size(token : Symbol) : Float32
      @typography[token]? || raise ArgumentError.new("Unknown UI theme typography #{token}")
    end

    def resolve(paint : Paint) : Garnet::Color | Graphics::Gradient
      if paint.is_a?(Symbol)
        color(paint)
      else
        paint
      end
    end
  end

  # Named styles can be shared by widgets and selected by name.
  class StyleVariants
    @styles : Hash(Symbol, BoxStyle)

    def initialize(@default : BoxStyle, styles : Hash(Symbol, BoxStyle))
      @styles = styles.dup
    end

    def resolve(name : Symbol?) : BoxStyle
      (name && @styles[name]?) || @default
    end
  end

  struct Border
    getter width : Float32
    getter paint : Paint

    def initialize(@width, @paint)
      raise ArgumentError.new("Border width must be finite and nonnegative") unless width.finite? && width >= 0
    end
  end

  struct Shadow
    getter x : Float32, y : Float32, paint : Paint
    getter blur : Graphics::GaussianBlur

    def initialize(@x, @y, sigma : Float32, @paint)
      raise ArgumentError.new("Shadow offsets must be finite") unless x.finite? && y.finite?
      @blur = Graphics::GaussianBlur.new(sigma)
    end
  end

  struct Foreground < Garnet::Component
    getter color : Garnet::Color | Symbol

    def initialize(@color)
    end
  end

  # Paint-only borders. Set layout padding/border on Style to reserve space.
  struct BoxStyle < Garnet::Component
    getter radius : Float32, fill : Paint?, opacity : Float32, corners : Corners, nine_patch : Graphics::NinePatch?,
      backdrop_blur : Graphics::BackdropBlur?
    SQUARE = {0_f32, 0_f32, 0_f32, 0_f32}

    def initialize(@fill : Paint? = nil, @radius = 0_f32, border : Border? = nil,
                   top : Border? = border, right : Border? = border, bottom : Border? = border, left : Border? = border,
                   @shadow : Shadow? = nil, @outline : Border? = nil, @opacity = 1_f32,
                   @corners : Corners = {radius, radius, radius, radius},
                   @nine_patch : Graphics::NinePatch? = nil,
                   @backdrop_blur : Graphics::BackdropBlur? = nil)
      unless radius.finite? && radius >= 0 && corners.all? { |value| value.finite? && value >= 0 } && @opacity.finite? && 0 <= @opacity <= 1
        raise ArgumentError.new("Expected nonnegative box radius and opacity in 0..1")
      end
      @borders = {top, right, bottom, left}
    end

    def mix_fill(background, target : Paint, amount : Float32, theme : Theme) : self
      copy_with(fill: mix_paint(fill || background, target, amount, theme))
    end

    def interpolate(target : self, amount : Float32, theme : Theme) : self
      return self if amount <= 0
      return target if amount >= 1

      borders = @borders.map_with_index { |border, i| mix_border(border, target.@borders[i], amount, theme) }
      self.class.new(fill: mix_paint(fill, target.fill, amount, theme),
        radius: mix(radius, target.radius, amount),
        corners: corners.map_with_index { |value, i| mix(value, target.corners[i], amount) }, top: borders[0], right: borders[1], bottom: borders[2], left: borders[3],
        outline: mix_border(@outline, target.@outline, amount, theme),
        shadow: amount < 0.5_f32 ? @shadow : target.@shadow, opacity: mix(opacity, target.opacity, amount),
        nine_patch: amount < 0.5_f32 ? @nine_patch : target.nine_patch,
        backdrop_blur: amount < 0.5_f32 ? @backdrop_blur : target.backdrop_blur)
    end

    private def mix_border(from : Border?, to : Border?, amount, theme) : Border?
      paint = mix_paint(from.try(&.paint), to.try(&.paint), amount, theme) || return
      Border.new(mix(from.try(&.width) || 0_f32, to.try(&.width) || 0_f32, amount), paint)
    end

    protected def self.mix_paint(from : Paint?, to : Paint?, amount, theme) : Paint?
      a = from.try { |paint| theme.resolve(paint) }
      b = to.try { |paint| theme.resolve(paint) }
      if a.is_a?(Garnet::Color) && b.is_a?(Garnet::Color)
        a.lerp(b, amount)
      elsif a.nil? && b.is_a?(Garnet::Color)
        Garnet::Color.new(b.red, b.green, b.blue, b.alpha * amount)
      elsif a.is_a?(Garnet::Color) && b.nil?
        Garnet::Color.new(a.red, a.green, a.blue, a.alpha * (1_f32 - amount))
      else
        amount < 0.5_f32 ? from : to
      end
    end

    private def mix_paint(from, to, amount, theme) : Paint?
      self.class.mix_paint(from, to, amount, theme)
    end

    private def mix(from, to, amount) : Float32
      from + (to - from) * amount
    end

    protected def shape(width : Float32, height : Float32) : Vector::Path
      rounded(0_f32, 0_f32, width, height, corners)
    end

    protected def self.fit_corners(corners : Corners, width : Float32, height : Float32) : Corners
      tl, tr, br, bl = corners
      scale = 1_f32
      { {tl + tr, width}, {bl + br, width}, {tl + bl, height}, {tr + br, height} }.each do |(sum, span)|
        scale = {scale, span / sum}.min if sum > 0
      end
      corners.map { |corner| corner * scale }
    end

    protected def paint(canvas : Graphics::Recorder, width : Float32, height : Float32, theme : Theme,
                        background : Garnet::Color?) : Nil
      return if width <= 0 || height <= 0 || @opacity == 0
      if @opacity == 1
        paint_box(canvas, width, height, theme, background)
      else
        canvas.layer(@opacity) { paint_box(canvas, width, height, theme, background) }
      end
    end

    private module BoxMeshCache
      alias FillKey = Tuple(Int32, Int32, Int32, Int32, Int32, Int32)
      alias BorderKey = Tuple(Int32, Int32, Int32, Int32, Int32, Int32, Int32)

      MAX_ENTRIES = 512

      @@fills = {} of FillKey => Graphics::Mesh
      @@borders = {} of BorderKey => Graphics::Mesh

      def self.fill(width : Float32, height : Float32, corners : Corners) : Graphics::Mesh
        tl, tr, br, bl = BoxStyle.fit_corners(corners, width, height)
        key = {q(width), q(height), q(tl), q(tr), q(br), q(bl)}
        if cached = @@fills[key]?
          return cached
        end
        @@fills.clear if @@fills.size >= MAX_ENTRIES
        @@fills[key] = build_fill(width, height, {tl, tr, br, bl})
      end

      def self.border(width : Float32, height : Float32, corners : Corners, inset : Float32) : Graphics::Mesh
        inside_w = width - 2_f32 * inset
        inside_h = height - 2_f32 * inset
        return fill(width, height, corners) unless inside_w > 0_f32 && inside_h > 0_f32
        tl, tr, br, bl = corners
        key = {q(width), q(height), q(tl), q(tr), q(br), q(bl), q(inset)}
        if cached = @@borders[key]?
          return cached
        end
        @@borders.clear if @@borders.size >= MAX_ENTRIES
        @@borders[key] = build_border(width, height, corners, inset)
      end

      private def self.q(value : Float32) : Int32
        (value * 4_f32).round.to_i32
      end

      private def self.arc_segments(radius : Float32) : Int32
        return 0 if radius <= 0.01_f32
        (radius * 0.75_f32).ceil.to_i32.clamp(4, 16)
      end

      private def self.append_corner(positions : Array(Float32), cx : Float32, cy : Float32,
                                     radius : Float32, a0 : Float64, a1 : Float64) : Nil
        segs = arc_segments(radius)
        if segs == 0
          positions << cx << cy
          return
        end
        step = (a1 - a0) / segs
        (segs + 1).times do |idx|
          angle = a0 + step * idx
          positions << (cx + ::Math.cos(angle) * radius).to_f32
          positions << (cy + ::Math.sin(angle) * radius).to_f32
        end
      end

      private def self.build_fill(width : Float32, height : Float32, corners : Corners) : Graphics::Mesh
        tl, tr, br, bl = corners
        half_pi = ::Math::PI * 0.5
        positions = Array(Float32).new(80)
        positions << (width * 0.5_f32) << (height * 0.5_f32)
        append_corner(positions, width - tr, tr, tr, -half_pi, 0.0)
        append_corner(positions, width - br, height - br, br, 0.0, half_pi)
        append_corner(positions, bl, height - bl, bl, half_pi, ::Math::PI)
        append_corner(positions, tl, tl, tl, ::Math::PI, half_pi * 3.0)
        count = positions.size // 2 - 1
        indices = Array(UInt32).new(count * 3)
        count.times do |idx|
          a = (idx + 1).to_u32
          b = (idx + 1 == count ? 1 : idx + 2).to_u32
          indices << 0_u32 << a << b
        end
        inv_w = width > 0_f32 ? 1_f32 / width : 0_f32
        inv_h = height > 0_f32 ? 1_f32 / height : 0_f32
        uvs = Array(Float32).new(positions.size)
        i = 0
        while i < positions.size
          uvs << (positions.unsafe_fetch(i) * inv_w).clamp(0_f32, 1_f32)
          uvs << (positions.unsafe_fetch(i + 1) * inv_h).clamp(0_f32, 1_f32)
          i += 2
        end
        Graphics::Mesh.new(
          Graphics::Stream(Float32).new(positions),
          Graphics::Stream(Float32).new(uvs),
          Graphics::Stream(UInt32).new(indices))
      end

      private def self.append_ring_corner(positions : Array(Float32),
                                          ocx : Float32, ocy : Float32, orad : Float32,
                                          icx : Float32, icy : Float32, irad : Float32,
                                          a0 : Float64, a1 : Float64) : Nil
        segs = arc_segments(orad)
        if segs == 0
          positions << ocx << ocy << icx << icy
          return
        end
        step = (a1 - a0) / segs
        (segs + 1).times do |idx|
          angle = a0 + step * idx
          cos = ::Math.cos(angle)
          sin = ::Math.sin(angle)
          positions << (ocx + cos * orad).to_f32 << (ocy + sin * orad).to_f32
          if irad > 0.01_f32
            positions << (icx + cos * irad).to_f32 << (icy + sin * irad).to_f32
          else
            positions << icx << icy
          end
        end
      end

      private def self.build_border(width : Float32, height : Float32, corners : Corners, inset : Float32) : Graphics::Mesh
        tl, tr, br, bl = corners
        itl = {tl - inset, 0_f32}.max
        itr = {tr - inset, 0_f32}.max
        ibr = {br - inset, 0_f32}.max
        ibl = {bl - inset, 0_f32}.max
        half_pi = ::Math::PI * 0.5
        positions = Array(Float32).new(160)
        append_ring_corner(positions, width - tr, tr, tr, width - inset - itr, inset + itr, itr, -half_pi, 0.0)
        append_ring_corner(positions, width - br, height - br, br, width - inset - ibr, height - inset - ibr, ibr, 0.0, half_pi)
        append_ring_corner(positions, bl, height - bl, bl, inset + ibl, height - inset - ibl, ibl, half_pi, ::Math::PI)
        append_ring_corner(positions, tl, tl, tl, inset + itl, inset + itl, itl, ::Math::PI, half_pi * 3.0)
        pairs = positions.size // 4
        indices = Array(UInt32).new(pairs * 6)
        pairs.times do |idx|
          nxt = idx + 1 == pairs ? 0 : idx + 1
          o0 = (idx * 2).to_u32
          i0 = o0 + 1_u32
          o1 = (nxt * 2).to_u32
          i1 = o1 + 1_u32
          indices << o0 << o1 << i0 << o1 << i1 << i0
        end
        mesh_from(positions, indices)
      end

      private def self.mesh_from(positions : Array(Float32), indices : Array(UInt32)) : Graphics::Mesh
        Graphics::Mesh.new(
          Graphics::Stream(Float32).new(positions),
          Graphics::Stream(Float32).new(Array(Float32).new(positions.size, 0_f32)),
          Graphics::Stream(UInt32).new(indices))
      end
    end

    private def fill_rect(canvas, x : Float32, y : Float32, width : Float32, height : Float32, color : Garnet::Color) : Nil
      return unless width > 0_f32 && height > 0_f32
      canvas.save do
        canvas.translate(x, y) if x != 0_f32 || y != 0_f32
        canvas.scale(width, height)
        canvas.draw_mesh(Graphics::Drawing::QUAD,
          Graphics::Material.new(Graphics::TextureRegion.new(Graphics::Drawing.white), tint: color))
      end
    end

    private def draw_solid_mesh(canvas, mesh : Graphics::Mesh, color : Garnet::Color) : Nil
      canvas.draw_mesh(mesh,
        Graphics::Material.new(Graphics::TextureRegion.new(Graphics::Drawing.white), tint: color))
    end

    private def paint_box(canvas, width, height, theme, background)
      outer : Vector::Path? = nil
      if shadow = @shadow
        outer ||= shape(width, height)
        chain = Graphics::EffectChain.new([shadow.blur] of Graphics::ImageEffect)
        canvas.save do
          canvas.translate(shadow.x, shadow.y)
          canvas.effects(chain) { canvas.fill(outer, theme.resolve(shadow.paint)) }
        end
      end
      if (outline = @outline) && outline.width > 0
        outer ||= shape(width, height)
        inset = outline.width
        hole = Graphics::Drawing.record { |drawing| drawing.fill(outer, Garnet::Color::WHITE) }
        canvas.layer(mask: hole, inverted: true) do
          canvas.fill(rounded(-inset, -inset, width + inset*2, height + inset*2, corners.map { |corner| corner + inset }), theme.resolve(outline.paint))
        end
      end
      if blur = @backdrop_blur
        blur_mesh = corners == SQUARE ? nil : BoxMeshCache.fill(width, height, corners)
        canvas.backdrop_blur(blur, width, height, mesh: blur_mesh)
      end
      if patch = @nine_patch
        resolved = (@fill || background).try { |paint| theme.resolve(paint) }
        tint = resolved.is_a?(Garnet::Color) ? resolved : Garnet::Color::WHITE
        canvas.draw_nine_patch(patch, width, height, tint: tint)
      elsif fill = @fill || background
        resolved = theme.resolve(fill)
        if resolved.is_a?(Garnet::Color)
          if corners == SQUARE
            fill_rect(canvas, 0_f32, 0_f32, width, height, resolved)
          else
            draw_solid_mesh(canvas, BoxMeshCache.fill(width, height, corners), resolved)
          end
        else
          outer ||= shape(width, height)
          canvas.fill(outer, resolved)
        end
      end
      return if @borders.all?(&.nil?)

      # Ordinary outlines can be drawn as geometry in the current pass.
      # Reserve masks for the sections that need both a curved edge and a
      # separate paint per side.
      if (border = @borders[0]) && @borders.all? { |side| side == border }
        return if paint_uniform_border(canvas, width, height, border, theme)
      end
      if (border = @borders[0]) && @borders[1] == border && @borders[3] == border &&
         corners[2] == 0_f32 && corners[3] == 0_f32 && border.width > 0_f32
        bot = @borders[2]
        if bot.nil? || bot.width == border.width
          bottom_col = if bot
                         theme.resolve(bot.paint)
                       else
                         (@fill || background).try { |paint| theme.resolve(paint) }
                       end
          if bottom_col.is_a?(Garnet::Color) && paint_uniform_border(canvas, width, height, border, theme)
            inset = border.width
            if width > 2_f32 * inset
              fill_rect(canvas, inset, height - inset, width - 2_f32 * inset, inset, bottom_col)
            end
            return
          end
        end
      end
      if @borders.count { |side| side && side.width > 0_f32 } == 1
        return if paint_single_edge(canvas, width, height, theme)
      end

      outer ||= shape(width, height)
      top, right, bottom, left = @borders.map { |side| side.try(&.width) || 0_f32 }
      inside_w, inside_h = width - left - right, height - top - bottom
      hole = if inside_w > 0 && inside_h > 0
               inner = corners.map_with_index do |corner, index|
                 widths = {top, right, bottom, left}
                 {corner - {widths[index], widths[(index + 3) % 4]}.max, 0_f32}.max
               end
               rounded(left, top, inside_w, inside_h, inner)
             end
      mask = Graphics::Drawing.record do |drawing|
        drawing.fill(outer, Garnet::Color::WHITE)
      end
      canvas.layer(mask: mask) do
        if hole
          subtract = Graphics::Drawing.record { |drawing| drawing.fill(hole, Garnet::Color::WHITE) }
          canvas.layer(mask: subtract, inverted: true) { paint_borders(canvas, width, height, theme) }
        else
          paint_borders(canvas, width, height, theme)
        end
      end
    end

    MAX_PATH_CACHE = 1024
    @@path_cache_lock = Thread::Mutex.new
    @@rounded_cache = {} of Tuple(Float32, Float32, Float32, Float32, Float32, Float32, Float32, Float32) => Vector::Path
    @@border_cache = {} of Tuple(Float32, Float32, Float32, Float32, Float32, Float32, Float32) => Vector::Path
    @@square_edge_cache = {} of Tuple(Float32, Float32, Int32, Float32) => Vector::Path

    private def paint_uniform_border(canvas, width, height, border, theme) : Bool
      inset = border.width
      return true unless inset > 0_f32
      resolved = theme.resolve(border.paint)
      if corners == SQUARE && resolved.is_a?(Garnet::Color)
        paint_square_uniform_border(canvas, width, height, inset, resolved)
        return true
      end
      inside_w, inside_h = width - 2_f32 * inset, height - 2_f32 * inset
      inner = if inside_w > 0_f32 && inside_h > 0_f32
                corners.map { |corner| {corner - inset, 0_f32}.max }
              end
      # If the corner radii need scaling, the inner contour can intersect the
      # outer one. Keep the masked path for those boxes.
      return false if inner && (self.class.fit_corners(corners, width, height) != corners ||
                      self.class.fit_corners(inner, inside_w, inside_h) != inner)
      if resolved.is_a?(Garnet::Color)
        draw_solid_mesh(canvas, BoxMeshCache.border(width, height, corners, inset), resolved)
        return true
      end
      key = {width, height, corners[0], corners[1], corners[2], corners[3], inset}
      path = @@path_cache_lock.synchronize { @@border_cache[key]? }
      unless path
        built = Vector::Path.build do |pen|
          add_rounded(pen, 0_f32, 0_f32, width, height, corners)
          add_rounded(pen, inset, inset, inside_w, inside_h, inner) if inner
        end
        path = @@path_cache_lock.synchronize do
          @@border_cache.clear if @@border_cache.size >= MAX_PATH_CACHE
          @@border_cache[key] ||= built
        end
      end
      canvas.fill(path, resolved, :even_odd)
      true
    end

    private def paint_square_uniform_border(canvas, width : Float32, height : Float32, inset : Float32, color : Garnet::Color) : Nil
      if width <= 2_f32 * inset || height <= 2_f32 * inset
        fill_rect(canvas, 0_f32, 0_f32, width, height, color)
        return
      end
      mid_h = height - 2_f32 * inset
      fill_rect(canvas, 0_f32, 0_f32, width, inset, color)
      fill_rect(canvas, 0_f32, height - inset, width, inset, color)
      fill_rect(canvas, 0_f32, inset, inset, mid_h, color)
      fill_rect(canvas, width - inset, inset, inset, mid_h, color)
    end

    private def paint_single_edge(canvas, width : Float32, height : Float32, theme : Theme) : Bool
      # The neighboring edges own the triangles at the ends of a square
      # side, even when they have no paint. Use the same joins for all paints.
      if corners == SQUARE
        paint_square_edge(canvas, width, height, theme)
        return true
      end
      @borders.each_with_index do |border, side|
        next unless border && border.width > 0_f32
        resolved = theme.resolve(border.paint)
        if resolved.is_a?(Garnet::Color) && flat_side?(side)
          bw = border.width
          case side
          when 0 then fill_rect(canvas, 0_f32, 0_f32, width, {bw, height}.min, resolved)
          when 1 then fill_rect(canvas, {width - bw, 0_f32}.max, 0_f32, {bw, width}.min, height, resolved)
          when 2 then fill_rect(canvas, 0_f32, {height - bw, 0_f32}.max, width, {bw, height}.min, resolved)
          when 3 then fill_rect(canvas, 0_f32, 0_f32, {bw, width}.min, height, resolved)
          end
          return true
        end
      end
      false
    end

    private def flat_side?(side : Int32) : Bool
      tl, tr, br, bl = corners
      case side
      when 0 then tl == 0_f32 && tr == 0_f32
      when 1 then tr == 0_f32 && br == 0_f32
      when 2 then bl == 0_f32 && br == 0_f32
      when 3 then tl == 0_f32 && bl == 0_f32
      else        false
      end
    end

    private def paint_square_edge(canvas, width, height, theme)
      points = { {0_f32, 0_f32}, {width, 0_f32}, {width, height}, {0_f32, height} }
      @borders.each_with_index do |border, side|
        next unless border && border.width > 0_f32
        key = {width, height, side, border.width}
        path = @@path_cache_lock.synchronize { @@square_edge_cache[key]? }
        unless path
          a, b = points[side], points[(side + 1) % points.size]
          cross = side.even? ? height : width
          fraction = {border.width / cross, 0.5_f32}.min
          ax, ay = a
          bx, by = b
          built = Vector::Path.build do |pen|
            pen.move_to(ax, ay)
            pen.line_to(bx, by)
            pen.line_to(bx + (width - 2_f32 * bx) * fraction, by + (height - 2_f32 * by) * fraction)
            pen.line_to(ax + (width - 2_f32 * ax) * fraction, ay + (height - 2_f32 * ay) * fraction)
            pen.close
          end
          path = @@path_cache_lock.synchronize do
            @@square_edge_cache.clear if @@square_edge_cache.size >= MAX_PATH_CACHE
            @@square_edge_cache[key] ||= built
          end
        end
        canvas.fill(path, theme.resolve(border.paint))
      end
    end

    private def paint_borders(canvas, width, height, theme)
      corners = [{0_f32, 0_f32}, {width, 0_f32}, {width, height}, {0_f32, height}]
      @borders.each_with_index do |border, side|
        next unless border && border.width > 0
        path = Vector::Path.build do |builder|
          builder.move_to(*corners[side])
          builder.line_to(*corners[(side + 1) % corners.size])
          builder.line_to(width / 2_f32, height / 2_f32)
          builder.close
        end
        canvas.fill(path, theme.resolve(border.paint))
      end
    end

    private def rounded(x, y, width, height, radii : Corners)
      tl, tr, br, bl = self.class.fit_corners(radii, width, height)
      key = {x.to_f32, y.to_f32, width.to_f32, height.to_f32, tl, tr, br, bl}
      if cached = @@path_cache_lock.synchronize { @@rounded_cache[key]? }
        return cached
      end
      built = Vector::Path.build { |path| add_rounded(path, x, y, width, height, {tl, tr, br, bl}) }
      @@path_cache_lock.synchronize do
        @@rounded_cache.clear if @@rounded_cache.size >= MAX_PATH_CACHE
        @@rounded_cache[key] ||= built
      end
    end

    private def add_rounded(path, x, y, width, height, radii : Corners)
      tl, tr, br, bl = self.class.fit_corners(radii, width, height)
      half_pi = ::Math::PI / 2
      path.move_to(x + tl, y)
      path.line_to(x + width - tr, y)
      path.arc(x + width - tr, y + tr, tr, -half_pi, 0) if tr > 0
      path.line_to(x + width, y + height - br)
      path.arc(x + width - br, y + height - br, br, 0, half_pi) if br > 0
      path.line_to(x + bl, y + height)
      path.arc(x + bl, y + height - bl, bl, half_pi, 2 * half_pi) if bl > 0
      path.line_to(x, y + tl)
      path.arc(x + tl, y + tl, tl, 2 * half_pi, 3 * half_pi) if tl > 0
      path.close
    end
  end

  struct Icon < Garnet::Component
    getter path : Vector::Path, paint : Paint

    def initialize(@path : Vector::Path, @paint : Paint = Garnet::Color::WHITE)
    end

    protected def draw(canvas, width : Float32, height : Float32, theme : Theme)
      bounds = @path.bounds || return
      x, y, r, b = bounds.map(&.to_f32)
      w, h = r - x, b - y
      return unless w > 0 && h > 0 && width > 0 && height > 0
      scale = {width / w, height / h}.min
      canvas.save do
        canvas.translate((width - w*scale)/2, (height - h*scale)/2)
        canvas.scale(scale, scale)
        canvas.translate(-x, -y)
        canvas.fill(@path, theme.resolve(@paint))
      end
    end
  end

  # Asks layout to record the node's visible screen rectangle. Add
  # `Bounds.new`; after each layout `#rect` holds the clipped rectangle, or
  # nil while the node is hidden or not laid out. Layout replaces the
  # component only when the rectangle changes, so its World revision says
  # when it did.
  struct Bounds < Garnet::Component
    getter rect : Layout::Rect?

    def initialize(@rect : Layout::Rect? = nil)
    end

    # :nodoc:
    def self.record(entity : Entity, rect : Layout::Rect?) : Nil
      return if entity.dead?
      current = entity[Bounds]? || return
      entity << new(rect) unless current.rect == rect
    end
  end
end
