# Floater character packs

Choose a pack in **Floater Settings → Appearance → Character**, then Save.
Duck is the default and the only bundled character. Additional static or animated characters can be installed as data-only packs.
Switching characters does not change watches, bubbles, gestures, or actions.

## Adding or replacing a character

1. Copy `duck.json` to a new JSON file in this directory, or use the animated example below.
2. Give it a unique lowercase `id` and a display `name`.
3. Put its transparent atlas PNG and a single-frame fallback PNG in a subfolder.
4. Update the paths, dimensions, and state frame lists.
5. Reopen Appearance to discover the pack. Select it and Save.

To replace artwork, replace that pack's PNGs and adjust its definition as needed.
Save Appearance to reload the images. Keep `duck.json` as the default fallback.
Invalid definitions are skipped and reported through Unified Assist diagnostics.
If a saved character is removed, Floater uses Duck.

Packs contain data and images, not executable code. No renderer edits, external
animation service, Python process, or webview are needed to install a pack.

## Definition format

```json
{
  "version": 1,
  "id": "my-pet",
  "name": "My pet",
  "animated": true,
  "atlas": "MyPet/spritesheet.png",
  "fallback": "MyPet/idle.png",
  "cellWidth": 192,
  "cellHeight": 208,
  "columns": 8,
  "rows": 11,
  "windowWidth": 192,
  "windowHeight": 208,
  "states": {
    "idle": {"frames": [0, 1, 2, 3, 4, 5], "fps": 10, "loop": true},
    "hover": {"frames": [32, 33, 34, 35, 36], "fps": 12, "loop": false},
    "rest": {"frames": [48], "fps": 0, "loop": false}
  }
}
```

- Indices are **zero-based, row-major**: `row * columns + column`.
- PNG dimensions must equal `columns * cellWidth` by `rows * cellHeight`.
- Frames must stay within the atlas; maximum frame rate is 30 fps.
- `fps: 0` selects a still. `loop: false` reactions return to idle after playback.
- `idle` and `rest` are required. Unmapped reactions fall back to idle.
- Use a static `rest` for sleeping. Quiet and Windows Reduced Motion suppress
  frame playback; the idle-animation checkbox suppresses decorative idle motion.
- `windowWidth` / `windowHeight` define the window's aspect ratio at the chosen
  character width. The renderer preserves frame proportions and transparent margins.
- Asset paths are relative to this directory and must stay inside `Assets`.

For a single static image, use the same transparent PNG for `atlas` and `fallback`, set `columns` and `rows` to 1, set the cell dimensions to the PNG dimensions, and use frame 0 with `fps: 0` for both required states. Set `animated` to false.

## Events

| State | Floater use |
| --- | --- |
| `idle` | Breathing/blinking loop between interactions |
| `hover` | Pointer enters character / explicit animation preview |
| `actions` | Hover action dock opens |
| `receiving` | Watched files arrive or compatible drop approaches |
| `success` | Drop or other operation succeeds |
| `attention` | Blocked status or unsuccessful operation |
| `running-left`, `running-right` | Character is dragged horizontally |
| `rest` | Still pose after two minutes of inactivity |
| `tilt-left`, `tilt-right` | Duck's occasional idle head turns |
| `look` | Optional pointer-facing poses sampled during idle head turns |

`look` is a still sequence (`fps: 0`) ordered clockwise from **up**. For a 16-direction pack, up=0, right=4, down=8, left=12. The engine selects a direction rather than playing through these frames. Gaze sampling uses idle events, not a continuous mouse-polling loop.

Additional sequences such as `running`, `waiting`, and `review` can be defined for future event adapters through `UA_FA_SetState(state)`.

## Implementation and checks

- `floaterCharacters.ahk`: discovery, validation, direction mapping, frame player.
- `floaterArtwork.ahk`: cached GDI+ frame rendering and character switching.
- `Floater.ahk` and `floaterBubbles.ahk`: existing interactions and Appearance UI.
- Manual Windows checks: native frame rendering, switching, timer and cache behavior, schema validation, accessibility and graphics resource cleanup.

Only the current character's frames at the current window size are cached.
Switching or resizing releases that cache. Animation timers stop on rest,
module disable, and application exit.
