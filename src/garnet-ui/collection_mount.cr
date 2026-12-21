module Garnet::UI::Declarative
  class MountContext
    def dispatch_item(command : String, id : String) : Nil
      if handler = on_item
        handler.call(command, id)
      else
        on_action.try(&.call("#{command}:#{id}"))
      end
    end
  end

  private class ItemCell
    def initialize(@view : ItemView, @slot : Entity, @column : Int32)
    end

    def current
      @view.at(@slot, @column)
    end

    def reveal(direction)
      @view.reveal(@slot, @column, direction)
    end

    def selected?
      !!current.try { |item| item.id == @view.source.selected }
    end

    def activate(ctx, command, route = nil, event = nil)
      item = current || return
      @view.source.select(item.id)
      if route && event
        route.call(item.id, event)
      elsif command
        ctx.dispatch_item(command, item.id)
      end
    end

    def context(ctx)
      model = Model.new
      ctx.model.each_handler do |destination, handler|
        model.handle(destination) do |event|
          if item = current
            @view.source.select(item.id)
            handler.call(event.copy_with(item_id: item.id))
          end
        end
      end
      model.numbers.merge!(ctx.model.numbers)
      model.flags.merge!(ctx.model.flags)
      model.choices.merge!(ctx.model.choices)
      model.lists.merge!(ctx.model.lists)
      model.collections.merge!(ctx.model.collections)
      values = ctx.values.dup
      values["item.id"] = ComputedTarget(String).new { current.try(&.id) || "" }
      model.flags["item.selected"] = ComputedTarget(Bool).new { selected? }
      @view.source.schema.fields.each do |name, kind|
        key = "item.#{name}"
        case kind
        when "number"
          model.numbers[key] = ComputedTarget(Float32).new { current.try(&.values[name].to_f32) || 0_f32 }
        when "boolean"
          model.flags[key] = ComputedTarget(Bool).new { !!current.try(&.values[name].in?("true", "1", "on")) }
        else
          values[key] = ComputedTarget(String).new { current.try(&.values[name]) || "" }
        end
      end
      MountContext.new(ctx.fonts, ctx.theme, values: values, messages: ctx.messages, locale: ctx.locale, model: model,
        textures: ctx.textures, reduced_motion: ctx.reduced_motion?, on_action: ->(action : String) { activate(ctx, action); nil })
    end
  end

  class Document
    private def build_collection(spec, ctx, scope)
      key = spec.bind || ""
      source = ctx.model.collections[key]? || raise ArgumentError.new("Missing collection '#{key}'")
      filter = spec.attributes["bind_filter"]?.try { |name| ctx.values[name.as_s]? }
      view = ItemView.new(source, spec, filter)
      root = Widgets.panel(spec.style.to_ui_style(ctx.theme))
      fit = ->(width : Float32, scroll : ScrollPosition) { view.fit(width, scroll) } if spec.attributes.has_key?("min_cell_width")
      list = Widgets.virtual_list(-> { view.count }, spec.number("row_height", 44_f32),
        offsets: -> { view.offsets }, initial: 4, fit: fit) do |slot|
        row = Widgets.panel(Style.new(layout: Layout::Style.new(direction: :row, grow: 1, min_height: 0)))
        view.columns.times do |column|
          cell = ItemCell.new(view, slot, column)
          row << collection_cell(spec, ctx, scope, cell, view.columns)
        end
        row
      end
      view.list = list
      root << list
      message = Widgets.label(caption(spec, ctx, ""), Style.new(layout: Layout::Style.new(absolute: true, x: 0, y: 0, width: Layout::Length.percent(100))))
      UI.bind(message, Bind.text { view.status })
      UI.bind(message, Bind.compute(Shown) { fit ? view.count.zero? : view.rows.empty? })
      root << message
      root
    end

    private def collection_cell(spec, ctx, scope, cell, columns)
      width = Layout::Length.percent(100_f32 / columns)
      node = Widgets.button(style: Style.new(layout: Layout::Style.new(width: width, min_width: 0, min_height: 0, shrink: 0), clip: true))
      node << FocusReveal.new { |direction| cell.reveal(direction) }
      UI.bind(node, Bind.compute(Shown) { !!cell.current })
      UI.bind(node, Bind.compute(Checked) { cell.selected? })
      UI.bind(node, Bind.apply(-> { cell.current }) do |entity, item|
        if item
          id = "#{spec.test_id || spec.id}.#{item.id}"
          entity << Semantics.new(:button, item.values["name"]? || item.id, test_id: id)
          entity << FocusId.new(id)
        end
      end)
      wire_cell(node, spec, ctx, cell)
      if spec.children.empty?
        label = Widgets.label(caption(spec, ctx, ""))
        UI.bind(label, Bind.text { cell.current.try { |item| item.values["name"]? || item.id } || "" })
        node << label
      else
        local = cell.context(ctx)
        nodes = {} of String => Entity
        pending = [] of Tuple(Entity, NodeSpec)
        spec.children.each do |child|
          node << build_node(child, local, scope, pending, nodes)
        end
        nodes.each { |id, child| scope_control(child, id, spec.test_id || spec.id, cell, nodes) }
      end
      node
    end

    private def wire_cell(node, spec, ctx, cell)
      route = command_route(spec, ctx)
      pressed = nil.as(String?)
      node[Interactive].state.on(:pointer_down, capture: true) { |_| pressed = cell.current.try(&.id) }
      node[Interactive].state.on(:click, capture: true) do |event|
        event.stop_immediate_propagation if event.local_position && pressed != cell.current.try(&.id)
      end
      node[Interactive].state.on(:click) do |event|
        next unless event.phase.target?
        cell.activate(ctx, spec.action, route, event)
      end
      if spec.flag?("draggable")
        node << Draggable.new(-> {
          cell.current.try { |item| DragPayload.new("collection:#{spec.bind}", [item.id], item.values["name"]? || item.id) }
        })
      end
    end

    private def scope_control(child, id, prefix, cell, nodes)
      semantics = child[Semantics]?
      links = child[FocusNeighbors]?.try(&.targets)
      return unless semantics.try(&.test_id) || child[Interactive]?
      UI.bind(child, Bind.apply(-> { cell.current.try(&.id) }) do |entity, key|
        next unless key
        path = "#{prefix}.#{key}"
        entity << FocusId.new("#{path}.#{id}") if entity[Interactive]?
        if semantics && (test_id = semantics.test_id)
          entity << Semantics.new(semantics.role, semantics.label, test_id: "#{path}.#{test_id}")
        end
        if links
          entity << FocusNeighbors.new(links.transform_values { |target| nodes.has_key?(target) ? "#{path}.#{target}" : target })
        end
      end)
    end

    private def attach_drop(entity, spec, ctx)
      key = spec.attributes["drop_collection"].as_s
      action = spec.action || return
      route = command_route(spec, ctx)
      entity << Droppable.new(["collection:#{key}"])
      entity[Interactive].state.on(:drop) do |event|
        if id = event.payload.try(&.items.first?)
          if source = ctx.model.collections[key]?
            next unless source.items.any?(&.id.==(id))
            source.select(id)
            route ? route.call(id, event) : ctx.dispatch_item(action, id)
          end
        end
      end
    end
  end
end
