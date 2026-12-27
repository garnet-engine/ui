# Garnet UI

Use `Garnet::UI::Messages` to format labels with a configured fallback catalog.
For example, `format("fr-CA", "menu.play")` checks Canadian French, French and
the configured default. Pass named arguments as a string hash for placeholders
such as `{player}`. A label built from a block shows its current result:

```crystal
locale = "en"
parent << Garnet::UI::Widgets.label(family) { messages.format(locale, "menu.play") }
locale = "fr-CA"
```

The next layout recomputes the text and uses it for measurement, drawing and
accessibility (pass `revision:` to recompute only when a number changes; see
[Reactivity](#reactivity-entities-components-and-bindings)). Dialogue and headless
code can use the same catalog directly through [Garnet Localization](../localization).

The GLFW adapter routes D-pad focus, A activation and
B dismissal alongside the keyboard and pointer paths.

Use `TextField.new(..., multiline: true)` for a wrapping editor with
grapheme-safe navigation and scrolling. Attach `SubmitOnEnter.new { send_draft }`
to a text field widget to submit on Enter after input dispatch. Shift+Enter
still inserts a newline in a multiline field. Pasting text and accepting an
IME composition never trigger submission.
The UI plugin routes `Devices#text_preedit` to the focused field. Each
preview replaces the last one. Cancellation restores the selection and
the field value changes only on commit.

Use `Widgets.virtual_list(row_heights, height)`
to recycle visible rows with precomputed variable heights. Fixed heights
continue to use the count and row-height overload.

For a sidebar outside a dock, use `Widgets.sidebar_toggle(:right, "Inspector",
collapsed: true)`. Wire the click through `Interactive` and call
`Widgets.update_sidebar_toggle(button, :right, "Inspector", collapsed: hidden)`
when visibility changes. The icon and accessible action match `DockLayout`.

`garnet-ui/ios` publishes the router's semantic snapshot as UIKit accessibility
elements and routes activation back to the presented control. Link
`ui/native/ios_bridge.m` with the reusable iOS host. Call
`IOSBridge#open_text(buffer, bounds)` to attach a UIKit editor in view points.
The editor delivers committed text, selections, and IME marked text to the
shared buffer. Close the bridge before releasing its router.

Code-first flexbox widgets built from ordinary scene entities and components.
`garnet-layout` stays independently usable. UI has no renderer or host dependency;
applications choose their font provider and supply input in their layout units.

Build prerequisites are a C++20 compiler and Make for Yoga, plus pkg-config,
FriBidi and libunibreak for the text-layout dependency. The interactive example
also needs GLFW/OpenGL and HarfBuzz 14+; it uses the pinned OFL font fixtures from
`harfbuzz/testing`. HarfBuzz is a development/example provider, not a required
UI runtime provider; applications can supply another `Text::Font` implementation.

```crystal
require "garnet-ui"
alias U = Garnet::UI
alias L = Garnet::Layout

panel = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 12_f32)))
button = U::Widgets.button(style: U::Style.new(
  layout: L::Style.new(width: L::Length.points(140), height: L::Length.points(40)),
  background: Garnet::Color.new(0.1_f32, 0.3_f32, 0.5_f32, 1_f32)))
panel << button
button[U::Interactive].state.on(:click) { |_event| puts "Play" }
view = U::Root.new(panel)
input = U::Router.new

frame = view.layout(640_f32, 480_f32)
# Render/present frame.drawing with the chosen renderer, then:
input.present(frame)
input.move(20_f32, 20_f32)
input.down
input.up
# On shutdown: input.close; view.close
```

`Widgets.label(Label.new(text, family, size))` adds shaped, measured text.
Pass a Label to `Widgets.button` for a caption. Label content, font, size and
color are immutable; replace the `Caption` component to update them. Each label
retains up to eight width-constrained paragraphs/drawings, so unchanged text
reuses vector primitives. A captioned node is a measured leaf; compose separate
caption entities inside containers when children are required. The standalone
`examples/headless.cr` works without a font provider, window or renderer.

## Scene and layout ownership

Every live descendant under a UI root requires a UI `Style`. Game components
can coexist on these same entities. The existing entity hierarchy is the only
hierarchy authority. Each layout derives a temporary Yoga tree, then publishes
`Box`, scene `Placement`, `Visibility`, graphics `Picture` and optional rectangle
`Clip` components. UI owns those output components and rewrites them every
layout, so layout raises `ArgumentError` when it finds one the game set instead
of silently replacing it. Position nodes with `Layout::Style` (`absolute: true,
x:, y:`), hide them with `Style` `visible: false` or `display: false`, and
author the separate scene `Transform` for animation; effective placement is
`T(layout) * visual_transform`. To draw on a UI node, give it a `UI::Picture`
(or build it with `Widgets.picture(drawing, style)`) and replace that component
whenever the drawing changes; `ContentPaint` draws with a callback instead.
Padding/border is included once, in content measurement and painting.

`layout.display: false` removes a subtree from layout/render/input; `visible:
false` keeps layout space but hides painting/input. `enabled: false` disables
input through a subtree without changing layout or painting. Rectangle clips
affect descendants in both rendering and hit testing, including rotations and
nonuniform scales. Singular transforms are not hittable. Input is bounded by
the presented viewport. Custom masks, live viewports/surfaces/patterns and
authored non-UI clips are rejected within this UI slice rather than routed
against incorrect geometry. Other drawable components may coexist, but hit
regions remain layout rectangles rather than pixel-alpha tests.

Roots and routers belong to one execution owner. Layout currently rebuilds the
small native layout tree and scene pictures each call; it is not an incremental
layout engine. Prior frames/drawings remain immutable. `Root#close` cancels owned
handlers; removed entities are cleaned up on layout or input synchronization.

## Input and handler lifetime

Publish a frame to the router only after presenting its drawing. Pointer
positions are in that frame's coordinate system. For HiDPI, the menu example
uses window units for layout/input and scales the drawing into framebuffer
pixels. The frame retains transform, clip and stacking data. Changes to layout,
visual transforms or Z do not change hit testing until a new frame is presented;
current destruction, detachment, disabled and hidden state is checked before
every listener invocation.

Assign `router.trace = Garnet::UI::DispatchTrace.new(100)` to inspect the
last 100 routed events. Read `trace.entries` in dispatch order. Each entry
records the target path (widget names and test IDs), local coordinates,
the listeners actually called in capture, target and bubble order, elapsed
time, propagation stops, default prevention and failures. Listener timings
exclude deferred work. Dispatch time includes tracing overhead. The trace
stores no live entities, text input or drag payloads. Pointer moves and
drag-over events are omitted unless `moves: true` is passed. Use
`trace.paused = true` to freeze, `trace.clear` to discard history, or
`router.trace = nil` to detach. No trace is installed by default.

For declarative screens, pass a fresh `Garnet::UI::Declarative::StyleTrace`
as `style_trace:` to `Document.from_any` or `Document.from_json`. Each entry
identifies the expanded widget, applied class, matching size rule or
component style patch, and elapsed merge time. Shadowed declarations still
cost time. Unmatched sizes, plain inline declarations, layout and paint are
excluded. Small timings include clock overhead. Omit the trace in gameplay
to skip clock reads and sample storage.

Pass `trace: Garnet::UI::LayoutTrace.new` to `Root#layout` to profile a
single CPU pass. Keep the trace to read `entries` after layout. Each entry
identifies the widget by name and test ID. Its `sync` duration covers
binding updates and layout preparation, excluding descendants. Its
`paint` duration covers the picture cache lookup and any drawing commands
recorded for that widget. `picture` distinguishes hidden, empty, cached and
recorded output. The shared layout solver and text measurement run in
`trace.solve`. These timings include instrumentation overhead and exclude
GPU execution. Reusing the trace resets its counters and leaves earlier
entry snapshots intact. Ordinary layout calls skip the timing probes.

On bound widgets, `entry.bindings` lists each binding in execution order.
Each sample contains its label, duration and whether the binding reported
an update. That duration is part of `sync`. It includes target reads and
updates performed by the binding, even when a read finds no change.
Declarative controls use property and field names. For a custom binding,
use a static label such as `Bind.text { score.to_s }.named("Score")`
before combining it with other bindings. Unnamed bindings use their
position. The trace retains no target or bound value.

Hosts can compare `Router#idle_input_key` alongside scene and layout revisions
to skip drawing an unchanged frame, even while a built-in text field has
focus. The key tracks selection, preedit, text and routed events. A `nil`
key means a custom input handler is editing text and needs its normal frame
loop. Check the key again after presenting to catch requested focus changes.

`Interaction#on(kind, capture: false)` returns a subscription; `close` it to
detach the listener (`cancel` remains as a deprecated alias).
Pointer down/up/move and click dispatch through capture, target and bubble
phases with `target`, `current_target`, world `x/y` and `phase`. Listener lists
and the route are snapshotted for an event. Additions start on the next event,
and cancelled listeners are skipped. `stop_propagation` preserves remaining
listeners on the current target; `stop_immediate_propagation` also stops them.
`prevent_default` cancels pointer-down focus/activation or a pointer-up click.
`event.defer { ... }` applies changes after the complete input action. Direct
structural edits are allowed but invalidate pending routes immediately.

There is one primary pointer. Down implicitly captures its owner until up or
cancellation; releasing elsewhere does not click.

Every mouse button is routed. `down(button: :right)` and `up(button: :right)`
(the adapters pass the button) send the other buttons' presses to the target
under the pointer, which captures that button's moves, release and cancel
until it is let go. `Event#button` says which button an event is about.
Listeners get other buttons' pointer events only when they ask, so existing
handlers stay primary-only: `on(:pointer_down, button: :middle)` takes one
button and `button: nil` every button. Other buttons don't press, focus or
click. A right press also opens a context menu (`ContextMenu`) unless a
pointer-down listener calls `prevent_default`, as a right-drag camera does;
the drag keeps its capture either way. `blur` and Escape cancel held buttons
with `PointerCancel`. With `Event#shift?`, `#primary?` and the other modifier
tests, a canvas needs no host mouse callbacks:

```crystal
state = view[UI::Interactive].state
state.on(:pointer_down, button: nil) do |event|
  event.prevent_default if event.button.right? # no context menu on a right-drag
  camera.begin_drag(event.button, event.local_position, pan: event.button.middle? || event.shift?)
end
state.on(:pointer_move, button: nil) { |event| camera.drag(event.local_position) }
state.on(:pointer_up, button: nil) { |_event| camera.end_drag }
state.on(:pointer_cancel, button: nil) { |_event| camera.end_drag }
``` Hover state follows the
actual hit path while captured moves/up still route to the pressed owner.
`tab(reverse: true)` cycles focus through eligible entries in paint order;
`activate` invokes the same click action. The menu maps Tab/Shift-Tab and
Enter/Space to these calls. Focus/hover notifications are target-only. `blur`
cancels pointer capture, focus and hover on host focus loss. Disabled owners
lose interaction state; dead/detached owners and closed views cancel callbacks.
Reparenting within the same root cancels stale focus/capture routes but preserves
the live widget's handlers for the next presented frame.
Routing is synchronous and not reentrant; use `defer` for nested input work.

`hovered?`, `pressed?` and `focused?` are plain state written by the router;
`Interaction#revision` increments whenever one changes, so code that reads
them can skip unchanged frames. `ui.states` mirrors them into `Hovered`,
`Pressed` and `Focused` components. Application-owned tracks and tweens can
read them; UI owns no clock or update loop. Callback exceptions propagate to the caller after dispatch cleanup.
No global input hooks or native callbacks are installed by requiring this shard.

Labels retain paragraph geometry through the text-layout primitive's bounded
preparation cache. Panel backgrounds and rectangular clips use the existing
shared quad with draw-local size transforms; changing paint or rectangle size
does not allocate new mesh streams. Scene placement and hit-test regions still
come from the current layout frame.

## Drag and drop

Drags are routed like every other pointer event, so they cross docked
panels, split panes and mode views alike: whatever one `Router` presents.

* `Draggable.new(-> { payload })` makes an element a drag source. A press
  that moves more than `Router::DRAG_THRESHOLD` points starts a drag with
  the `DragPayload` the proc returns then (nil: none). A payload has a
  `kind` (`"assets"`, `"folder"`, …), `items` (GUIDs, paths) and a `label`.
  The press is cancelled (`PointerCancel`), so the source doesn't click.
* `Droppable.new(kinds, accepts)` makes an interactive element a drop
  target for those payload kinds; the optional proc refines the choice.
  The nearest accepting ancestor of what the pointer is over gets
  `DragEnter`, `DragOver` on each move, `DragLeave`, and `Drop` on
  release, each with `Event#payload`; it carries the `DragOver` marker
  (`:drag_over` in stylesheets) meanwhile. The source gets `DragStart`
  and `DragEnd` (`Event#dropped?`). Escape cancels before dismissing
  an overlay. Losing focus or detaching the source also cancels the drag,
  even if its destination remains mounted.
* `Router#drag` is the `DragSession` in progress (payload, source,
  position and target), for hosts that draw a label by the pointer.
  `Router#cursor` shows `Hand` over a target and `Forbidden` elsewhere.
* `Router#drop_files(paths)` drops files from the OS on the `Droppable`
  under the pointer that accepts `DragPayload::FILES`; `UI::GLFWInput`
  calls it from GLFW's drop callback.

```crystal
tile << UI::Draggable.new(-> { UI::DragPayload.new("assets", [guid], name).as(UI::DragPayload?) })
folder << UI::Droppable.new(["assets", UI::DragPayload::FILES])
folder[UI::Interactive].state.on(:drop) { |event| event.defer { receive(event.payload) } }
```

## Run and validation

From the workspace root:

```sh
scripts/check-composition unit
scripts/check-composition example-ui
"${TMPDIR:-/tmp}/garnet-ui-menu"
GARNET_UI_SMOKE=1 "${TMPDIR:-/tmp}/garnet-ui-menu"
GARNET_UI_BENCHMARK_FRAMES=300 "${TMPDIR:-/tmp}/garnet-ui-menu"
```

The GLFW/OpenGL menu is resizable, has measured labels and buttons, hover/press
and focus transitions driven by `garnet-animation`, pointer handlers, and
keyboard activation. Smoke mode resizes, performs a pointer click and keyboard
activation, and asserts two actions across 16 presented frames. These smoke
actions drive the public router; native OS input injection is not claimed.
Benchmark mode uses an invisible window, reports frame-time percentiles after
five warmup frames, and emits geometry/scratch allocation counters every 60
frames. Its timing covers layout through renderer collection, including render,
presentation and swap. Use at least six frames and run it separately from smoke.
`GARNET_UI_CAPTURE=/tmp/menu.ppm` optionally records a GPU readback at frame 12.

The shared `gl`, `gles`, `metal`, `vulkan` composition modes verify the same UI
drawing, text, placement, clipping, retained output and input correspondence.
The native interactive example uses GLFW/GL; Metal/Vulkan host input examples
remain future adapters. The headless example verifies use without a font
provider. The original menu fixture covers panels, labels and buttons.
The sections below cover the current scroll, text editing, modal routing,
accessibility snapshots and widget APIs.

Validation: 219 workspace unit examples and 56 shared rendering examples on each
of GL/GLES, Metal and Vulkan pass (Vulkan validation enabled). Native menu smoke
and HiDPI GPU readback inspection pass. On the unlocked desktop, native pointer
activation, Tab/Enter activation and corner resizing were verified on-screen;
text rewrapped and the buttons moved into multiple flex rows. Earlier automation
attach failures no longer limit these specific input checks. This is not an
accessibility or non-GL input claim.

A reported lag led to geometry retention fixes. The final 300-frame menu
benchmark measured a 23.5 ms median in a default development build, with GPU
stream count constant at 567. See the [investigation](../docs/experiments/ui-menu-performance.md)
for matched baseline measurements, scope, cold-frame timing and remaining
transient-target allocation costs. The native linker may emit a duplicate
`-lc++` warning when multiple C++ adapters are linked together.

## Vertical scroll views

`Widgets.scroll_view(layout: ...)` creates a panel with a `Scroll` component.
The panel clips its children and translates their layout placement by the
current scroll offset. In a column, children measure at the available width
with room for all their wrapped lines, including text in nested panels.
Give overflowing children `shrink: 0_f32` when their intended height should
exceed the viewport. The extent comes from immediate
child layout boxes. `Frame#box` still reports layout coordinates, while
`Frame#scroll_limit` reports the maximum offset for that frame.

Tab and Shift+Tab scroll the focused control into view. Programmatic
focus through `focus_by_id`, `focus_entity` or `RequestFocus` does the
same. When a control with a stable `FocusId` is rebuilt, the router
reveals its new position. Nested views adjust from the inside out,
using layout boxes. A control taller than its viewport aligns at the
top. The next layout reflects the offsets. Scrolling away from a
focused control leaves it focused without pulling the view back.

Send `router.wheel(x, y, delta_y)` in logical coordinates. A positive delta
moves toward later items. Nested views consume the delta from the innermost
visible view outward. Layout clamps the offset again after resizing or
content changes. Publish the resulting frame after presentation to keep
rendered positions and pointer routing synchronized.

Build the GLFW example with `scripts/check-composition example-scroll` and
run `"${TMPDIR:-/tmp}/garnet-ui-scroll"`. Its GLFW wheel callback forwards
vertical input and its items respond to clicks. `GARNET_SCROLL_SMOKE=1`
exercises the router with a scripted wheel delta and two presented frames.

### Text entry

`Widgets.text_field` combines a single-line `TextField` and a focusable
interaction component. Its `TextBuffer` keeps cursor and selection offsets on
Unicode grapheme boundaries. It supports pointer selection, logical movement,
Home/End, deletion, select all, and bounded undo and redo. The router accepts
committed text and preedit updates from the host, and cancels composition on
focus loss. Clipboard adapters use `copy_text` and `cut_text` to write the
focused selection and can paste through `text_input`.

The [GLFW adapter](../ui-glfw) maps native pointer, wheel, key, focus
and committed-character callbacks into the same router.

### Touch, focus, and semantics

An adapter can call `router.touch(id, phase, x, y)` in logical coordinates.
The router tracks one primary touch and reports its ID on pointer events.
Cancel releases capture and prevents a click. Pass a
`Garnet::Input::PointerInfo` to `touch`, `move`, `down` or `up` for a
stylus; `UI::Plugin` forwards the one each input event carries. Every
pointer event then exposes `pointer` with `pressure` (0 to 1; a mouse
reads 1 while pressed), pen `tilt_x`/`tilt_y` in degrees, `pointer_type`
(mouse, pen, touch or eraser) and `in_range?`, so a canvas widget reads pen
pressure from its `PointerMove` listener. Directional focus uses the
presented layout through `router.navigate(direction)`. `frame.accessibility`
publishes the clipped bounds, roles, labels, values, and focus state for host
accessibility adapters.

To change traversal for an accessibility adapter, add `ReadingOrder.new(-1)`
to a widget or set `"reading_order": -1` in its document. This signed 32-bit
integer defaults to zero. Lower numbers come first among siblings. Ties
preserve snapshot order. Moving a group keeps its descendants together,
even when the group itself has no semantic role. This leaves drawing, hit
testing, Tab and directional focus unchanged.

For pointer automation, `frame.rich_link_point(entity, target)` looks for a
clickable point on the named link in the current rich caption. Pass the
returned frame coordinates to the router. It checks shaped runs and icons
after wrapping, truncation and clipping, and verifies the pointer target.
It returns `nil` when it cannot find an exposed point. It never scrolls or
fires the callback. Keep targets distinct when links represent different
actions.

Give an element `RequestFocus` to move keyboard focus to it from UI code
that has no router: the next `Router#present` of a frame where it is
visible and focusable focuses it and removes the marker.

### Modifiers, canvas keys and pre-layout hooks

`Router#modifiers` holds the keyboard modifiers currently down; `UI::Plugin`
and `UI::GLFWInput` keep it current. Every `Event` carries them as
`modifiers`, with `shift?`, `control?`, `alt?`, `super?` and `primary?` (the
platform command modifier, `UI.primary_modifier`: ⌘ on macOS, Ctrl
elsewhere), so a widget reads shift-click or Alt-drag from the event itself.
`WheelHandler.event { |wheel| ... }` receives a `Wheel` with the position,
deltas and the same modifier tests; the positional `WheelHandler.new` form
still works.

A focusable widget that takes keys but is not a text field (a node graph, a
timeline) includes `KeyInputHandler` and attaches `KeyInputHost`. While it,
or a non-text descendant, has focus, `Router#key(KeyStroke)` hands it each
press, repeat and release first, innermost handler first. Return `true` to
claim a key; unclaimed keys go on to Tab, arrows, Enter, Escape and then the
application (editor shortcuts, gameplay). `key_focused?` reports the role;
`editing_text?` and `captures_keyboard?` stay false, so typed text and IME
composition reach only real text inputs. A handler that edits text for a
moment (an inline search box) returns `true` from `accepts_text?` and then
receives `text_input` like a field. `copy_text`, `cut_text` and the new
`paste_text` reach its `copy_selection`, `cut_selection` and `paste_text`;
both host adapters route ⌘/Ctrl-C, -X and -V there when the handler did not
claim them. `TestDriver#press(key, modifiers)` drives the path in specs.

`BeforeLayout.new { ... }` runs during `Root#layout` before the node's
children are read, every frame, so a widget can rebuild semantic children
(an accessibility overlay that follows a canvas) itself instead of asking the
host to call a sync method. Keep the callback pull-based: compare revisions
and return early.

## Styling and retained components

Attach `UI::BoxStyle` to a panel, label, or control for solid and gradient
fills, theme colors, rounded corners, per-side borders, outlines and
shadows. Set `Style.clip` to use the same rounded boundary for drawing
and pointer routing. Border decoration is paint. Use the layout border
and padding fields to reserve content space. A single border on a
square box follows the diagonal joins with its neighboring sides,
including when those sides are transparent.

```crystal
alias U = Garnet::UI
alias L = Garnet::Layout

panel = U::Widgets.panel(U::Style.new(layout: L::Style.new(padding: 12_f32), clip: true))
panel << U::BoxStyle.new(fill: :surface, radius: 10_f32, border: U::Border.new(1_f32, :edge))
theme = U::Theme.new({:surface => Garnet::Color.new(0.08_f32, 0.10_f32, 0.14_f32, 1_f32),
                      :edge => Garnet::Color.new(0.2_f32, 0.24_f32, 0.3_f32, 1_f32)})
ui = U::Root.new(panel, theme: theme)
```

Replace `ui.theme` to retint token-driven paint on the next layout.
`Foreground` supplies a label color token, and `Icon` fits an authored
vector path into its box. `Components.mount` builds a retained entity
once and gives it a `Scope` for timers and cleanup callbacks;
`Components.unmount` despawns it and closes the scope. Typed `Context`
keys share values through component scopes. Scopes close when the owning
UI root observes detachment or closes. `Show` and `ListOf` (below) mount
and unmount subtrees this way.

`Bounds` publishes transformed, clipped bounds after layout.
`Frame#find` matches visible semantic roles, labels and test IDs.
`Widgets.popover` creates a root-level anchored overlay, with optional
modal focus. The overlay follows the current solved geometry and flips
above its anchor if it would overflow below. The shared router supports
checkboxes, switches, radio groups, sliders, tabs and collapsibles; each
keeps its state in a value component (below). Use `corners: {tl, tr, br, bl}` for
individual corner radii.

## Stylesheets

How elements look comes from stylesheets, which work like CSS but act on
components. An element says what it is with **marker components**, like
`Tooltip` or a game's own `Button` and `Danger`. **State components** such as
`Hovered`, `Pressed`, `Focused`, `Disabled`, `Current`, `Changed` and
`Badged` say what is happening to it. A rule adds the components it lists
to every matching element that lacks them:

```crystal
sheet = U.stylesheet do
  rule ".Button" { |style| style.box(fill: GREY, radius: 4).foreground(WHITE).spacing(padding: 6) }
  rule(".Button:hovered", &.box(fill: BLUE, radius: 4))
  rule(".Button.Danger", &.foreground(RED))
  rule("#save", &.spacing(padding: 10))
  rule(":changed", &.glow(ORANGE, width: 2, tint: 0.2, fades_with: U::Changed.name))
end
root << U::Styles.new(U::StyleSheet.standard + sheet)
```

**Selectors** are `Garnet::Selector`s from the ECS. `U.selector("#name.Component:state")`
builds one at compile time:
- `#name` matches a `Garnet::Name`.
- `.Name` is a component type, resolved where the macro is used, so a typo
  is a compile error.
- `:state` is one of the UI states: `:hovered`, `:pressed`, `:focused`,
  `:disabled`, `:current`, `:changed` and `:badged`.

`U.stylesheet` lets `rule` take those strings, and `StyleSheet#rule` takes
any `Garnet::Selector`.

**What a rule adds.** Each builder call adds one component: `box`
(`BoxStyle`), `foreground`, `spacing` (padding, gap and size over the
`Style` layout), `glow` and `dot` (decorations drawn over the element), or
`add` for any component. Values are plain values, with no theme lookups. A
theme is just a stylesheet: `StyleSheet.standard(theme)`, `.dark` and
`.light`.

**Scope.** Put a sheet on an entity with `Styles`. It applies to that
entity and its descendants. Sheets nest, with the inner one winning, and
`isolated: true` stops outer sheets from applying.

**Precedence.** The innermost sheet wins, then the most specific rule
(names count most), then the later rule. A component set by hand is never
touched: `ui.styles` only adds missing components, and replaces or removes
the ones it added itself (recorded in `Styled`).

**Cost.** Each `Styles` scope is followed by a `Garnet::SelectorTracker`,
whose hooks note only changes to the component types its rules mention.
Each frame restyles just the elements whose matches changed: one that
gained or lost a marker or state, moved, or came under or left a sheet.
When nothing like that happened, it does no work.

**The built-in widgets** carry markers (`Popover`, `MenuItem`, `Tooltip`,
`Toast`, `Dialog`, `Tab`, `UnderlinedTab`, `DockRegion`, `Pill`, `KeyCap`,
`Avatar`, `Progress` and others), and dock tabs set `Current` and
`DropTarget`. `StyleSheet.standard` gives them their look. `UI::Plugin`
applies it unless the tree has its own `Styles`.

## Systems

The UI's per-frame work is done by ECS systems that `UI::Systems`
installs in `PrepareRender`, before layout:

| System | Does |
|---|---|
| `ui.states` | sets `Hovered`, `Pressed`, `Focused` and `Disabled` from interaction |
| `ui.bindings` | syncs every `Bind` (see below) |
| `ui.attention` | sets `Changed` (with an expiry) and `Badged` from the last layout |
| `ui.styles` | applies stylesheets |

`UI::Plugin` installs them along with layout. A host that lays out a
`Root` itself installs `UI::Systems.new(root)` on the tree's world and
calls `world.frame(seconds)` before `root.layout`. `Changed` is removed by
`Garnet::Expiry` (`garnet-ecs/gameplay`), so it shares the world's clocks.

## Building UI

`UI.build` spawns elements as Crystal code runs. Each call creates an entity
with its components at once and attaches it under the element being built;
a block builds that element's children, so nesting follows the hierarchy.
Nothing is deferred and there is no tree to diff: the calls return the
entities themselves.

```crystal
UI.build(panel, family, text_size: 15) do |gui|
  gui.row(gap: 8, padding: 12, align: :center) do
    gui.label("Volume", foreground: :muted)
    gui.slider(bind: UI.field(player, Settings, volume))   # Amount <-> Settings#volume
    gui.checkbox("Music", bind: UI.field(player, Settings, music?))
    gui.spacer
    gui.button("Reset", Danger.new, box: UI::BoxStyle.new(fill: :accent)) do |event|
      event.defer { player << Settings.new }
    end
  end
  gui.label(revision: -> { game.revision }) { "Score #{game.score}" }
  gui.list_of(-> { bag.items }, key: ->(item : Item) { item.id }, revision: -> { bag.revision }, gap: 4) do |item, inner|
    item_row(inner, item)                                  # a template
  end
  gui.show(-> { selection.any? }) { |inner| details(inner) }
end
```

The builder is conventionally named `gui`: ameba's `Naming/BlockParameterName`
wants block parameters of three letters or more, so `gui` passes with the
default configuration where `ui` would need an exception in every shard.

Templates are plain methods that take the builder and return what they built:

```crystal
def item_row(gui : UI::Builder, item : UI::ListItem(Item)) : Garnet::Entity
  gui.row(gap: 4, test_id: "item-#{item.value.id}") do
    gui.label { item.value.name }
  end
end
```

Every element method takes the same options:

* layout keywords (`width`, `height`, `grow`, `shrink`, `basis`, `gap`,
  `padding`, `margin`, `direction`, `align`, `justify`, `wrap`, …, as
  `Layout::Style.new` takes them; `align: :center` works) build the
  element's layout, keeping the rest of its `Style`;
* `style:` replaces the whole `Style`; `box:` adds a `BoxStyle`,
  `foreground:` a `Foreground`, `name:` a `Garnet::Name`, `test_id:` a
  test id on its `Semantics`, and `bind:` a `Bind` (beside any the widget has);
* other components go positionally (`ui.button("Delete", Danger.new)`).

`panel`, `row`, `column`, `scroll`, `spacer`, `label` (static, or computed
from a block), `button`, `checkbox`, `switch`, `slider` (with a
`Target` to bind their value component both ways), `text_field`,
`list_of` (`ListOf`) and `show` (`Show`) cover the common elements; `add`
attaches any other widget, such as one from `Widgets`, with the same
options, and `apply` sets options on an element without attaching it.
`on(entity, :click) { ... }` adds a listener. `UI.build(family) { |gui| ... }`
builds one detached element (a dock panel, a split pane side, a `Root`),
and `list_of` and `show` templates build exactly one element each.
[Field Pack](examples/field_pack/view.cr) and the gallery are built this way.

## Reactivity: entities, components and bindings

The UI has no signals, observers or virtual tree. The entity hierarchy *is*
the UI tree, and everything reactive is pulled: each frame, code looks at
what it depends on and skips the work when a revision says nothing changed.

**Characteristics and local state are components.** A widget's state lives
in a value component on its entity, which the widget's handlers write and
layout and drawing read:

| Component | Holds | Used by |
|---|---|---|
| `Checked` | on/off | checkbox, switch, toggle and radio items |
| `Amount` | a number | slider, number input, progress, split pane ratio |
| `Choice` | selected index or nil | tabs, radio group, select, accordion |
| `SelectedId` | selected id or nil | tree |
| `Shown` | visible or `display: none` | dialogs, popovers, menus, tab pages |
| `LabelText` | the text a label shows | labels |
| `Collapsed` | marker | content a split pane shows as a rail |

Read them like any component (`dialog[UI::Shown].shown?`) and write them to
drive the widget (`dialog << UI::Shown.new(true)`).

**Bindings are components too.** A `Bind` holds an element's bindings, and
`ui.bindings` syncs every `Bind` in the world early in the frame (layout
syncs again just before reading the element, which costs one revision
comparison when nothing changed). A binding connects a value component to a
`Target(T)`: something with a `revision` (nil when unknown), a `read` and,
if writable, a `write`.

```crystal
# Two-way: a slider edits `Settings#volume` on another entity, and changes
# made by the game show in the slider.
slider = UI::Widgets.slider
slider << UI::Bind.value(UI::Amount, UI.field(player, Settings, volume))

# One-way: text computed from game state, recomputed only when the revision moves.
score = UI::Widgets.label(family, revision: -> { game.revision }) { "Score #{game.score}" }

# Restyle an element whenever a value changes.
row << UI::Bind.apply(-> { selection.includes?(id) }) do |node, selected|
  node << UI::BoxStyle.new(fill: selected ? :primary : nil)
end
```

`UI.field(entity, Component, field)` builds a type-safe `FieldTarget` from a
field name: it reads the getter, writes `copy_with(field: value)`, and takes
its revision from the World (`World#revision?`), so an unchanged component
costs one lookup and no read. Use `UI.field(entity, Component, music?)` for a
`getter?` field. `ComputedTarget` wraps a closure (cached by an optional
revision) and `ProcTarget` wraps external state. A two-way sync
(`ValueSync`) follows three rules:

* the target's revision moved: its value is copied into the component;
* the component changed (the user edited the widget): its value is written
  to the target, and the target's new revision counts as seen so it does not
  bounce back;
* both changed since the last sync: **the user's edit wins**.

A read-only target always wins over an edit. When neither side changed a
sync compares two numbers and reads nothing.

To bind to a value in another World, such as a property of a
`Garnet::SceneData::AssetDocument` whose document revision says when it
changed, subclass `Target(T)`; the binding rules are the same.

**Structure follows data the same way.** `ListOf` keeps an element's
children in step with a collection by key: a new key spawns a child from the
template, a removed key despawns its child (closing its scope), and a new
order moves children. Children of keys that stay keep their entity, state
and handlers; their `ListItem` takes the new value and increments its
revision, so bindings inside the row update in place.

```crystal
inventory << UI::ListOf.new(-> { bag.items }, key: ->(item : Item) { item.id },
  revision: -> { bag.revision }) do |item, _scope|
  UI::Widgets.label(family, revision: -> { item.revision }) { item.value.name }
end
```

`Show` spawns its template's subtree while a condition holds and despawns it
when it turns false, so a hidden branch costs nothing. To keep a hidden
subtree and its state, give it `Shown` instead. Both reconcile during layout
before the element's children are read, and both read their source only when
its revision moves (or every layout, comparing values, without one).

`ValueBinding(T)` remains for controls whose value is shown through a
custom *show* procedure and that defer updates while being edited; it goes
in a `Bind` like any other binding.

**Attention** marks what has changed since the user last saw it. Give an
element a `Garnet::Name`, which works like an HTML id. Its fingerprint comes
from its first `Bind` binding's value or from a `Fingerprint` (`Fingerprint.of(name)`).
`Root#attention` remembers each id's fingerprint from when it was last
visible (on screen, not clipped or scrolled away). When a visible element's
fingerprint has changed, `ui.attention` gives it `Changed` for
`attention.duration`. That covers a value changing in view and one that
changed while hidden, in another mode, or not built yet. An element seen
for the first time has nothing to compare with, so it isn't marked.

A `Badge` gives its element `Badged` while the badge's fingerprint differs
from its value when the element it watches was last visible.
`DockLayout#badge(:console) { errors.size.to_u64 }` badges a dock tab until
its panel is shown.

What `Changed` and `Badged` look like is up to the stylesheet. The
standard one draws a fading `:ring` glow and a `:primary` dot.

## Retained runtime and widgets

Call `ui.advance(delta)` before layout to drive scope-owned timers and
transitions. `scope.after` and `scope.interval` return timers that stop on
`close` (`cancel` remains as a deprecated alias); `closed?` reports it.
`Transitions.box` and `Transitions.icon` animate paint from a `Target`
toward each new value using Garnet's animation shard. `Theme.dark` and
`Theme.light` provide the default tokens. Use `with_colors` to override
them and `StyleVariants` to share named box styles.

`Widgets.portal` mounts an overlay at the UI root. Anchored popovers can
choose a side and alignment, flip across the anchor near an edge, and
dismiss on outside press or Escape. Dialogs trap and restore focus, and
can dim the surrounding view. The framework also includes tooltips,
dropdown and context menus, toasts, and a searchable command palette.

Use `number_input`, `select`, `toggle_group`, `accordion` and `tree` for
common forms and navigation. `virtual_list` recycles fixed-height row
slots and gives each slot a readable index for binding its content. Given a
count source (`virtual_list(-> { rows.size }, 24_f32)`, or
`gui.virtual_list` in a build), it reads the count before every layout, fills
its container and adds slots when it grows taller, so a tree or log of any
length keeps only its visible rows as entities.
`data_table` uses this list and sorts from its column headers. For a small
table inside an existing scroll view, omit `height:` so the rows grow to
fit wrapped cells. `TableColumn(T).rich(heading) { |row| row.label }` takes
a `RichLabel` for the heading and each cell. Sorting uses their plain text
unless you supply a comparator. Pass `on_link: ->(target : String) { ... }`
to `data_table` to handle links in rich cells and headers. Clicking a link
within a header follows the link. Clicking elsewhere on the header sorts.

For narrow columns, `label.with_word_breaks` or `RichLabel.new(...,
wrap_long_words: true)` allows grapheme wrapping when word wrapping alone
would clip text. The default keeps long words intact.

`split_pane` provides pointer and keyboard resizing. Nested splits size
their percentage shares against the space remaining after outer sidebars
open, close or resize. `DockLayout` groups
panels into draggable tabs, keeps content mounted across moves, and exposes
a layout snapshot for game or tool code to store and restore. Each panel
can set drag, drop, stacking, and per-axis resize policies.
Compare `DockLayout#layout_signature` between frames to detect changes to
groups, active tabs, collapsed panels and split sizes. Store the snapshot
for restoration. The signature is only for comparisons in the same process.

Use `CursorHint` to supply hover and drag cursors. Window hosts can read
`router.cursor`, and `GLFWInput#present` applies the hint automatically.
Provide `Router.new(on_error: handler)` to receive event callback failures
and continue routing input.

UI state errors raise `Garnet::UI::Error` (a `Garnet::Error`): reentrant
advancement or dispatch, or an `Event` method after its dispatch ended. Using a
closed `Root`, `Router`, `Interaction` or component scope raises its subclass
`UI::ClosedError`. `Root`, `Router`, `TestDriver`, `IOSBridge` and `GLFWInput`
all answer `closed?`. Invalid arguments, including `TextInputError`, still raise
`ArgumentError`.

For headless interaction tests, require `garnet-ui/testing`. `TestDriver`
presents real layout frames and can click by role, label or test ID, route
keys and committed text, and advance the same timer clock as a host.

To replay a slider gesture on another layout, use the presented
frame's `pointer_target(x, y)` to identify the initial receiver. Save
each `slider_position(entity, x, y)` against that slider, including
captured moves beyond the track. The first fraction runs from minimum
(0) to maximum (1) in either writing direction. The second runs from
top to bottom. Both can extend outside that range. On replay, resolve
the widget again and call `slider_point(entity, *position)` on the current
frame to account for padding, transforms and writing direction.
Check `pointer_target` there before pressing, since another widget may
cover it. A captured move can cross a different widget. The endpoint at
the right edge of an unpadded slider lies outside its half-open hit area.
Missing, stale or unusable slider tracks return `nil`.

Build the desktop gallery with `scripts/check-composition example-gallery`
and run `"${TMPDIR:-/tmp}/garnet-ui-gallery"`. Set
`GARNET_UI_GALLERY_SMOKE=1` to render three frames in a hidden window and
exit.

[Field Pack](examples/field_pack/README.md) exercises a virtualized game
inventory, a settings modal, text editing, and UI-first key dispatch. Its
desktop smoke reports frame timings while filtering, scrolling, and resizing.

## UI plugin

`require "garnet-ui/plugin"` runs a UI tree inside a `Garnet::World`:

```crystal
world.add_plugin(Garnet::UI::Plugin.new(menu_root))
```

It installs `UI::Root` and `UI::Router` as resources and, in
`PrepareRender` (system `ui.layout`), advances retained scopes, lays the tree
out to `Scene::Screen` (logical units, snapped to `screen.scale`), presents
the frame to the router and submits its drawing to `Scene::RenderQueue` at
`RenderQueue::UI`. The router's cursor goes to `Input::Devices#cursor`.

Input comes from `Input::Devices` (the plugin requires `Input::Plugin`) and the
UI claims first: presses over UI regions or with a dismissible overlay open,
wheel distance consumed by scroll views, focus/activation/escape/navigation
keys that change something, text editing keys and typed text while a field is
focused, touches that begin on UI, and gamepad navigation edges. Everything
else, including Enter or Escape when the UI has nothing to do with them,
reaches gameplay actions. Arrow keys only navigate once a control has focus
(after Tab, a click or gamepad navigation) or a modal is open, so gameplay can
use them alongside on-screen buttons; pass `navigation: :always` for
menu-only screens, and `navigation: :none` when the game steers with the arrow
keys or D-pad and only needs clickable buttons (Tab and the pointer still move
focus). Tab is only claimed when there is something to focus.

For a full-screen menu set `plugin.exclusive_input = true` on entry and
clear it after replacing the menu tree. The router still receives events,
but unused key presses, text, scroll, new touches and mouse presses are
claimed. Controller buttons, sticks and triggers must return to rest
independently before gameplay sees them again. Pointer motion and releases
for earlier gameplay presses remain available. Pause gameplay systems
separately when the simulation should stop.

For diagnostics, call `router.directional_focus_map` after presenting a frame.
`entry` is the current visible focus or the first eligible control. Each
`routes[entity]` maps D-pad directions to visible destination entities in the
active modal scope. A direction used by a widget, such as Right on a slider,
has no outgoing edge. An unavailable explicit target falls back to the same
spatial search as `navigate`. Inspecting the map never sends input or scrolls.
`unreachable` contains controls with no route from the entry on that frame.
If a reachable virtual row has a reveal callback, the result is conservatively
empty. Building all routes can take quadratic time in the visible controls.
Keep this out of the regular input loop.

An open `Modal` (such as `Widgets.dialog`) claims its navigation, activation
and escape keys (Tab, arrows unless `navigation: :none`, Enter, Space, Escape
and Menu) even when they do nothing, so they never reach the game behind it.
Every other key still reaches gameplay actions, so a dialog can be answered
with E or 1 and 2 bound as actions. A focused text field claims every key.

Click handlers reach the world through `event.world`, which `UI::Plugin` sets
on the router:

```crystal
restart[UI::Interactive].state.on(:click) { |event| event.world.emit(Restart.new) }
restart[UI::Interactive].state.on_click_emit(Restart.new)   # the same
pulse[UI::Interactive].state.on_click_press(:pulse)         # Input::Actions#press
```

`on_click_press` lets an on-screen button drive the same gameplay action as
its key. Pass `layer:` to draw elsewhere in the queue and `line_height:` to
scale wheel lines.

`UI::Label.new(text, family, 14)` and `Layout::Style.new(width: 140,
padding: 8)` take any number; a number for a length means points.

## Declarative UI, Themes, Rich Text, Incremental Layout & World-Space UI

- **Incremental Yoga layout:** `UI::Root` retains a `Layout::Tree(Entity)` across frames, updating only dirty styles/children/measurements and skipping Yoga layout on unchanged frames (`Root#layout_stats`).
- **Rich text:** `UI::RichLabel`, `UI::RichCaption`, and `UI::Widgets.rich_text` lay out attributed multi-span markup (`<b>`, `<i>`, `<u>`, `<s>`, `<color=#hex>`, `<size=N>`, `<link=target>`, `<icon=name/>`) with clickable link callbacks.
- **Declarative `.theme.json` & `.ui.json`:** `UI::ThemeAsset` (`garnet-theme-v1`) defines design tokens (`colors`, `spacing`, `radii`, `typography`), and `UI::Declarative::Document` (`garnet-ui-v1`) instantiates retained widget trees with value bindings (`MountContext#values`, a `Target(String)` per `"bind"` key), localization keys, theme tokens, and action handlers (registered with `Content::Importer` as `"theme"` and `"ui"`).
- **World-space UI:** `UI::WorldUI3D` renders a `UI` tree onto a 3D quad (`to_draw3d`) and raycasts 3D world rays into UI layout coordinates (`raycast`, `pointer_move`, `pointer_click`).

### Authoring retained screens

Use `UI::Declarative::Catalog::ENTRIES` for the palette and inspector. Each
entry declares a group, editable fields and whether the widget takes children.
Register a project control in the shared game/editor startup code with
`Catalog.register("dial", ["ticks"]) { |spec, ctx| ... }`. The block builds
an entity from `spec.attributes` and `ctx`. The document attaches the name,
children and accessibility metadata. Use `x-` for private style extensions.
Unrecognized style keys fail validation.

Use `properties:` for project-specific fields with typed defaults. The
same declaration supplies validation, text conversion and JSON Schema
metadata. Keep shared attributes like `text` and `action` in the existing
field list. A key can appear only once.

```crystal
alias Property = Garnet::UI::Declarative::WidgetProperty
Garnet::UI::Declarative::Catalog.register("charge", properties: [
  Property.number("fraction", 0.75, minimum: 0, maximum: 1, label: "Fill"),
  Property.text("caption", "Energy"),
]) do |spec, _|
  Garnet::UI::Widgets.progress(spec.number("fraction"), label: spec.attributes["caption"].as_s)
end
```

`number` accepts finite numeric values representable as Float32.
`integer` accepts Int32 values. Both support inclusive bounds.
`boolean`, `text` and `choice` accept JSON booleans, strings and one
of the declared strings respectively. Read the ordered definitions with
`Catalog.lookup("charge").properties`. Each property exposes its `key`,
`label`, `kind`, `default`, `schema` and `parse(text)`.

The loader fills omitted values after resolving component overrides and
leaves the source JSON unchanged. Explicit nulls, wrong types and invalid
values raise an error naming the widget and property before mounting.
See [the radial meter example](examples/radial_meter.cr) for a segmented
control using all five property types. Call `RadialMeter.register` once
in each process that reads the screen, then try this node.

```json
{"id":"mana","type":"radial_meter","caption":"Mana","fraction":0.625,
 "segments":12,"style":{"width":96,"height":96,"foreground":"primary"}}
```

### Layout for translated screens

Pass the player's locale to `MountContext` when mounting a document.
The selected locale sets the writing direction even when the translation
for a particular label comes from a fallback catalog.

```crystal
context = Garnet::UI::Declarative::MountContext.new(family, messages: messages, locale: "ar-EG")
screen, scope = document.instantiate(context)
```

Use `writing_direction: :ltr` or `:rtl` on the context to override detection.
If both locale and direction are omitted, the document inherits its host's
direction. Message lookup still defaults to English. For imperative UI, use
`root.layout(width, height, writing_direction: UI.writing_direction(tag))`.
Changing that argument relays out the tree. Remount to change translations.

In JSON, `style.writing_direction` accepts `"ltr"`, `"rtl"` or `"inherit"`.
An explicit style wins over the mount context, so a playback timeline can
remain left-to-right inside a right-to-left screen. Flex `direction` still
chooses the row or column axis. Numeric `padding_start`, `padding_end`,
`margin_start` and `margin_end` follow the writing direction and override
the corresponding left and right edges. `UI::Box` exposes the resolved
`writing_direction` and `insets` for custom controls.

Rows, selection indicators, progress bars, slider input, grid navigation
and popup alignment follow the layout. Document order, absolute coordinates
and artwork stay unchanged. The text engine determines paragraph direction
from the text, independently of the layout.

The direction index uses [Unicode CLDR 49](https://github.com/unicode-org/cldr/tree/release-49/common)
script metadata and likely subtags. An explicit script takes priority over
region and language defaults. Unknown languages without a recognized script
use left-to-right. The lookup accepts hyphenated and underscore-separated
tags and skips extensions. To regenerate from that release, run
`python3 scripts/generate_writing_directions.py /path/to/cldr/common > src/garnet-ui/locale_scripts.cr`.
The [Unicode license](LICENSE-UNICODE) covers the generated data.

The v1 document supports checkbox, switch, slider, text_field, radio_group,
select, tabs, image, shape, list and stack alongside the original layout and text
controls. The [designer specs](spec/designer_spec.cr) exercise each control.

```json
{
  "schema": "garnet-ui-v1",
  "styles": {"line": {"height": 32, "padding": 4}},
  "root": {
    "id": "audio", "type": "column",
    "children": [
      {"id": "music", "type": "switch", "class": "line", "text": "Music",
       "bind": "music", "initial_focus": true, "focus": {"down": "gain"}},
      {"id": "gain", "type": "slider", "class": "line", "bind": "volume",
       "bind_enabled": "music", "accessible_name": "Volume"},
      {"id": "meter", "type": "progress", "bind": "volume", "style": {"height": 8}}
    ]
  }
}
```

- Supply `Target(String)` entries in `MountContext#values` and typed targets
  in `context.model`. Use `flags` for booleans, `numbers` for Float32,
  `choices` for nullable Int32 indices and `lists` for string arrays.
  Writable targets receive control edits. Captions accept numbers through
  the `{}` placeholder in `format`. A progress bar divides by its positive
  `divisor` before clamping. Use `bind_divisor` to read a changing maximum
  from another numeric target. A nonpositive maximum empties the gauge.
  Set `style.foreground` to tint the fill. For a low-value warning, set
  `warning_below_percent` to a number from 0 to 100. Below that percentage
  the bar uses `warning_color`, a theme token or hex color that defaults to
  `destructive`. At or above the threshold it uses the original fill.
  Omit the threshold to disable the warning. The comparison uses the
  displayed fraction, including changes to a bound maximum.
  [The health example](examples/health.ui.json) binds a slider, a caption
  formatted with `{:.0f}` and a progress bar to one writable `hp` number.
  Keep the number visible so the player can also read health without color.
- A list recycles string rows of `row_height`
  and sends the action suffixed with a colon and the current zero-based index.
  Use `Model.new(strict: true)` and populate `commands` to reject unresolved
  bindings and commands on mount. Unbound v1 sample text remains supported.
- A `stack` shows the direct child named by `start` or the first page. Use a
  button's `navigate` for a page ID or `back`. Set `modal` on a confirmation
  page to keep the previous page visible and trap input. Escape goes back.
  Navigation restores the opening control. Nested modal pushes are rejected.
- Put reusable definitions in `components`, keyed by name. Each has a `root`
  and optional `variants` mapping variant names to per-node changes. An
  `instance` references a `component` and may choose a `variant`, supply sparse
  `overrides` keyed by local ID and replace container children through `slots`.
  Child IDs use the instance prefix and a slash. Test IDs use a dot.
  Cycles, duplicate IDs and oversized expansions are rejected.
- `class` selects a document style. Inline style overrides the class.
  `Document.from_json(source, size_class: "phone")` applies each node's
  `sizes.phone` style last. Recreate the document when the size class changes.
  Layout includes wrap, absolute x/y, min/max dimensions, basis and per-edge
  padding and margins. Each border edge accepts a width and color object.
  With `absolute: true`, signed x/y insets start at the left and top.
  Set `pin_right: true` or `pin_bottom: true` to measure inward from the
  corresponding physical edge instead, even in right-to-left layouts.
  These booleans can also be overridden in a size class.
- Set `states` to paint overrides keyed by hover, pressed, focus, selected
  or disabled. A positive `transition_ms` interpolates box paint on the
  retained clock. Pass `reduced_motion: true` for immediate changes.
  On a button, row, column, panel or scroll view, `bind_selected` reads a
  boolean that drives the selected paint without changing keyboard focus.
- Images resolve `source` through `context.textures`. An optional string
  `bind` picks another texture key at runtime. An unrecognized value
  displays the authored source. Use `mask` for a diamond, circle, triangle
  or rectangle with the style's border and background. Use a `shape` node
  for the same geometry without an image. Its `shape` defaults to rectangle
  and `gradient_end` adds a horizontal fade to a second token or color.
- An optional `crop` selects a rectangle in whole source pixels, relative
  to the top-left of the upright texture region. The rectangle must have
  positive width and height and fit inside that region. The same crop
  applies to masked portraits and to every bound replacement. A replacement
  that cannot fit the crop or borders falls back to the authored source.
- For rectangular images without masks, `slice` accepts a uniform inset
  or separate nonnegative insets for each edge. Missing edges default
  to zero. The borders must fit inside the cropped area. For example,
  this panel stretches the interior while keeping its 6 pixel left and
  10 pixel right borders fixed.

  ```json
  {
    "type": "image", "id": "frame", "source": "menu_atlas",
    "crop": {"x": 16, "y": 8, "width": 64, "height": 48},
    "slice": {"left": 6, "top": 5, "right": 10, "bottom": 8},
    "style": {"width": 240, "height": 120}
  }
  ```

  The content importer reports image and
  theme dependencies. Use `role`, `accessible_name`, `tooltip` and `test_id`
  to expose controls to players and automation.

### Widget motion

A node's optional `motion` plays curves on the UI root's clock. This example
slides a panel into place and fades it in. Key times are seconds.

```json
{
  "id": "settings", "type": "panel",
  "motion": {
    "trigger": "enter",
    "tracks": {
      "y": [{"time": 0, "value": 16}, {"time": 0.24, "value": 0}],
      "opacity": [{"time": 0, "value": 0}, {"time": 0.18, "value": 1}]
    }
  }
}
```

- `x` and `y` offset the layout position. `rotation` is clockwise in
  degrees. `scale_x` and `scale_y` scale around the center. Hit testing
  and accessible bounds follow the transform. Siblings keep their layout.
  `opacity` composites the entire subtree as one layer. Motion uses the
  generated affine component and the layer component for opacity.
- `width`, `height`, `padding` and `gap` use nonnegative logical points.
  These tracks override spacing before the layout solver runs, so siblings,
  clipping and hit regions follow the result. Explicit edge padding and
  flex constraints still apply. Muting restores the authored sizing rule,
  including percentages. Prefer `x` and `y` when only the artwork should move.
- `fill` blends the current solid background toward the motion object's
  `fill_color` (a theme color name or a hex string, default `accent`).
  At 0 the live style remains visible. At 1 the target color replaces it.
  A missing background fades in from transparent. Gradients switch at the
  midpoint. This track leaves the widget's label and children alone.
- Tracks use `Animation::CurveKey`, including constant, linear and weighted
  Bezier interpolation. Short tracks hold their last key. Use at least one
  key after zero. Times must be unique per track and between 0 and 3600.
- `enter` restarts when a page is shown. On interactive controls, `hover`,
  `focus` and `press` reverse from the current time when the state ends.
  `selected` follows Checked. Use `flag` with a node-level `bind_motion`
  naming a boolean model field. Reduced motion snaps to the target.
- For `manual`, call `node[Garnet::UI::Motion].player.play`, optionally
  with `reverse: true`. Use `seek(seconds)` to pause at an exact time and
  `resume_trigger` to return control to the authored trigger. Call
  `root.advance(delta)` before layout in a custom host.

Try [the route drawer](examples/route.ui.json) in Workshop. The checkbox
drives the same `expanded` flag on two widgets. Toggle it midway through
opening to reverse the drawer's height and fill along with the detail
panel's fade and slide. For a player, supply a writable boolean target
under `ctx.model.flags["expanded"]`.

### Virtual collections

Use a `collection` for records with stable IDs. Its children form one cell.
A cell can contain a reusable component instance. A plain `list` still
accepts strings and reports an index. A collection reports the item ID.

```crystal
alias D = Garnet::UI::Declarative
samples = [D::Item.new("rope", {"name" => "Rope", "quantity" => "2"})]
cargo = D::CollectionSchema.new({"name" => "text", "quantity" => "number"}, samples)
D::ModelSchema.register("boat", {"query" => "text"}, ["Equip"], collections: {"cargo" => cargo})
```

At runtime, set `context.model.collections["cargo"] = cargo.create(items)`,
supply the text target for `query`, and include `Equip` in the model's
commands. Pass `on_item` to the mount context to receive the command and
item ID as separate strings. Otherwise `on_action` receives
`command:item-id`. Set `test_id` on the collection to prefix each cell's
stable test ID, or use its widget ID as the default prefix.
For example, a button with test ID `use` in cell `hold.pearl` becomes
`hold.pearl.use`. Its command receives the same item ID as the cell.
Item fields are read-only. Use commands to update game data and replace
the snapshot. Keep popups, tooltips and nested collections outside the
recycled cell, for example on an adjacent details panel.

```json
{
  "id": "hold", "type": "collection", "bind": "cargo",
  "bind_filter": "query", "action": "Equip", "columns": 2,
  "row_height": 52, "sort_by": "quantity", "descending": true,
  "style": {"height": 260},
  "children": [
    {"type": "label", "id": "title", "bind": "item.name"},
    {"type": "label", "id": "count", "bind": "item.quantity", "format": "Qty {:.0f}"}
  ]
}
```

- Records use the same string representation as preview samples and
  validate text, number, boolean and texture fields. The runtime exposes
  typed targets under `item.`, plus `item.id` and `item.selected`.
- Call `replace` with a new array after editing data. Replacement checks
  all records before updating the view. Mutating the array in place would
  bypass validation and revision tracking. Filtering and sorting preserve
  selection. Removing the selected ID clears it.
- Supply an optional height in points as the third argument to `Item.new`.
  Each grid row uses its tallest cell. Use one to sixteen columns.
  For a responsive grid, set `min_cell_width` in layout points. The grid
  fits as many equal columns as the inner viewport allows, with at least
  one column. In this mode `columns` limits the count (default 16).
  For example, `"min_cell_width": 100, "columns": 4` gives three columns
  at 300 points and four at 600. Resizing keeps the first visible item
  in the top row when the remaining content can fill the viewport.
  Omit `min_cell_width` for fixed columns (default one).
  Directional navigation scrolls to the requested item.
- Set `draggable` on a collection and `drop_collection` to its binding
  name on a button with an action. A drop sends that action with the
  dragged item ID. A regular button press uses the usual action handler.
- Set the collection's `state` to `:loading` or `:error` while waiting for
  data. Replacement sets it back to `:ready`. Use `loading_text`,
  `error_text` and `empty_text` to customize the messages.

### Shared screen models

Register a model in a source file required by **both** the project editor
and game. Choose it in Workshop's Bindings section or add
`"model": "rpg.party"` to the screen root document.

```crystal
Garnet::UI::Declarative::ModelSchema.register(
  "rpg.party",
  {"name" => "text", "hp" => "number", "active" => "boolean"},
  ["Heal"],
  scenarios: {"Injured" => {"name" => "Nerea", "hp" => "9", "active" => "true"}})
```

The declaration supplies names and types. Continue supplying actual targets
and commands through the mount context. Both `text` and `texture` use
string targets, while `boolean`, `number`, `choice` and `list` use the
corresponding typed model targets. In sample data, use zero-based indices
for choices, asset IDs for textures and a pipe between list items.
Scenarios are sparse preview values. They never initialize game state.

`Document#binding_issues` returns all widget ID and message pairs after
expanding components, variants and slots. Pass a mount context to check
the actual targets too. A screen with a named model enforces these checks
before creating widgets, even when the legacy strict flag is off.
Screens without a model retain their existing behavior.

### Typed game commands

Declare the routing key and scalar arguments in shared startup code. Bind
the actual handler on each game model, before mounting the screen.

```crystal
alias D = Garnet::UI::Declarative
buy = D::CommandDefinition.new("Shop.buy", [
  D::WidgetProperty.integer("quantity", 1, minimum: 1, maximum: 5),
  D::WidgetProperty.boolean("gift", false),
])
D::ModelSchema.register("shop", {} of String => String, definitions: {"Buy" => buy})

model = D::Model.new
model.handle("Shop.buy") do |event|
  shop.buy(event.arguments["quantity"].as_i, event.arguments["gift"].as_bool)
end
```

Use `"model": "shop"` on the document and pass `model:` to the mount context.
A button with `"action": "Buy", "arguments": {"quantity": 3}` sends three
items with the default gift flag. Each activation supplies a fresh argument
map, the action, destination, source widget ID and optional item ID. Collections
and drops supply stable IDs. Virtual lists supply the index as a string.
These commands bypass the string callbacks. Names declared in the original
commands array still use those callbacks and cannot take arguments.

`validate_bindings!` checks names, types, choices and bounds. Mounting also
checks that a handler exists for each used destination. Multiple commands
can share a destination. Register its handler only once per model.

### Reversible settings

Use a `FormDefinition` for controls that share an Apply button. See
[`examples/settings_form.cr`](examples/settings_form.cr) and the matching
[`settings.ui.json`](examples/settings.ui.json) for a two-tab settings screen
with a confirmation dialog. Register the model once in shared startup.

```crystal
alias D = Garnet::UI::Declarative
form = D::FormDefinition.new([
  D::WidgetProperty.text("player", "Koa"),
  D::WidgetProperty.boolean("music", true),
  D::WidgetProperty.number("volume", 0.6, minimum: 0, maximum: 1),
]) do |draft|
  "Enter a player name." if draft["player"].as_s.blank?
end
D::ModelSchema.register("settings", {} of String => String, form: form)
```

Bind a fresh mount context before instantiating the document in the game.
Supply saved values as a `Hash(String, JSON::Any)`. Missing fields use their
defaults. The validator also runs in Workshop, so keep it free of side effects.

```crystal
session = form.bind(ctx, saved) do |snapshot|
  settings_store.save(snapshot) ? nil : "Could not save. Try again."
end
```

Bind controls to field names. Choices use zero-based indices in controls
and scenarios, and the declared strings in saved values. Use `form.valid`
and `form.dirty` to show feedback, `form.can_apply` to enable Apply, and
`form.error` for validation or save errors. These four targets are read-only.

The `Apply` action calls the save block once for a changed, valid draft.
Persist the whole snapshot together. Returning `nil` accepts it as the new
baseline. Returning an error string keeps the draft and prevents navigation
so the player can retry. `Cancel` restores the latest accepted values.
Game code can also call `session.apply` and `session.cancel` directly.

### Component inputs

Declare public inputs beside a component's `root`. An instance can then set
`"props": {"member": "nerea"}` to drive several bindings together.

```json
{
  "inputs": {
    "member": {
      "type": "string",
      "default": "koa",
      "targets": [
        {"id": "card", "field": "bind_visible", "format": "{}.present"},
        {"id": "hp", "field": "bind", "format": "{}.hp"},
        {"id": "hp", "field": "bind_divisor", "format": "{}.hp.max"}
      ]
    }
  }
}
```

Use `ComponentInputs.fields(node, document)` to discover editable string,
boolean and number targets, including `style.opacity` and the `props.*` of
nested instances. A format replaces each `{}` with the value for a string
destination. Each destination belongs to one input. Resolution applies
the source, variant, supplied input (or its default) and then local
overrides. An omitted input without a default leaves the variant or source
intact. Wrong types, unknown inputs and missing targets fail resolution.

### Caption typography

Register project fonts once in shared startup code before loading the screen.
Pass a `Text::FontFamily` for an ordered list of fallback faces or a
`Text::RichFontSet` for bold and italic faces and named inline icons.

```crystal
Garnet::UI::Declarative::FontLibrary.register("Harbor", fonts)
```

A label, rich caption or control caption can then use this style.

```json
{
  "font_family": "Harbor",
  "font_size": 20,
  "text_align": "center",
  "text_direction": "auto",
  "text_wrap": "break_word",
  "line_height": 30,
  "max_lines": 2
}
```

Omit `font_family` to use the mount's fonts. Unknown names fail validation.
Paragraph alignment accepts `start`, `center` and `end`. Reading direction accepts
`auto`, `ltr` and `rtl` independently of the container. Shaping uses the mount
locale. The default wrap mode is `word`. Use `break_word` to allow grapheme
breaks when a word exceeds the available width. Line height is a minimum
in layout units. Omitting `max_lines` leaves the line count unrestricted
within the text engine's limits.

With a line limit from 1 to 4096, the caption shortens overflowing text
at a grapheme boundary and adds an ellipsis. If even the marker cannot fit,
the visible caption is empty. The full text remains available to accessibility.
The ellipsis carries no link. Call `label.truncated?(width)` to check whether
the visible caption was shortened. In code, use `UI::Typography` and
`Label#with_text` to keep the same settings when captions change.

### Mount a UI Builder screen on a scene entity

Register the extractor once in a world and mount a separate panel for each
sign. The target controls UI resolution. The world width controls physical
size, with height derived from the target aspect ratio unless supplied.

```crystal
registration = Garnet::UI::WorldUI3D.register(world)
panel = Garnet::UI::WorldUI3D.mount(document, context,
  Garnet::Graphics::RenderTarget.new(512, 256), world_width: 2_f32)
sign << Garnet::UI::WorldUI3D::Component.new(panel)
pointer = Garnet::UI::WorldUI3D::PointerRouter.new
draws = [] of Tuple(Garnet::Entity, Garnet::Graphics::Draw3D)
```

The scene applies parent transforms and billboard orientation. Attach
`Garnet::Scene::Components::Billboard3D.new` for a camera-facing nameplate.
Use `Component.new(panel, interactive: false)` for a decorative overlay
that lets the pointer reach other objects. The panel faces local +Z by
default. A two-sided sign uses the same UV coordinates on both sides.

Advance the panel and lay it out after model or input changes, before
extracting the scene. Keep the projection and visible draws together for
pointer events on that displayed frame. Use the image rectangle inside
any letterboxing.

```crystal
panel.advance(delta)
panel.layout
draws.clear
frame = scene.draw_3d(canvas, root, camera, target, rect) do |owner, draw|
  draws << {owner, draw}
end
view = Garnet::Graphics::ViewportProjection.new(rect, frame)
```

Forward window coordinates to `pointer.move(view, draws, x, y)`,
`pointer.down(view, draws, x, y)` and `pointer.up(view, draws, x, y)`.
A hit returns the owning entity, panel and local coordinates. Losing the
panel cancels its press. Call `pointer.blur` on window focus loss. Picking
uses mesh triangles, including the full panel rectangle and transparent
texels. Use the same set of occluding meshes as scene picking. Close each
panel when removed, then close the registration when the world shuts down.
