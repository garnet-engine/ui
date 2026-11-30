# Field Pack

Field Pack is an in-game inventory and settings example. Filter the 2,048-item
inventory by name or category, select an item, and pin it to the quick slot.
Settings lets you change the traveler name and switch to a high-contrast theme.

```sh
scripts/check-composition example-field-pack
"${TMPDIR:-/tmp}/garnet-field-pack"
```

Click **Settings** or press **F2** when a text field has no focus. **Tab**, the
arrow keys, and **Enter** navigate and activate controls. A mapped controller
uses the D-pad and primary button. **Escape** dismisses Settings. Text fields
support the platform clipboard and undo shortcuts.

## Verification workload

```sh
GARNET_FIELD_PACK_SMOKE=/tmp/field-pack-captures "${TMPDIR:-/tmp}/garnet-field-pack"
```

The 90-frame GLFW/OpenGL smoke checks key routing, filter and quick-slot
identity, selection, undo and redo, modal settings, wheel scrolling, and two
window resizes. It writes PPM captures and reports median and p95 durations
for layout and rendering/presentation submission. The render interval ends
before the buffer swap and excludes readback and file writes. The smoke uses
the router's preedit command to test the edit buffer. Native IME preedit,
screen-reader integration, and physical controller input need separate host
verification.

One macOS arm64 run with a 2× framebuffer produced these stage timings. Each
row uses the same 90-frame route. The current build command uses release mode.

| Build | Layout median / p95 | Render and present median / p95 |
| --- | ---: | ---: |
| Development, labels recreated at each row reassignment | 9.84 / 19.29 ms | 155.30 / 179.33 ms |
| Development, bounded item label reuse | 4.96 / 9.70 ms | 31.43 / 110.70 ms |
| Release, bounded item label reuse | 0.34 / 3.90 ms | 7.70 / 15.07 ms |
