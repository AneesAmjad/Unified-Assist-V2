# Floater & six Hot Zones

Floater is a small, native, optional, non-activating desktop launcher with the supplied duck artwork (`Assets/FloaterDuck.png`). It uses the existing shared item dispatcher also used by QAP and Pie, not a new action engine.

## First use

1. Reload Unified Assist. The **Floater** module is enabled by default; disable it under **Tray > Modules > Floater** if unwanted.
2. **Click the duck** to open/close the separate styled quick-action panel (up to six actions).
3. Right-click Floater > **Edit Floater...** (or Tray > Modules > **Edit Floater...**) to change the actions and idle opacity.
4. **Left-click and drag the duck** to move it freely; a click without movement toggles the panel. Position is saved to `Documents\UnifiedAssist\Floater.json`.
5. Insights refresh when the panel expands: Shelf items, clipboard queue size, and the previous source application. Additional read-only insights can be registered with `UA_Floater_RegisterInsight(name, callback)`. There is no insight polling timer.

Floater's quick actions use the same types as the QAP/Pie editor:
- `ua_action`: an existing Unified Assist action; built-in module availability applies.
- `app_launch`: launch an executable (a saved path is most reliable).
- `app_switch`: activate an existing window with matching executable path/name; does not launch.
- `app_open`: switch to a matching window, or launch when no window exists.
- `shortcut`: send AHK key syntax to the original foreground window (focus verified).
- `send`: legacy background ControlSend.
- `run`: existing run/path action.

The shared picker can browse an EXE or select from visible running windows. Persistent **PIDs are not used**, since they change when applications restart.


## Drop files and folders directly onto the duck

