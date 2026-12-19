require "./widget_model"

module Garnet::UI
  struct FocusNeighbors < Garnet::Component
    getter targets : Hash(String, String)

    def initialize(@targets)
    end
  end

  module Declarative
    class Document
      private def caption(spec, ctx, text)
        Label.new(text, ctx.fonts.regular, spec.style.resolved_font_size(ctx.theme), spec.style.resolved_foreground(ctx.theme))
      end

      private def build_control(spec, ctx, children)
        style = spec.style.to_ui_style(ctx.theme)
        if builder = Catalog.lookup(spec.type).builder
          return builder.call(spec, ctx)
        end
        case spec.type
        when "scroll_view", "list"
          scroll(spec, ctx, style)
        when "checkbox"
          Widgets.checkbox(caption(spec, ctx, ctx.resolve_text(spec)), style, checked: spec.flag?("checked"))
        when "switch"
          Widgets.switch(caption(spec, ctx, ctx.resolve_text(spec)), style, checked: spec.flag?("checked"))
        when "slider"
          Widgets.slider(spec.number("value"), minimum: spec.number("minimum"), maximum: spec.number("maximum", 1_f32), step: spec.number("step"), style: style)
        when "text_field"
          label = caption(spec, ctx, ctx.resolve_text(spec))
          Widgets.text_field(TextField.new(label.text, label.family, label.size, label.color, multiline: spec.flag?("multiline")), style)
        when "image"
          image(spec, ctx, style)
        else
          choice(spec, ctx, style, children)
        end
      end

      private def choice(spec, ctx, style, children)
        labels = spec.strings("options").map { |value| caption(spec, ctx, value) }
        index = spec.number("selected").to_i
        case spec.type
        when "tabs"        then Widgets.tabs(labels, children, selected: index, style: style)
        when "radio_group" then Widgets.radio_group(labels, selected: index, style: style)
        when "select"
          trigger = Widgets.button(labels[index], style)
          trigger << SelectTrigger.new
          trigger << Semantics.new(:combo_box)
          trigger << Choice.new(index)
          trigger << Bind.apply(-> { trigger[Choice].value }) do |node, current|
            current.try { |i| labels[i]?.try { |label| node << Caption.new(label) } }
          end
          trigger
        else raise ArgumentError.new("Missing builder for #{spec.type}")
        end
      end

      private def overlays(root, node, spec, ctx)
        if spec.type == "select"
          actions = spec.strings("options").map_with_index do |option, index|
            MenuAction.new(caption(spec, ctx, option), -> { node << Choice.new(index); nil })
          end
          Widgets.dropdown_menu(root, node, actions, width: spec.style.width || 160_f32)
        end
        if text = spec.attributes["tooltip"]?.try(&.as_s)
          Widgets.tooltip(root, node, caption(spec, ctx, text))
        end
      end

      private def scroll(spec, ctx, style)
        node = if spec.type == "list"
                 virtual_list(spec, ctx, style)
               else
                 Widgets.scroll_view(style.layout)
               end
        node << Style.new(style.layout, style.background, true, style.visible?, style.enabled?)
        node
      end

      private def virtual_list(spec, ctx, style)
        entries = spec.strings("items")
        data = spec.bind.try { |key| ctx.model.lists[key]? }
        rows = -> { data.try(&.read) || entries }
        Widgets.virtual_list(-> { rows.call.size }, spec.number("row_height", 28_f32), layout: style.layout) do |slot|
          label = caption(spec, ctx, "")
          item = spec.action ? Widgets.button(label) : Widgets.label(label)
          item << Bind.text { rows.call[slot[RowIndex].value]? || "" }
          if (command = spec.action) && (handler = ctx.on_action)
            item[Interactive].state.on(:click) { |_| handler.call("#{command}:#{slot[RowIndex].value}") }
          end
          item
        end
      end

      private def image(spec, ctx, style)
        source = spec.attributes["source"]?.try(&.as_s) || ""
        region = ctx.textures[source]? || raise ArgumentError.new("Missing texture '#{source}' on #{spec.id}")
        slice = spec.number("slice").to_i
        node = Widgets.panel(style)
        node << BoxStyle.new(nine_patch: Graphics::NinePatch.new(region, slice, slice, slice, slice))
        node << Semantics.new(:image)
        node
      end

      private def decorate(entity, spec, ctx, scope)
        attrs = spec.attributes
        semantics = entity[Semantics]?
        role = attrs["role"]?.try { |value| Role.parse(value.as_s) }
        label = attrs["accessible_name"]?.try(&.as_s)
        if spec.test_id || label || role
          entity << Semantics.new(role || semantics.try(&.role) || Role::Text, label || semantics.try(&.label), test_id: spec.test_id)
        end
        if entity[Interactive]?
          entity << FocusId.new(spec.id)
          entity << RequestFocus.new if spec.flag?("initial_focus")
          if links = attrs["focus"]?
            entity << FocusNeighbors.new(links.as_h.transform_values(&.as_s))
          end
        end
        paint(entity, spec, ctx, scope)
      end

      private def paint(entity, spec, ctx, scope)
        attrs = spec.attributes
        return if spec.type == "image"
        box = spec.style.to_box_style(ctx.theme)
        if states = attrs["states"]?
          state_paint(entity, spec, ctx, scope, states, box)
        elsif box
          entity << box
        end
      end

      private def state_paint(entity, spec, ctx, scope, states, box)
        base = box || BoxStyle.new(fill: entity[Style].background)
        variants = states.as_h.transform_values do |overrides|
          style = StyleSpec.from_any(JSON::Any.new(spec.style.extra.merge(overrides.as_h)))
          style.to_box_style(ctx.theme) || BoxStyle.new(fill: style.to_ui_style(ctx.theme).background)
        end
        target = ComputedTarget(BoxStyle).new { variants[interaction_state(entity)]? || base }
        duration = spec.number("transition_ms")
        if duration > 0 && !ctx.reduced_motion?
          Transitions.box(scope, entity, target, duration.milliseconds) { ctx.theme }
        else
          UI.bind(entity, Bind.new(Apply(BoxStyle).new(target) { |node, paint| node << paint }))
        end
      end

      private def interaction_state(entity)
        return "disabled" unless entity[Style].enabled?
        state = entity[Interactive]?.try(&.state)
        return "pressed" if state.try(&.pressed?)
        return "hover" if state.try(&.hovered?)
        return "focus" if state.try(&.focused?)
        return "selected" if entity[Checked]?.try(&.checked?)
        "normal"
      end
    end
  end
end
