module Garnet::UI
  # Hit result from raycasting a 3D world ray against a `WorldUI3D` quad.
  record WorldUIHit,
    distance : Float32,
    local_x : Float32,
    local_y : Float32,
    u : Float32,
    v : Float32,
    world_point : Garnet::Math::Vec3

  # Renders a `Garnet::UI` tree onto a 3D quad in world space and translates 3D
  # pointer rays into UI layout coordinates for interactive world-space panels
  # and nameplates.
  class WorldUI3D
    # ECS component attaching a `WorldUI3D` panel to a 3D scene entity.
    struct Component < Garnet::Component
      getter panel : WorldUI3D

      getter? interactive : Bool

      def initialize(@panel : WorldUI3D, *, @interactive = true)
      end
    end

    getter root : Root
    getter router : Router
    getter pixel_width : Float32
    getter pixel_height : Float32
    property world_width : Float32
    property world_height : Float32
    property position : Garnet::Math::Vec3
    property rotation : Garnet::Math::Quaternion
    property? double_sided : Bool
    getter frame : Frame?

    def initialize(entity : Entity, @pixel_width : Float32, @pixel_height : Float32,
                   @world_width : Float32 = 2_f32, @world_height : Float32 = 1_f32,
                   @position : Garnet::Math::Vec3 = Garnet::Math::Vec3.zero,
                   @rotation : Garnet::Math::Quaternion = Garnet::Math::Quaternion.identity,
                   theme : Theme = Theme.dark, @double_sided : Bool = false)
      raise ArgumentError.new("WorldUI3D pixel dimensions must be positive") unless {@pixel_width, @pixel_height}.all? { |size| size.finite? && size > 0 }
      raise ArgumentError.new("WorldUI3D world dimensions must be positive") unless {@world_width, @world_height}.all? { |size| size.finite? && size > 0 }
      @root = Root.new(entity, theme)
      @router = Router.new
    end

    def layout(pixel_scale : Float32 = 1_f32) : Frame
      frame = @root.layout(@pixel_width, @pixel_height, pixel_scale: pixel_scale)
      @router.present(frame)
      @frame = frame
      frame
    end

    def advance(delta : Time::Span) : Nil
      @root.advance(delta)
    end

    def close : Nil
      @router.close
      @root.close
      @frame = nil
    end

    # Intersects a 3D world-space ray `(origin, direction)` with the quad's
    # local XY plane (`[-world_width/2, world_width/2] x [-world_height/2, world_height/2]`,
    # front normal `+Z`) and maps hits to UI layout coordinates `(local_x, local_y)`.
    def raycast(origin : Garnet::Math::Vec3, direction : Garnet::Math::Vec3) : WorldUIHit?
      dir_len = direction.length
      return unless dir_len > 1e-6_f32
      dir = direction * (1_f32 / dir_len)

      inv_rot = @rotation.conjugate
      local_origin = inv_rot.rotate(origin - @position)
      local_dir = inv_rot.rotate(dir)
      return if local_dir.z.abs < 1e-6_f32
      return if !@double_sided && local_dir.z > 0_f32

      t = -local_origin.z / local_dir.z
      return if t < 0_f32

      hit_x = local_origin.x + local_dir.x * t
      hit_y = local_origin.y + local_dir.y * t
      half_w = @world_width * 0.5_f32
      half_h = @world_height * 0.5_f32
      return unless hit_x >= -half_w && hit_x <= half_w && hit_y >= -half_h && hit_y <= half_h

      u = (hit_x + half_w) / @world_width
      v = (half_h - hit_y) / @world_height
      hit_at(u, v, origin + dir * t, t)
    end

    private def hit_at(u, v, world_pt, distance)
      ui_x = (u * @pixel_width).clamp(0_f32, @pixel_width.prev_float)
      ui_y = (v * @pixel_height).clamp(0_f32, @pixel_height.prev_float)
      WorldUIHit.new(distance, ui_x, ui_y, u, v, world_pt)
    end

    # Moves the UI pointer using a 3D world ray. Returns the hit if inside the quad.
    def pointer_move(origin : Garnet::Math::Vec3, direction : Garnet::Math::Vec3) : WorldUIHit?
      hit = raycast(origin, direction) || return
      @router.move(hit.local_x, hit.local_y)
      hit
    end

    # Performs a pointer click at the 3D ray intersection point.
    def pointer_click(origin : Garnet::Math::Vec3, direction : Garnet::Math::Vec3) : WorldUIHit?
      hit = raycast(origin, direction) || return
      @router.move(hit.local_x, hit.local_y)
      @router.down
      @router.up
      layout
      hit
    end

    # Model matrix placing the unit quad in world space at `@position`, `@rotation`,
    # scaled to `@world_width` x `@world_height`.
    def quad_transform : Garnet::Math::Mat4
      Garnet::Math::Mat4.translation(@position) *
        @rotation.matrix *
        Garnet::Math::Mat4.identity.scale(@world_width, @world_height, 1_f32)
    end

    # Returns a `Graphics::Draw3D` rendering the UI surface *texture* on this 3D quad.
    def to_draw3d(texture : Graphics::Texture) : Graphics::Draw3D
      material = Graphics::Material3D.new(
        texture: texture,
        unlit: true,
        alpha: Graphics::Alpha3D::Blend,
        double_sided: @double_sided,
        casts_shadow: false
      )
      Graphics::Draw3D.new(QUAD_MESH, quad_transform, material: material)
    end

    QUAD_MESH = Graphics::Mesh3D.new(
      Graphics::Stream(Float32).new([
        -0.5_f32, -0.5_f32, 0_f32,
        0.5_f32, -0.5_f32, 0_f32,
        0.5_f32, 0.5_f32, 0_f32,
        -0.5_f32, 0.5_f32, 0_f32,
      ]),
      Graphics::Stream(UInt32).new([0_u32, 1_u32, 2_u32, 0_u32, 2_u32, 3_u32]),
      uvs: Graphics::Stream(Float32).new([
        0_f32, 1_f32,
        1_f32, 1_f32,
        1_f32, 0_f32,
        0_f32, 0_f32,
      ]),
      normals: Graphics::Stream(Float32).new([
        0_f32, 0_f32, 1_f32,
        0_f32, 0_f32, 1_f32,
        0_f32, 0_f32, 1_f32,
        0_f32, 0_f32, 1_f32,
      ])
    )
  end
end