Drag one or more **files or folders from Windows Explorer onto the collapsed duck**. Floater accepts native GUI \`DropFiles\` events and delegates to \`UA_Shelf_AddPath\`. References are added to Shelf **without moving, copying or changing the source files**, and the batch is persisted once. The full Shelf panel stays closed.

Floater displays a small, non-activating, dark-theme confirmation beside the duck for roughly two seconds. The toast slots into the remaining space beside the duck, dock and bubble stack instead of covering any of them, and it fades in and out. A single item shows its filename; batches show the count. Duplicate-only drops say **Already in Shelf**; Shelf disabled/save failures have separate messages. On a failed save, added in-memory references are rolled back. Existing Shelf search/ListView refreshes if it has already been opened.

The input must be a file/folder path supplied through Explorer's native drop interface. **Dragging selected text, URLs and other OLE-only payloads is not supported** in this phase. This feature does not add any new drag gesture or global event polling.

## Hot Zones

Hot Corners now supports **six** virtual-desktop zones: the four corners and the middle of the left and right screen edges. Top-center and bottom-center remain unused.

**Tray > Modules > Edit Hot Corners...** lets you select a built-in action or **Configure** a custom action using the same quick-item picker as Floater. Existing `HotCorners.json` action mappings still work, and side-middle zones start disabled. The old Shelf edge configuration globals have been removed; use **Show Shelf** or **Add to Shelf** in a Hot Zone instead.

The existing dwell, cooldown and fullscreen suppression remain unchanged. Monitor-aware positions, hot-zone gestures, and separate Shelf edge polling are out of scope.

## Source context and limitations

Floater is non-activating to preserve the original application window for shortcuts and Shelf operations. Its **Add to Shelf** command uses the existing Explorer selection behavior; outside Explorer it falls back to the existing Shelf file picker. Background `send` remains app-dependent; prefer the new foreground `shortcut` action for reliable key combinations.

Floater uses a transparent PNG Picture control for the duck and a separate rounded, charcoal native-GUI panel with styled clickable rows and hover highlights. It does not use a custom animation engine or a browser runtime. The panel closes with Esc, click outside, or choosing an action. The module should be manually smoke-tested on Windows with AHK v2 for drag, context preservation, per-window keyboard shortcuts, modifier/button chords, wheel binding priority, double-click timing, fullscreen apps, and 100%/125%/150% DPI layouts.



## Mouse gestures (optional and scoped to the duck)

Open **Floater settings > Mouse gestures...** to bind each supported mouse interaction. The available gestures are left/right click, left/right double-click, middle click, left-click while holding right, right-click while holding left, plain wheel up/down, and wheel up/down while holding either left or right.

Each binding can be **Unassigned**, **Toggle panel**, **Floater menu**, or an executable action configured through the same shared item editor used by QAP and Pie (built-in action, launch/switch app, shortcut, etc.). Defaults preserve the existing behavior: left click toggles Floater, right click opens its menu, and everything else is unassigned. A gesture is only intercepted when the mouse is over the duck; unassigned wheel actions do not intercept scrolling. Dragging the duck is unchanged.

When a double-click action is configured, its matching single-click is delayed by the Windows double-click interval to avoid double execution. The default single-click remains immediate. Mouse combinations suppress their component single-click actions.

Settings remain in the existing \`Floater.json\` under \`gestures\`; pre-existing version 1 configs receive defaults on load without discarding actions or position. No gesture polling timer or system-wide low-level mouse hook is used.

## Activity/status interface

Modules may publish real status (without adding a new UI service):

\`\`\`ahk
UA_Floater_PublishStatus("backup", "running", "Copying files", 42)
UA_Floater_PublishStatus("backup", "needs_input", "Choose a destination")
UA_Floater_PublishStatus("backup", "complete", "Finished", 100)
UA_Floater_ClearStatus("backup")
\`\`\`

Allowed statuses: \`running\`, \`needs_input\`, \`ready\`, \`complete\`, \`blocked\`. Optional progress is -1 (unknown) or 0–100. The panel displays the highest-priority current status when expanded and updates on status events, never by fabricating a percentage. Duck sprite animation is not included until more artwork frames exist.

## Popup layout and shared theme

The popup now consumes \`Theme.Get()\` semantic tokens and \`Theme.ApplyWindow()\`. Height is derived from the active item count, with extra padding to keep the final row fully visible; the old fixed-pixel \`WinSetRegion\` crop has been removed. Hover targets use their actual GUI control handles to tolerate DPI scaling.

Manually smoke-test Floater hot zones on Windows.

## Surfaces (configurable popups)

**Floater settings > Surfaces...** manages user-created surfaces: rename, duplicate, reorder, delete, and edit their items. A surface mixes the same item types as the quick panel (via the shared quick-action editor) with **provider items** that expand into interactive file collections, plus an optional **quick-capture box** that appends to the existing daily Inbox markdown (no second task database). Collection rows support click selection, double-click open, drag-out via the shared OLE drag path, and footer actions: Open, Reveal, Copy path, Add to Shelf. Rows scroll by wheel when items exceed the row budget (default 6, configurable per surface); there is no hard limit on surfaces or items.

Gestures gain a fourth binding kind: **Open surface...** stores a `surface` reference in `Floater.json` (validated against the surface list; deleting a surface resets its bindings to unassigned). Existing click/chord/wheel/drag behaviors are unchanged.

## Bubbles — current interaction contract

This is the authoritative behavior; older dated implementation notes below are historical.

- **One notification, one representation:** the provider emits a stable `groupKey` and the bubble manager owns presentation. A shown expanded/compact bubble does not also display a duplicate dock icon. Overflow uses the existing shared dock.
- **Three user-visible states:** **Expanded (new)** → **Compact title (after 5 seconds of inactivity)** → **Dismissed (20 seconds after collapse)**. Both delays remain configurable. Notifications not yet shown or hidden in overflow do not expire unseen.
- **Explicit interaction:** clicking a compact header or dock icon opens the full preview and holds it. Click outside or on its header to collapse; close (X) dismisses immediately. Hover only refreshes inactivity and shows dock labels—it never expands or closes a preview. Middle-click or the pin control toggles permanent retention.
- **No competing window animations:** bubble layout and expanded/compact transitions are applied directly at their final position and 90% opacity. No fade, growth, hover-peek or animated reflow. The character's optional idle animations remain independent.
- **Single owner per responsibility:** providers detect and publish; the existing bubble manager owns state/visibility/timers; containers own selection, file actions and pin persistence; the shared dock owns overflow icons; Floater handles clicks outside. Do not add another notification scheduler or popup state machine.
- **Migration:** older notification settings migrate once to expanded → compact, with hover-preview disabled. Pinned collections are retained. New notifications from the same provider/group update the existing non-frozen bubble instead of creating another.

### Watch-folder filters and access

In **Floater Settings → Notification sources**, select a watched folder and enter filename masks to exclude, such as `*.psd; *.log; backup-*`. Masks are case-insensitive, apply to that folder (including recursively watched descendants), and ignore matched directories without traversing them. Existing incomplete/temp-file exclusions remain automatic. Changes establish a fresh watch baseline, so existing excluded files are not announced. **Tray → Hide Floater / Show Floater** uses the existing Floater module lifecycle and persists its state. Settings windows use the normal Windows title-bar close button.

Built-in adapters (always available, no new engines): **Shelf** (latest entries, open shelf — Shelf changes produce no immediate bubble; the save path defers the reveal until after the drop feedback toast (~2.4 s) so the confirmation and the preview never compete, and the bubble expands only when the shelf contents actually changed), **File Queue** (items plus existing paste/clear actions, refreshed by the queue's own functions), **Inbox** (today's capture count, open inbox). **Recent exports** watch user-configured folders: a directory-mtime watermark means unchanged folders cost one stat per tick, contents are enumerated only when something changed, temp/incomplete files (`.tmp`, `.crdownload`, `~$`, dotfiles) are ignored, and files arriving in the same batch form one grouped bubble. The watcher runs only while at least one folder is configured. **Status bridge**: `UA_Floater_PublishStatus` events marked `blocked` / `needs_input` surface as attention bubbles; `complete` as normal bubbles; routine `running` chatter stays in the panel (toggle in **Providers...**).

## Desktop-aware layout and motion

One layout engine (`floaterLayout.ahk`) positions the panel, surfaces, bubbles and drop toast from the **monitor's actual work area** (`MonitorFromWindow`/`GetMonitorInfo`, taskbar respected): near the right edge popups expand leftward, near the bottom upward, oversized content is constrained with internal scrolling instead of cropping, and everything re-clamps on `WM_DISPLAYCHANGE`/`WM_SETTINGCHANGE` — no polling loop. The duck position clamps per monitor (was virtual-desktop only), fixing cropped menus in the bottom-right corner and on secondary monitors. The motion controller applies short (≈110–150 ms), interruptible fades/slides at Balanced intensity, nothing at Quiet, slightly longer at Expressive; Windows' reduced-motion preference always wins.

## Native OLE drag-out and drop feedback

The Shelf OLE drag data builder is now shared (`UA_Drag_StartFiles` / `UA_Drag_StartText` in `ShelfDragDrop.ahk`), so surface and bubble rows drag out natively without Shelf open, with copy semantics and untouched originals. The duck additionally registers a native `IDropTarget`: compatible `CF_HDROP` drags highlight the duck **before** release (legacy `DropFiles` still works), text-only drops report `DROPEFFECT_NONE`, and registration is revoked on module disable.

## Tests

Manually check hot zones, layout, surface CRUD/validation, gesture bindings, bubble collapse/dismiss/pinning, overflow selection, export grouping, temp-file filtering and drag-data guards.


## Reliability repairs and Shelf organization (PR #5)

- **Duck drop target:** Unsupported text drags are rejected without throwing a COM/HRESULT error. Compatible file drags show a small mouse-transparent "Drop to Shelf" cue. Native file/folder dropping remains available.
- **Immediate access to dropped items:** A successful drop publishes a Quick Drop file bubble. Expand the bubble, Ctrl-click rows to select several items, click the item count to select/deselect all, drag a row or selection to another application, or use the Copy selected/all action for Explorer paste. Previously saved paths are also accessible.
- **Watched export folders:** Baseline immediately on configuration; detect newly arrived paths independently of their original modified timestamps; require consecutive stable snapshots before publishing. Directory-time checks gate scans, active writes are rechecked and an occasional reconciliation catches overwrite-only changes.
- **Bubble reliability:** Busy/drag-deferred publishes activate the shared scheduler. Bubble layout also follows movement of the duck.
- **Settings focus:** Opening the editor from the duck's native menu activates the existing settings window; independent dialogs do not overwrite newer settings on save.
- **Shelf virtual drawers:** The default Quick Drop drawer can coexist with user-created drawers. Shelf's drawer filter and Edit button manage drawers; the row context menu moves selected entries. This changes Shelf metadata only, not paths. Existing Shelf v2 data is loaded into the v3 format in memory without losing entries.
- **Missing paths:** By default hidden from normal Shelf rows; select Show missing references to review. Clean missing removes only unpinned stale entries after confirmation. It does not delete original files; verify that removable/network/OneDrive storage is available before cleaning.

Windows smoke checks are still required for real OLE input, drag-out, selection/clipboard paste, folder watching, per-monitor placement, editor focus, drawers, and missing-reference cleanup. Static source checks do not establish native runtime correctness.


## Floater usability and display follow-up (PR #5)

- **Open settings from Floater:** The native Edit Floater menu item and an explicit Edit control in the quick-action panel open the existing editor directly. It is activated as a normal topmost settings window, and subdialogs (Gestures, Surfaces, Bubbles, Providers, Appearance) are owned by their opener to stay in front. Quick-action editors and their running-app picker accept an optional owner handle without changing other callers.
- **Size:** Floater settings now allow a custom duck width from 48 through 240 (default 76). Height preserves the original asset's 128:160 aspect ratio. Changes are saved to Floater.json and applied without restarting Unified Assist; the duck is clamped to its current monitor.
- **Artwork transparency:** The PNG contains real indexed transparency. The default duck window is now drawn with cached GDI+ onto a layered per-pixel-alpha surface, avoiding blue/white/magenta fringing caused by chroma-key compositing. If GDI+ fails, the prior Picture/color-key technique is retained as a fallback.
- **Drawer navigation:** Shelf's dropdown is replaced by horizontally arranged drawer buttons. All and the first drawers are one-click targets. Additional drawers appear in a More menu when space is limited; the drawer manager remains available. The buttons respond to Shelf window width.
- **Text drops:** In addition to CF_HDROP files/folders, the duck's OLE target now accepts CF_UNICODETEXT or CF_TEXT supplied by compatible source applications. Text is saved via the existing Shelf text API; the drop confirms immediately through the toast and duck reactions, and the Shelf bubble follows afterwards — expanded, listing the saved content — without competing with the toast. Text with unsupported OLE payloads is safely rejected. ShareX remains responsible for screenshot capture.

### Focused Windows acceptance checks

1. Open Edit Floater from the duck menu **and** the panel's Edit control; confirm the editor activates. Open each nested dialog and Configure Action / Running Apps; each must appear in front of its owner.
2. Change duck width to 48, 120 and 240; confirm aspect ratio, crisp transparent edges, correct hover opacity, drag and drop, and taskbar-safe position on multiple DPI configurations.
3. Show Shelf, select drawer buttons, use More when there are many drawers, resize the window, and confirm the selection persists and items are filtered correctly.
4. Drag text from an application that exposes native Unicode/ANSI OLE data; verify the text appears in Shelf with the drop feedback toast and duck reactions first, then the Shelf bubble reveals expanded (after the toast) with the saved content; copy and drag it back out from the Shelf panel or the bubble; unsupported formats must not throw or terminate threads.
5. Recheck existing file/folder drag-in and file bubble drag-out after the artwork rendering change.

The source-level checks do not establish GDI+, COM drag/drop, window stacking, or mouse-input runtime correctness. Run the focused AHK v2 tests and a real Windows desktop smoke test before merging.


## 2026-10-24 bubble presentation and settings follow-up

The initial PR introduced bubble lifecycle states but published new file/text events already collapsed. File and text publishers now request an expanded initial preview. Expanded bubbles collapse after the configured inactivity interval, then remain as compact bubbles until their dismiss deadline; hover provides a temporary peek, click toggles full expansion, and pinning suspends timeouts. Repeated routine provider updates preserve the current view, and moving between child controls does not prematurely end a peek.

The Floater panel's Edit label has been replaced with a real Button. Both panel Edit and right-click Edit queue opening the existing settings editor *after* the native event returns, rather than synchronously hiding the nonactivating panel before the editor opens. If the editor throws, the error is recorded and a short failure message is shown; the system tray editor remains an independent fallback.

A brief, cancelable new-bubble fade uses the existing shared Motion Controller. A concrete bug in the zero-duration animation path (deleting an absent active-map key) and an undefined starting opacity for fades were fixed. The animation timer runs only while motion is active, and the longer-lived bubble inactivity scheduler remains separate. Smooth height expansion/collapse is not yet implemented: the preview changes size immediately, whereas stack reflow animates and new-bubble arrival fades in.

Focused Windows validation is still required: show Edit from both the duck context menu and the panel button, publish a new file and verify its expanded preview, hover after collapse, pin and unpin, observe automatic dismissal, and check that animations cause no delayed drag or click input.


## Character sprites and hover actions (Phase 1, October 2026)

- **Nine transparent duck poses:** \`Assets/FloaterDuck/{idle,hover,actions,receiving,success,attention,rest,tilt-left,tilt-right}.png\` are standalone 384px source sprites derived from the approved original duck artwork. No floor/cast shadows. The compact \`Assets/FloaterDuck-states.png\` runtime atlas has nine 256×256 cells in five columns and two rows (slot 10 unused). It is the cached, transparent GDI+ sprite source. The original \`FloaterDuck.png\` remains a fallback if the atlas is missing; GDI+ startup failure keeps the legacy GUI fallback.
- **Reactions:** Cursor enter plays a quick head-tilt/hover sequence; hovering the action menu produces a short invitation pose; a compatible dragged item shows the receiving pose and **holds it for as long as the drag stays over the duck** (drop completes with success, drag leave/cancel returns to hover/idle, no success sprite is shown before release); saving dropped files/text and successful module status produces success; blocked/needs-input module status produces attention; a new watched-export notification holds the receiving pose for about 1.2 s before returning to idle. A one-shot two-minute idle transition can show a static rest pose. A reaction consists of a few sprite pose changes, *not* a continuously animated mascot; held poses are static holds, not frame cycles. Frames use the existing cached per-pixel alpha renderer, and the short state timer stops at completion. Quiet/reduced-motion shows a still pose.
- **Hover quick actions:** The default \`hover-actions\` surface is a normal editable Floater surface with Shelf, Quick Capture, Paste Queue, Actions, and Inbox entries. Hovering the duck for 130ms shows that existing surface beside the duck; moving onto it keeps it visible, moving away closes it after 280ms. A modest fade is used only when motion is enabled. It is independent of event bubble slots and inherits monitor-aware placement, surface actions, drag/drop rules, and the shared outside-click logic.
- **Settings:** Main Floater settings include a toggle and surface selector for the hover surface, while the referenced surface is edited using the existing **Surfaces...** editor. Values persist to \`Floater.json\`. Older settings receive a default hover configuration and an additional hover surface without discarding their saved gestures/surfaces. Existing gesture bindings remain unchanged.
- **Interaction boundaries:** Duck click/drag/right-click take precedence over hover opening. Text/file drags suppress the hover panel. Existing user-opened surfaces are never taken over by hover auto-dismiss. A surface that closes by action/click or editor invalidation clears its hover ownership.

Phase 1 is deliberately **pose/sprite sequence animation**, not skeletal wing deformation, eye tracking, or sprite mesh/rigging. Those require consistent intermediate authored frames and should be considered separately. No Electron/webview/background animation process has been added.

### Focused Windows checks

1. Fully restart Unified Assist; hover the duck ~130ms and verify the Quick actions surface appears. Move pointer into it and back, select Shelf or Quick Capture, and verify the surface closes after running the action.
2. Move away without clicking and verify it closes after the hover grace period without hiding pinned/event bubbles.
3. Edit the hover toggle/surface in Floater settings; create another surface in Surfaces editor and assign it to hover; verify saved behavior after restart.
4. Try left-click, mouse chords, right-click and dragging the duck while the hover panel is present; none should conflict with existing gestures.
5. Drop files/text and confirm receiving/success poses; publish blocked/needs-input status and confirm attention pose; leave idle and confirm rest pose.
6. Verify on a 240px duck, a secondary monitor, Windows reduced-motion, and with several visible event bubbles. Report any OLE/z-order or native GUI issues; none are claimed verified by static inspection.

## Duck-safe hover and bubble placement (PR #5 follow-up)

- The hover animation no longer uses the generic local variable startX, which collides with an existing global under AHK v2 #Warn. Motion coordinates now use distinctly prefixed locals.
- The shared Layout Manager checks right, left, above and below against the duck's entire rectangular hit target and the current monitor's work area. The former clamp-only fallback could position popups directly over the duck; no candidate is accepted if it overlaps the duck.
- Surfaces, quick-action panels and file-drop feedback handle the absence of a safe position by not showing over the duck.
- Bubble stacks use the same placement logic. When several expanded bubbles cannot fit, the existing overflow mechanism is used. Position animations whose travel path would cross the duck are skipped.
- Regression checks cover a centered duck, narrow work area, corners, and cross-duck motion.

Still verify native Windows behavior: move the duck near every screen edge and center, open hover actions, click or drag the duck, and display several file/text bubbles. It must remain clickable throughout transitions.

## Compact icon hover actions and low-cost idle motion

- Hover actions are now presented in a dedicated **icon-only dock**, rather than reusing the 300px+ text surface as the visible popup. All action definitions are still resolved from the existing configurable Floater surface and executed through UA_Item_Invoke. Providers or capture surfaces continue to use the full surface renderer.
- Hover settings provide **Horizontal icons** (default) and **Radial icons**. A horizontal layout that cannot fit fully in the monitor work area automatically tries the narrower radial variant. Native window bounds are checked after display, accounting for DPI scaling, and the dock is never allowed to cover the duck's clickable rectangle.
- The eight bundled, transparent 48px PNG glyphs live under Modules/Assets/FloaterIcons (layer, capture, paste, command, inbox, generic, folder, file). Hovered actions show their real labels inside the dock. A generic icon handles unrecognized actions. These are original, fixed graphic assets rather than platform font symbols or an SVG runtime dependency.
- Pointer handoff from the duck to the dock has the existing short closing grace period. Native click callbacks queue actions after the click event completes, preventing GUI destruction from swallowing the action.
- Idle animation respects the Appearance motion level. Balanced waits 16 seconds before/between gaze cycles, with 4 seconds between left/right glances; Expressive uses 10 seconds and 2 seconds. Animated characters hold their neutral idle frame for 8 seconds (Balanced) or 4 seconds (Expressive) between fluid playback bursts. Quiet, Reduced Motion, and disabling idle motion suppress decorative animation.
- The idle option is configurable from Floater Settings and is disabled by the existing Quiet and Windows Reduced Motion preferences.

Windows checks: hover with the duck near the left/right/top/bottom display edges; confirm the icon dock does not block clicking/dragging the duck. Select horizontal and radial, click every default action, hover individual icons for labels, and try monitor DPI scaling. Leave the duck idle and observe brief gaze changes, then enable Reduced Motion. Native AutoHotkey GUI behavior cannot be confirmed by source inspection alone.

## PR #5: radial icon pie, watch reliability, and active idle expressions

- **Radial hover** now uses separate transparent icon windows arranged around the actual duck rectangle, not a rectangular radial panel. When possible, the icons surround the duck in a circle; near monitor/taskbar edges the placement finds an inward-facing fan. Each icon respects screen boundaries and avoids the duck hit area, and no radial background box is shown.
- **Horizontal hover** is an icon-only strip with no permanent surface label. Individual action names appear as transient hover hints. Horizontal and radial sizes are separately configurable in Floater Settings (24–64 pixels). The shared action definitions, permission checks, and invocation remain unchanged.
- **Watched folders**: Desktop and the Windows Known Folder Downloads path are preconfigured automatically for first-time use and one-time migration of older Floater preferences. Remove either using Floater Settings > Providers > Remove selected; a removal is preserved after saving and restarting.
- **Watched-folder detection**: Each three-second tick now checks the directory's file/folder entries directly rather than relying on a parent-folder timestamp (which could defer discovery for 30+ seconds). Two stable observations produce a new batch bubble, including files with preserved old timestamps and new subfolders. Every batch gets a unique group key; newest ordinary bubbles now rank ahead of older ones, while pinned/attention entries retain priority.
- **Idle vs rest**: Ordinary active-idle duck periodically makes one brief left/right head tilt from the existing transparent state atlas (first after about 13 seconds; subsequent reactions after about 22.5 seconds). After two minutes of inactivity, the duck enters a distinct still rest pose; the rest transition cancels future idle movements. Hover/drag/notification interrupts the pose, and Quiet/Windows Reduced Motion suppresses optional micro-reactions. True eye-blink frames are not included in this phase.

Focused checks: verify radial icons have no rectangular background and never obscure the duck, try display corners and 125–200% DPI scaling, change both icon sizes, remove/restart a default watch folder, copy files and directories into Downloads/Desktop while idle, observe new bubbles within two polling passes after copying finishes, and distinguish ordinary idle movement from the later rest pose.

Native AutoHotkey v2 /Validate and interactive Windows GUI/OLE tests have not been executed in the current environment; do not merge solely on the basis of the source-level checks.

## 2026-10-25: AHK warning, radial HWND lifetime, watch diagnostics and appearance consolidation

- **Strict #Warn fix**: Removed the invalid `A_UserProfile` pseudo-builtin from Downloads fallback; use Windows Known Folder Downloads when available and `EnvGet("USERPROFILE")` as a fallback.
- **Destroyed-Gui fix**: The radial action dock caches numeric HWNDs separately, verifies window validity before hit-testing, and clears global state before destroying child Gui objects. The global mouse hook no longer dereferences `g.Hwnd` on a destroyed radial icon.
- **Watched exports**: Baseline and scanning no longer require the parent folder's modification timestamp, which may fail on redirected/cloud folders. The three-second direct-entry scan and two-observation write-stability check remain. In Floater Settings → Providers use **Check watches** to read the active folder, pending, published-batch and last-error status. **Test notification** publishes an attention-priority diagnostic bubble without creating a fake file. Use these controls to distinguish monitoring from rendering failures.
- **Idle behavior**: Added the previously missing `UA_Floater_IsMouseOverDuck()` helper used by the hover controller and idle checks. The duck now schedules both idle and rest on initial show. Short alternating head tilts start about six seconds after entering normal idle, last about 700ms, and recur intermittently. Passive existing bubble notifications no longer block idle motion or the separate, still rest pose. Appearance includes **Preview idle pose** for an immediate visual check. Quiet and Reduced Motion still suppress automatic decorative movement.
- **Appearance dialog**: All visual controls are consolidated under Floater Settings → Appearance: duck size, opacity, idle animation toggle/preview, horizontal or radial layout, both icon sizes and motion intensity. Main Settings retains the hover enable/surface selection, quick actions, gestures, providers, and related functional configuration. Saving Main Settings preserves any visual changes made in Appearance while both dialogs were open.

Native Windows acceptance: restart after pulling; ensure no #Warn startup dialog or destroyed Gui exception. Use **Test notification**, then copy a new file into an enabled watch folder, select **Check watches**, and note status values if the bubble still does not appear. Use Appearance → **Preview idle pose**, then leave the pointer away from Floater long enough to see natural idle reactions; verify rest remains static afterward.

## 2026-10-25: notifications for watched subfolders

Watched folders now include nested subfolders. Previously the snapshot enumerated only direct children, so copies or edits inside an existing subfolder could never reach the bubble publisher. Hidden/system entries and temporary downloads remain excluded; directory junctions and symbolic links are listed but not traversed to avoid cycles and leaving the watched tree. Initial nested contents form a quiet baseline.

Snapshots retain native FILETIME precision to distinguish equal-sized edits within a second. A detected batch is committed only after publishing succeeds, allowing failed notifications to retry with the same group key. Titles now describe new or changed items.

Manually check nested watch baselines, preserved-timestamp copies, stable observations, same-second edits, publisher failure/retry and temporary-file filtering.

### Optional subfolder scanning

In Floater Settings → Providers, each watched-folder row has a checkbox: checked includes subfolders; unchecked scans only immediate children. Subfolder scanning defaults off, including for existing configurations without an explicit choice, to keep polling inexpensive. Save applies the choices immediately and persists selected paths in `providers.exportSubfolders`; the existing `exportFolders` path array remains compatible. Changing a folder's scan depth establishes a fresh baseline without replaying its existing files. The focused watcher suite also covers both scan depths and independent per-folder choices.

### Inactive dimming and faster idle cycles

Appearance now has **Dim Floater when inactive** and **Inactive dimming (0–80%)**. Zero means no dimming; a larger value makes the inactive duck more transparent. Disabling dimming keeps active and inactive visibility equal. Existing opacity settings remain compatible, and the main settings editor preserves changes made in Appearance.

Idle motion starts after two seconds and plays tilt-left → idle → tilt-right → idle, holding each tilt for 700ms with a 250ms gap, then waiting 3.5 seconds before repeating. Temporary interactions defer rather than permanently stop the next tilt. Quiet, Reduced Motion, the idle-motion toggle, and the separate two-minute rest pose remain respected. Manually verify dimming and animation-state transitions.

### Reliable bubble visibility and lifecycle

New notification windows now start at 90% opacity (alpha 230), without a fade-in that depends on the shared movement animation. Previously a layout move or cancellation could replace the pending fade while the window was still at alpha zero, producing a receiving reaction with an invisible bubble. Overflow chips also use 90% opacity.

Timed collapse now repaints controls and window height immediately, preserving expanded → compact badge → hover preview behavior. Notifications that have not been placed, or are hidden in overflow, do not expire unseen; revealing them gives them fresh display time. When a single expanded preview cannot fit safely beside the duck, layout tries its compact badge before hiding it.

Manually verify notifications from rest and idle, opacity after layout cancellation, timed collapse, hover/click expansion, deferred publication and hidden notification timing.

### Modular character packs

Appearance includes a **Character** selector. Duck is the default and only bundled character. Additional static or animated character packs can be installed without changing the renderer. Switching applies in place, preserves watch/bubble/gesture settings, and persists across restarts. Preview plays the currently saved character. A missing character falls back to Duck.

`floaterCharacters.ahk` discovers declarative character packs in `Modules/Assets/FloaterCharacters`. Each JSON definition provides paths, cell dimensions, frame lists, frame rates, looping, and window aspect ratio. The engine supports idle, hover, actions, receiving, success, attention, directional dragging, rest, and pointer-facing idle looks. See the [character pack guide](../1-%20Running/Modules/Assets/FloaterCharacters/README.md) for installation instructions.

The renderer caches scaled transparent frames for the current character and size, releasing them on switch/resize. One-shot reactions finish before returning to idle; rest and accessibility preferences stop frame playback. GDI+ now retains its own DLL reference so another module's shutdown cannot unload the graphics library before the Floater cleanup handler. Manually verify Appearance selection, timer playback, atlas cells, proportion changes, cache reuse, safe switching, invalid packs, and graphics cleanup when adding a character.

### Shared dock and interactive content containers

Notifications now have an icon-only state in the same dock used by hover actions. New notifications default to an expanded preview followed by an icon; arrival and collapse modes are configurable in Bubbles settings. Hover previews are full containers with a handoff grace period; clicking holds expansion. Both dock layouts share sizing, positioning, hit testing, overflow and native drop-target infrastructure.

File and text drops append into existing collections. Character drops add directly to the existing Shelf and show brief confirmation; they do not create separate collections. File rows export copy data; text is a whole-note object whose body exports the complete note. Headers and notification icons move detached containers. Right-click offers selection-aware file/container actions, and Shift + right-click hosts the real extended Windows file menu. Installed applications and optional argument-array adapters provide image/send workflows.

Pinning freezes provider content and persists complete text and file references independently of later source refreshes. Restoration, independent Shelf copies, explicit view modes and atomic saves are covered in the [container guide](FLOATER-CONTAINERS.md). A failed collection-file load cannot be silently overwritten by an automatic save.

Implementation is split between `floaterDock.ahk`, `floaterContainers.ahk`, `floaterDropTargets.ahk`, and `floaterFileActions.ahk`. Existing publication and action APIs remain the adapter boundaries. The native container suite exercises both layouts, mixed content, whole-note text, real OLE data objects, pinned restoration, extended shell menu construction, file argument quoting, overflow, window lifetimes and character following.

## Right-click commands and hover count badges

- **Right-click** remains a minimal two-command native menu: **Edit Floater...** and **Hide Floater**. Menu callback selection is held until the native menu has dismissed, then executed exactly once by a single timer dispatcher. Edit opens the existing Floater settings dialog; Hide disables the Floater module using Module Manager and persists the change. Failures go to Diagnostics and visible feedback rather than silently doing nothing.
- **Hover quick actions** reuse the existing shared dock: Shelf and Paste Queue actions display the corresponding item counts as small numeric icon badges when nonzero, with the count also included in the hover label (including zero). This uses the live Shelf/Clipboard Queue state; no Focus surface or new renderer is introduced.
- **Legacy panel cleanup:** The old six-action panel has not been removed in this narrowly scoped fix; it still needs a separate gesture/configuration migration to avoid losing user customizations. Do not add a new Focus panel merely to replace its status summary.

Native Windows follow-up: restart, right-click the duck and select each command separately; reopen the Floater from Tray > Modules after hiding. Hover the Shelf and Paste Queue icons with empty/nonempty queues; verify the badge and tooltip count. Native AHK GUI testing remains pending.

## Surface action clicks: native mouse message fix

Prior regression: surfaces rendered and highlighted, but clicking ordinary action rows did nothing. `UA_FS_MouseDown` and `UA_FS_MouseUp` intercepted `WM_LBUTTONDOWN/UP` and returned integer `0`, suppressing Windows native `SS_NOTIFY` Click events on action rows (per AutoHotkey v2 `OnMessage` behavior). The Surface also captured the pointer on *every* click, including ordinary actions and capture controls.

Now:
- Keep the existing text controls, Surface Manager and `UA_Item_Invoke`; no new dispatcher.
- Mouse down/up handlers return an empty string so native GUI events continue. Only file/folder rows capture the pointer for OLE drag-out; action/separator/capture controls never capture it.
- Ordinary Surface action clicks defer hide + invocation via a one-shot timer to avoid closing or activating another GUI inside the Windows Click callback. The original captured context is passed unchanged.
- Regression assertions cover mouse-up pass-through and a no-GUI registered-function action invocation after Surface hide.

Windows manual acceptance: create an action-only Surface and open it through a duck gesture; click Quick Capture and Show Shelf, confirm action runs exactly once. Open the default hover actions and try those icons; then open a provider-backed Surface and confirm that single-click selection, double-click open, and file drag-out still work. Also check the existing quick-capture input box. Source audits do not substitute for native GUI/drag testing.

## Single Shelf bubble on file/text drops

The original drop flow created *three* overlapping presentations: a success toast above the duck, a Shelf notification icon in the shared dock, and a delayed expanded Shelf bubble. The new flow reuses the Shelf provider/container as the single presentation.

- Successful file/text drops cancel the hover-action dock, play the existing short duck success reaction, cancel the generic two-second Shelf refresh timer, and immediately publish **one expanded Shelf bubble** with the added items. No separate success toast. Failures or duplicates can still display a small feedback toast.
- A bubble's shared-dock icon is rendered only when its state becomes `icon`. An `expanded` preview or `bubble` compact-title chip cannot have a duplicate dock icon. The existing collapse/expand controls and timers remain.
- First-time bubble GUIs are positioned while hidden and faded in at their final screen-safe location, avoiding a flash at Windows' default GUI coordinates. Compact-title bubbles shrink to fit their title and count instead of using the full 264px content width.
- Header count uses a wider, properly inset field and caps very large counts. Numeric dock badges are placed entirely *inside* each icon HWND rather than cropping below it.
- Hover actions do not auto-open while an expanded bubble is on screen. The Shelf change signature includes item identities, so same-named files from distinct directories still trigger a fresh reveal.
- Focused regression cases cover exclusive expanded/compact/icon representations and the compact-width bounds. Source audit checked braces and duplicate declarations; native AHK/Windows GUI tests were **not run**.

Windows acceptance: drop text, one file, and several files on the duck. Each successful drop should show exactly one expanded Shelf bubble without an earlier toast or Shelf icon. Let it collapse: a compact title/count is shown, without a second icon. Test icon-only collapse under Floater bubble settings as well, 24px and 64px dock icon sizes, pointer movement over the duck while the popup is expanded, and display edges/high-DPI scaling.

## Open recent Shelf items from launchers

- **Show Shelf Bubble** (`shelf_bubble`) opens the live, newest-first Shelf preview (up to 12 saved file, folder or text entries). A deliberate click keeps it expanded until outside-click, collapse or dismissal. It can be reopened even with no new drops.
- The built-in Quick Actions, Power Menu and legacy Floater panel use this action. Existing Shelf actions in those menus migrate once in place (explicit labels containing "full" remain unchanged); custom surfaces and other launchers keep their configured actions. The existing full-Shelf shortcut and action remain intact.
- Right-click a Shelf Bubble dock icon or surface row and choose **Open full Shelf**, or use the same action inside the expanded bubble. If the Shelf is empty or Floater/Shelf bubbles are disabled, the full Shelf opens instead.
- Assign **Show Shelf Bubble** in Shortcuts (direct or chord), Search Palette, QAP, or Pie Launcher; no new default key combination is imposed. Manual recall reuses the live provider, not a pinned snapshot. Automatic drop previews retain the existing timeout.

Windows acceptance: add both files and text, let the drop preview collapse, click Shelf in both menus and drag each type into a compatible target. Dismiss the bubble, reopen without another drop, confirm it stays expanded while reading, and click outside to collapse. Verify right-click and the footer open the full Shelf, existing custom actions still work, and pinning a collection does not replace the live recent-items preview. Verify empty Shelf and disabled bubble-source fallback. Native Windows execution remains required.
