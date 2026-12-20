module Garnet::UI
  class WorldUI3D
    # Each placement owns an independent widget tree and interaction state.
    def self.mount(document : Declarative::Document, context : Declarative::MountContext,
                   target : Graphics::RenderTarget, *, world_width : Float32 = 2_f32,
                   world_height : Float32? = nil, double_sided = false) : self
      height = world_height || world_width * target.height / target.width
      entity, scope = document.instantiate(context)
      panel = new(entity, target.width.to_f32, target.height.to_f32, world_width, height,
        theme: context.theme, double_sided: double_sided)
      panel.prepare(target)
      panel
    rescue ex
      panel.try(&.close)
      scope.try(&.close)
      raise ex
    end

    @target : Graphics::RenderTarget?
    private FRONT = Graphics::Material3D.new(unlit: true, alpha: :blend, double_sided: false, casts_shadow: false)
    private BOTH  = Graphics::Material3D.new(unlit: true, alpha: :blend, double_sided: true, casts_shadow: false)

    protected def prepare(@target : Graphics::RenderTarget)
      layout
    end

    # Register once per world. Scene extraction supplies the final matrix
    # including ancestor transforms and the current camera's billboard pose.
    def self.register(world : World)
      Scene.drawables(world).register_3d(Component) do |_, component, transform, output|
        unless output.shadow_pass? || component.panel.root.closed?
          component.panel.extract(transform, output)
        end
      end
    end

    protected def extract(parent, output) : Nil
      model = parent * quad_transform
      return unless output.visible?(QUAD_MESH.bounds, model)
      current = @frame || layout
      target = @target ||= Graphics::RenderTarget.new(@pixel_width.ceil.to_i, @pixel_height.ceil.to_i)
      surface = Graphics::Surface3D.new(current.drawing, target)
      material = @double_sided ? BOTH : FRONT
      output.append_visible(Graphics::Draw3D.new(QUAD_MESH, model, material: material,
        surface: surface, highlighted: output.highlighted?))
    end

    record Target, owner : Entity, panel : WorldUI3D, hit : WorldUIHit

    # Match the drawn surface to the presented frame. A stale draw must
    # never dispatch a click into a replacement screen on the same entity.
    protected def projected_hit(ray, draw, distance) : WorldUIHit?
      return if @root.closed?
      surface = draw.surface || return
      return unless @frame.try(&.drawing.same?(surface.drawing))
      inverse = draw.transform.inverse_affine_3d? || return
      return if !draw.material.double_sided? && inverse.transform_direction(ray.direction).z >= 0
      point = ray.origin + ray.direction * distance
      local = inverse.transform_point(point)
      hit_at(local.x + 0.5_f32, 0.5_f32 - local.y, point, ray.direction.length * distance)
    end

    # Supply the owner/draw pairs yielded by Scene#extract_3d or #draw_3d.
    # Only test scene geometry after a ray touches a panel. Ordinary meshes
    # block input at triangle depth, using the same rule as viewport picking.
    def self.pick(view : Graphics::ViewportProjection, draws : Array(Tuple(Entity, Graphics::Draw3D)), x, y) : Target?
      return unless view.inside?(x, y)
      ray = view.ray(x, y)
      nearest = 1_f32
      selected = nil
      draws.each do |owner, draw|
        next if owner.dead?
        component = panel_component(owner, draw) || next
        next unless component.interactive?
        panel = component.panel
        distance = ray.hit(draw, nearest) || next
        next if selected && distance == nearest
        hit = panel.projected_hit(ray, draw, distance) || next
        nearest = distance
        selected = Target.new(owner, panel, hit)
      end
      selected if selected && !occluded?(ray, draws, nearest)
    end

    private def self.panel_component(owner, draw)
      owner[Component]? if draw.surface && draw.mesh == QUAD_MESH
    end

    private def self.occluded?(ray, draws, nearest)
      draws.any? do |owner, draw|
        next if owner.dead?
        next if panel_component(owner, draw)
        ray.hit(draw, nearest).try { |depth| depth < nearest }
      end
    end

    # Route one pointer through successive rendered views. Leaving a panel
    # cancels its press, including when a nearer object occludes the panel.
    class PointerRouter
      @active : WorldUI3D?
      @owner : Entity?
      @pressed = false

      def blur : Nil
        previous = @active
        @owner = nil
        @active = nil
        @pressed = false
        previous.router.blur if previous && !previous.router.closed?
      end

      def move(view, draws, x, y) : Target?
        target = WorldUI3D.pick(view, draws, x, y)
        blur unless @active.same?(target.try(&.panel)) && @owner.same?(target.try(&.owner))
        return unless target
        @owner = target.owner
        @active = target.panel
        target.panel.router.move(target.hit.local_x, target.hit.local_y)
        target
      end

      def down(view, draws, x, y) : Target?
        target = move(view, draws, x, y) || return
        @pressed = true
        target.panel.router.down
        target
      end

      def up(view, draws, x, y) : Target?
        target = move(view, draws, x, y) || return
        return unless @pressed
        @pressed = false
        target.panel.router.up
        target
      end
    end
  end
end
