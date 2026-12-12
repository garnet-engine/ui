module Garnet::UI
  # Marker components the built-in widgets carry, so stylesheets can style
  # them by kind (`.Tooltip`, `.Tab.UnderlinedTab:current`):
  #
  # | Marker | On |
  # |---|---|
  # | `Popover`, `MenuItem`, `SelectTrigger`, `Tooltip`, `Toast`, `Dialog` | menus, selects, tooltips, toasts and dialogs |
  # | `TableHeader`, `TableCell` | table headers and cells |
  # | `Progress`, `Pill`, `KeyCap`, `Avatar`, `Skeleton`, `Link` | indicators |
  # | `SplitHandle` | split pane dividers |
  # | `DockRegion`, `TabBar`, `Tab`, `UnderlinedTab`, `DropTarget`, `DockToggle`, `DockCollapse`, `DockGuide` | docks |
  #
  # Widgets also set `Current` (an active tab) and `DropTarget` (a tab a
  # dragged panel would stack onto), and the router sets `DragOver` on the
  # `Droppable` a drag is over, which the standard look rings in the primary
  # color.
  {% for name in %w[Popover MenuItem SelectTrigger Tooltip Toast Dialog TableHeader TableCell Progress Pill KeyCap Avatar
                   Skeleton Link SplitHandle DockRegion DockSlot TabBar Tab UnderlinedTab DropTarget DockToggle DockCollapse DockGuide] %}
    struct {{ name.id }} < Garnet::Component
    end
  {% end %}

  class StyleSheet
    # The look of the built-in widgets and of attention (`:changed` glows
    # and `:badged` dots), in *theme*'s colors. Add rules after it, or in
    # a nested `Styles`, to change any of it.
    def self.standard(theme : Theme = Theme.dark) : StyleSheet
      background, surface, popover = theme.color(:background), theme.color(:surface), theme.color(:popover)
      foreground, muted, primary = theme.color(:foreground), theme.color(:muted), theme.color(:primary)
      accent, border, ring = theme.color(:accent), theme.color(:border), theme.color(:ring)
      edge = Border.new(1_f32, border)
      guide = Garnet::Color.new(0.31_f32, 0.62_f32, 0.88_f32, 0.27_f32)
      UI.stylesheet do
        rule(".Popover", &.box(fill: popover, radius: 6_f32, border: edge))
        rule ".MenuItem" { |style| style.foreground(foreground).box(radius: 4_f32) }
        rule(".MenuItem:hovered", &.box(fill: accent, radius: 4_f32))
        rule(".MenuItem:current", &.box(fill: accent, radius: 4_f32, border: Border.new(1_f32, primary)))
        rule(".MenuItem:disabled", &.foreground(muted))
        rule(".SelectTrigger", &.foreground(foreground))
        rule(".Tooltip", &.box(fill: popover, radius: 4_f32))
        rule(".Toast", &.box(fill: surface, radius: 8_f32, border: edge))
        rule(".Dialog", &.box(fill: surface, radius: 8_f32, border: edge))
        rule ".TableHeader" { |style| style.foreground(foreground).box(fill: accent) }
        rule(".TableCell", &.foreground(foreground))
        rule(".Progress", &.box(fill: accent, radius: 999_f32))
        rule ".Pill" { |style| style.foreground(foreground).box(fill: accent, radius: 6_f32) }
        rule(".Pill.KeyCap", &.box(fill: surface, border: edge, radius: 4_f32))
        rule ".Avatar" { |style| style.foreground(foreground).box(fill: accent, radius: 999_f32) }
        rule(".Skeleton", &.box(fill: accent, radius: 999_f32))
        rule(".Link", &.foreground(foreground))
        rule(".SplitHandle", &.box(fill: border))
        rule(".DockRegion", &.box(fill: surface))
        rule(".TabBar", &.box(fill: background, bottom: edge))
        rule ".Tab" { |style| style.foreground(foreground).box(fill: surface) }
        rule(".Tab:current", &.box(fill: accent))
        rule ".Tab.UnderlinedTab" { |style| style.foreground(muted).box }
        rule ".Tab.UnderlinedTab:current" { |style| style.foreground(foreground).box(fill: surface, bottom: Border.new(2_f32, primary)) }
        rule(".Tab.DropTarget", &.box(fill: accent, border: Border.new(2_f32, primary)))
        rule(".Tab.UnderlinedTab.DropTarget", &.box(fill: accent, border: Border.new(2_f32, primary)))
        rule(".DockToggle", &.box(radius: 4_f32))
        rule(".DockToggle:hovered", &.box(fill: surface, radius: 4_f32))
        rule(".DockToggle:pressed", &.box(fill: border, radius: 4_f32))
        rule(".DockCollapse", &.box(fill: surface, radius: 3_f32))
        rule(".DockGuide", &.box(fill: guide, border: Border.new(2_f32, primary)))
        rule(":changed", &.glow(ring, width: 2, tint: 0.22, radius: 4, fades_with: Changed.name))
        rule(":badged", &.dot(primary, radius: 3.5))
        rule(":drag_over", &.glow(primary, width: 2, tint: 0.3, radius: 4))
      end
    end

    # `.standard` in `Theme.dark`.
    def self.dark : StyleSheet
      standard(Theme.dark)
    end

    # `.standard` in `Theme.light`.
    def self.light : StyleSheet
      standard(Theme.light)
    end
  end
end
