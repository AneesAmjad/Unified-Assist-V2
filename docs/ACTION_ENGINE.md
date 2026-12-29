# Shared action engine

QAP, the pie launcher and the action palette share `actionEngine.ahk` for context capture, action metadata, availability and invocation. Each interface keeps its own action list, ordering, labels, icons and layout. Adding an action to QAP does not add a pie slice.

The existing `UA_GetActions()` catalog and `UA_ExecuteAction()` API remain compatible with hotkeys and diagnostics. Launcher invocation uses `UA_Action_Invoke(key, context)` to check availability and restore the original source window before calling existing handlers. Closed or replaced source windows are rejected. Existing module enablement remains authoritative.

## Context and rules

Context includes hwnd, process ID, exe, class, title, folder, invocation, UA context and Explorer selection paths/count. Selection capture does not touch the clipboard. Selection is currently supported for Explorer shell windows, not Everything or file dialogs. Existing handlers still read the selection when they run.

QAP `when` rules retain their existing semantics. Additional rules can be entered in QAP.json:

```json
{
  "type": "ua_action",
  "label": "Add selected PDFs to Shelf",
  "action": "shelf_add",
  "when": {
    "all": [
      {"context": "explorer"},
      {"selectionMin": 1, "extensions": ["pdf"]}
    ],
    "not": {"folder": "Archive"}
  }
}
```

Rules support `all`, `any`, `not`, `selectionMin`, `selectionMax`, `extensions`, `folder`, plus existing context/exe/class/title/invocation fields. Fields combine with AND. Arrays of field values combine with OR. Extensions omit the leading dot; all selected paths must match. Folder and title use case-insensitive substring matching. Other string fields use case-insensitive exact matching. Empty `any` is false.

## Separate presentation

QAP uses `Documents/UnifiedAssist/QAP.json` with submenus and providers. Explicit unavailable UA actions are disabled; the automatic ua_actions provider omits unavailable actions. The palette also omits unavailable actions.

The pie continues to use UA_Pie_Config Items and its own size/radius/style settings. Each item may have an optional lowercase `when` map using the same rule language. Labels and icons remain per-slice overrides. Missing labels use the shared action name. Slices retain their positions; an unavailable slice describes its reason in the tooltip and cannot execute. No automatic sorting or synchronization with QAP is performed.

Use Tray > Quick Access Popup > Inspect Current Context to inspect the currently focused source window. Reopen the menu to refresh captured context after changing selection or window.

## Shared providers (phase two)

`providerEngine.ahk` owns built-in providers, the callback allowlist, item execution, caches and window history. It initializes independently of QAP. Disabling QAP does not disable provider access for the pie or palette.

Available providers: `current_folder`, `clipboard_queue`, `recent_folders`, `recent_files`, `open_windows`, `recent_windows`, `running_apps`, `favorite_folders`, `common_folders`, `drives`, and `ua_actions`.

Call `UA_Provider_Get(Map("provider", "recent_folders", "limit", 5), context)` to get an array of item maps. Provider results have no automatic presentation wrapper. Each consumer chooses wrapping, flattening, limit and layout. A limit of zero means unlimited. Recent providers also accept `recentLimit` (default 10). Favorites accept a `favorites` array; outside QAP their default is script folder, Desktop and Documents. QAP passes its own settings to retain its existing configuration.

Recent files/folders and running applications are cached for 30 seconds per request. Other built-ins run against the current context. Cached results are copied recursively before delivery; truncating or editing one result does not affect another interface. `UA_Provider_Invalidate()` clears shared caches. QAP reload also invalidates them. Window activation verifies both HWND and the captured process ID.

Custom integrations use `UA_Provider_Register(name, callback, cacheMs := 0)` and `UA_Item_RegisterFunction(name, callback)`. Provider callbacks receive `(context, request)` and must return an array. Only opt into caching for context-independent providers. Existing `UA_QAP_RegisterProvider`, `UA_QAP_RegisterFunction`, `UA_QAP_GetProviderItems` and `UA_QAP_ExecuteItem` remain compatibility wrappers. Registered QAP functions are also available to other consumers; no arbitrary function names are executed.

### Palette sources

Type these prefixes into the action palette:

- `@folders` — palette favorites and recent folders.
- `@windows` — recent windows, excluding the source window.
- `@files` — recent files.
- `@queue` — queued paths.

Append text to filter, for example `@windows firefox`. Normal queries continue to search actions. Provider data is fetched once per source per palette opening, then filtered locally. Reopen to refresh. `UA_AP_Sources` in actionPalette.ahk is the palette's independent source configuration. Duplicate labels and column sorting retain the correct execution target through a hidden row ID.

### Pie providers, rings and display options

Keep the existing uppercase Action/Label/Icon items, or use the same lowercase item maps as QAP. Add a provider item to `UA_Pie_Config["Items"]` to create a single fixed slice whose results appear in a submenu:

```autohotkey
Map("type", "provider", "provider", "favorite_folders", "label", "Places",
    "limit", 6, "favorites", ["{desktop}", "{documents}"])
```

Providers default to eight results in the pie. Empty providers retain their slot with a `No available items` tooltip. Nested `submenu` items also work. Provider contents may change, while the configured parent slice stays in place. Existing default slices have not been changed.

For multiple rings, set the optional `Rings` array in the pie configuration; each entry is an array of slice definitions. When present, it replaces the single `Items` ring for rendering. Keep `Items` for compatibility with existing settings:

```autohotkey
UA_Pie_Config["Rings"] := [
    UA_Pie_Config["Items"],
    [Map("type", "provider", "provider", "favorite_folders", "label", "Places"),
     Map("type", "provider", "provider", "recent_windows", "label", "Windows", "limit", 6)]
]
UA_Pie_Config["Options"] := Map("skin", "Minimal", "textSize", 11, "enableTooltip", true)
```

`Options` overrides Radify display options for the pie only. These settings can be edited in the Pie Menu Editor and saved in Pie.json. QAP.json and palette sources remain independent.

### Validation

Manual smoke checks: verify cache isolation, limits, dispatch, context gates, palette searches, QAP compatibility and nested menu cleanup.

## Configuration editors and workflows (phase three)

Open **Tray > Quick Access Popup > Edit QAP** or **Tray > Modules > Edit Pie Menu...** after reloading Unified Assist.

Both editors use the same item editing components, with independent drafts and files. QAP edits QAP.json; pie presentation is stored in Pie.json in the UnifiedAssist configuration directory under Documents. Pie saving excludes hotkeys and module enablement. Existing script-based pie defaults are used until Pie.json exists. Invalid pie files leave the script defaults intact and produce a diagnostics entry.

Choose actions, providers or registered functions from the Action/source dropdown. Edit labels, icons, arguments, working folders, provider limits and favorites. QAP also exposes icon size, spacing, provider limits and recent-entry limits. The pie editor has ring and slice ordering plus slice/center size, radius, skin, text size and tooltips. Add selects the current ring or submenu as the parent; Up/Down reorder; Indent moves an item into the preceding submenu; Outdent moves it to its parent's level. A ring cannot be saved empty.

Edits remain in a draft until **Save & Apply**. Selecting another item retains edited fields in the draft. **Cancel** discards it. Writes use a temporary file and replacement; newer runtime or external-file changes are detected to prevent overwriting them.

### Context rules and preview

Select an item and open **Context rules...**. Add conditions for app, class, context, title, folder, invocation, file extensions and selection counts. Choose All (AND), Any (OR), or No condition (NOT), then **Build Visual Rules** and **Apply Rules**. The advanced pane retains existing nested rules until explicitly replaced. Text alternatives are comma-separated; extensions omit the dot.

**Preview availability** shows the captured source and explains disabled items, failed conditions, excluded parents and action availability. Provider previews show the number of available entries. It does not invoke actions, send keys or run workflow steps. A custom provider callback is expected to be read-only, as with normal menu building. To change the preview target, use **Capture context in 3s**, switch to the desired source window, and wait for the editor to return. Context remains a snapshot until recaptured.

### Parameters and workflow steps

For a registered function, enter arguments as a JSON array and optionally enable Pass context to function. Program arguments remain text. String arguments accept `{folder}`, `{hwnd}`, `{exe}`, `{title}`, `{scriptDir}`, `{desktop}`, `{documents}`, `{selectedFile}` (first selected path), and `{selectionCount}`. Quote path placeholders appropriately when composing program arguments. Function arrays pass paths as separate arguments without requiring shell quotes. This builds on the existing registered-function mechanism; it does not allow arbitrary unregistered function execution.

Choose item type **workflow**, apply it, select it and use **Add** to create its ordered steps. Steps can be actions, programs, keystrokes, registered functions, or nested workflows. Providers and submenus are presentation structures and cannot be workflow steps. Workflows support 1–32 steps per level and at most eight nested levels.

Every workflow requires a confirmation before it runs. Cancel runs no steps. A failed or unavailable step stops later steps; completed steps are not rolled back. Steps share the original captured context, with no automatic output chaining or undo. Individual non-workflow items can also opt into confirmation. Preview never asks for workflow execution approval because it never runs the steps.

Manual smoke checks: verify drafts, cancellation, persistence, separate configurations, visual rules, previews, conflicts, workflow confirmation and failure handling.

## QAP hybrid menus and simplified editor

- QAP keeps its existing top-level `items` as the **Default · context-aware** menu. Existing `QAP.json` files (version 1) remain valid. Optional `menus` contains individually named `{id,label,items}` collections, each using the same context rules, providers and item executor. Named menus do not automatically clutter the default menu.
- In **QAP Editor**, use the menu selector at the top to edit Default or a named menu. **New menu**, **Rename**, **Duplicate** and **Delete** operate on named menus; the default cannot be renamed or deleted. Each menu has its own item tree, with shared item types and providers.
- Every named menu appears in **Unified Assist Settings → Shortcuts** as **Open QAP: [name]** and can receive its own independent hotkey. Named menus are registered through the existing Settings shortcut registry and respect its conflict checks. The executable function `UA_QAP_ShowNamedMenu` is registered in the shared action engine and accepts one string argument (the menu ID), so Pie/Floater/QAP can invoke it as a normal function item without cloning the menu's actions. Preserve the menu ID across renames so bindings remain stable.
- The editor displays human-readable item types and only shows controls relevant to the selected action. An unlabeled provider is named **Dynamic: [provider]** in the tree, rather than displaying `[provider]`.
- **Keyboard shortcut** (new canonical type `shortcut`) accepts both `Ctrl+H`, `Ctrl+Shift+T` and AHK key syntax `^h`. It first restores/activates the original captured window and then sends the key chord. **Type text** (type `text`) explicitly sends literal characters. Older `send` items remain readable: shortcuts are normalized, and legacy plain text continues to work. Saving one of these legacy items via the editor converts it to the explicit selected type. Validation rejects arbitrary words entered as keyboard shortcuts.
- **Apply Item** only updates the in-memory draft; **Save & Apply** persists all default/named menu changes and synchronizes shortcuts. Context preview remains read-only and menu-specific.

Native Windows verification is still required for GUI selection, native key delivery (especially Firefox Ctrl+H and Ctrl+Shift+T), named hotkey binding, and stale configuration preservation. The targeted tests cover parsing, config validation, default/named isolation and field visibility; they do not send real keystrokes.

## Ownership and streamlined editing (November 2026)

The existing architecture is retained; no feature, launcher, or Floater surface is removed.

| Responsibility | Owner |
| --- | --- |
| Built-in action keys/names/context and execution | `actionEngine.ahk` |
| Enable/disable and action-to-module map | `moduleManager.ahk`, registered in `Unified-Assist-v2.ahk` |
| Dynamic entries (windows, files, applications) | `providerEngine.ahk` |
| Executable item types and context rules | Shared item dispatcher/validation |
| Shortcuts, conflicts and bindings | `settings.ahk` and launcher-specific binding settings |
| Floater gestures, layout and visual surfaces | Existing Floater-specific modules |
| QAP/Pie presentation and menu contents | `launcherEditor.ahk` and their existing configurations |

**Action picker:** `UA_Action_ListForPicker(query)` reads `UA_GetActions()`, derives ownership directly from the module manager's existing map, and reports module enabled state. `UA_QI_SelectBuiltIn(callback, ownerHwnd, selectedKey)` is a single searchable picker reused by Floater/Hot Corners, QAP and Pie editors. Selection changes only the caller's draft. The picker does not run any action or maintain its own action list.

**Configuration semantics:** QAP/Pie retain their existing transactional `Save & Apply` and disk-change checks. Floater's focused editors now take a section snapshot on open and reject stale writes to that same section. Different Floater sections can still be edited independently; Cancel discards draft edits. All existing panels, menus, gestures, bubbles, sources and appearance options remain available.

**UI:** Floater settings groups its existing entry points under Interactions, Surfaces & Actions, Bubbles & Sources, and Appearance. QAP retains the default context-aware menu and independently callable named menus; the action picker supplements its existing advanced item field rather than narrowing supported item types.

**Testing:** Manually verify catalog lookup, ownership, disabled-module reporting, concurrent edits and existing surface/bubble behavior on Windows.

## Launcher entry points, editor ownership and utility scope (November 2026)

### Distinct interaction models

| Surface | Primary job | Why it is not a duplicate |
| --- | --- | --- |
| Action Palette | Search-first command discovery | Best for finding an action by name or shortcut |
| Quick Access Popup (QAP) | Context-aware cascading menu | Best for a compact, structured menu whose items vary by app/context |
| Pie Launcher | Radial selection | Best for fast pointer-driven selection around the cursor |
| Floater | Persistent draggable hub, surfaces and bubbles | Best for ongoing desktop access, drag/drop and status |
| Hot Corners | Edge-triggered invocation | A trigger mechanism, not another menu/editor |

These surfaces intentionally reuse the same action catalog, item dispatcher, provider engine and built-in action picker. Their layouts and menu structures remain owned by their respective modules.

### Alternate entry points versus duplicate implementations

- QAP can be edited from its tray submenu or its in-menu edit action. Both open the same QAP editor and write the same QAP configuration.
- Floater settings can be opened from the tray or from the duck. Both open the same settings editor and write the same Floater configuration.
- Action Palette, QAP, Pie and Floater may all invoke the same built-in action. These are alternate access routes, not duplicated action implementations.
- The generic **Add item...** workflow remains for providers, submenus, workflows, shortcuts, literal text and custom commands. **Add built-in...** is a faster path to the same shared action catalog; it does not replace the advanced workflow.
- The editor commits the selected item's draft when selection changes and when Preview/Save is invoked. A separate Apply Item button is therefore unnecessary.
- Item-specific controls are shown only when relevant. Pie ring selection hides item-only fields and controls; selecting a slice restores them.

Do not remove an alternate entry point merely because it reaches the same editor or action. Remove it only when it opens the same surface in the same context without adding discoverability or accessibility.

### Lean editor responsibilities

- Floater settings: Quick Actions, Interactions, Surfaces, Bubbles & Sources, and Appearance.
- QAP/Pie editor: menu/tree structure and item editing remain together; context rules and availability preview remain available; item properties are progressively disclosed by item type.
- The built-in action picker remains the single source of action names, keys, module ownership and enabled state.
- Each editor commits only its owned configuration sections. Concurrent changes to the same section reject stale saves; unrelated sections remain independently editable.

### Diagnostics and multi-monitor behavior

- Diagnostics retains its bounded persistent journal, repeated-error aggregation, safe retry rules and detail copy/open actions. A filter now searches module, action, message, details and status.
- Floater implementation files are grouped under the Floater diagnostics owner; action/provider engine errors are identified separately. Hot Corners action exceptions are recorded instead of being tooltip-only.
- Floater popup placement uses the monitor work area of the anchor window and reflows on display/settings changes.
- Hot Corners resolves the monitor under the pointer and measures that monitor's own bounds. The same corner on another monitor is a separate dwell zone, including monitors with negative virtual-desktop coordinates.
- Mixed-DPI, hot-plug, sleep/resume and live pointer behavior still require manual Windows validation.

### Additional utility decision

Added two high-value multi-monitor actions using Windows' native one-shot shortcuts:
- Move Active Window to Next Monitor — Win+Shift+Right
- Move Active Window to Previous Monitor — Win+Shift+Left

No wrappers were added for common native commands such as Lock Workstation, Settings, Snipping Tool or Clipboard History. They already have direct Windows shortcuts and a wrapper would add another entry without new context, state or behavior. Re-evaluate additional actions only when they provide a meaningful capability beyond re-labeling a native shortcut.


### Display-only monitor power and Desktop Peek removal

- The custom Desktop Peek action was removed because its synthetic Win+, key-hold could leave the Windows key logically pressed and did not provide reliable behavior. Do not reintroduce a synthetic modifier-hold workaround; the native Windows shortcut remains outside Unified Assist.
- Turn Off Monitor sends WM_SYSCOMMAND / SC_MONITORPOWER with the display-off value. It temporarily requests ES_SYSTEM_REQUIRED, never ES_DISPLAY_REQUIRED, until the next physical keyboard/mouse event, then releases the request so normal Windows idle policy resumes. It does not call sleep or hibernation APIs.


## On-demand application recovery

Window Management owns four built-in actions. The shortcut registry provides
three configurable keyboard-hook bindings (no polling or automatic recovery).

| Action | Default shortcut | Behavior |
| --- | --- | --- |
| Force Close Active App | Ctrl+Win+Shift+Alt+F4 | Immediate from the shortcut; confirms from launchers |
| Resume Active App | Ctrl+Win+Shift+Alt+R | Explicit resume attempt on the original process |
| Restart Explorer | Ctrl+Win+Shift+Alt+E | Immediate from the shortcut; confirms from launchers |
| Open Resource Monitor | Unassigned | Native Windows diagnostic utility |

Running Programs retains confirmation for End Task and offers Resume for
selected processes. Its hidden row identifier keeps selected targets correct
after sorting. All recovery paths share process identity, protection, error
handling and native termination in appWindowActions.ahk; launcher recovery
does not try to activate a hung source window first.

**Resume setup:** obtain PsSuspend from
https://learn.microsoft.com/en-us/sysinternals/downloads/pssuspend .
Place the official PsSuspend64.exe (or PsSuspend.exe for 32-bit Windows) in
Documents\UnifiedAssist\Tools. Run it manually once to review and accept its
license. Unified Assist does not download the executable, search the current
directory, accept its license or elevate. If the tool is missing or the
process cannot be resumed, use Open Resource Monitor and its Resume Process
action. Resuming is not a fix for a deadlock or guarantee of application
responsiveness. Use it only for a process you intend to resume.

Force termination may discard unsaved work and close every window in the
target process. Critical processes, protected shell hosts and Unified Assist
itself cannot be targeted by ordinary recovery. Restart Explorer explicitly
targets the current desktop shell, waits briefly for Windows to relaunch it
and requests a new shell only if none has appeared. It requires a non-elevated
Unified Assist instance. A completely frozen Windows session may still
require Ctrl+Alt+Delete or other native recovery.

Windows validation: test against a disposable application, a deliberately
suspended test application, and a disposable Explorer session. Verify all
three configurable shortcuts, held-key repeat suppression, sorted selected
rows, launcher cancellation, missing helper, and access-denied behavior.

## Action Chains

Action Chains builds reusable sequential workflows from existing Unified Assist
actions. The core lives in `Modules/actionChains.ahk`; the editor is
`Modules/actionChainsEditor.ahk`. Chains reuse the shared action catalog,
module manager, provider/launcher availability checks, diagnostics and shortcut
registry; there is no second action or shortcut registry.

### Storage and catalog integration

Chains are stored in `Documents\UnifiedAssist\ActionChains.json` (through
`UA_GetConfigPath`) with schema version 1. Each chain has a stable
`action_chain_*` identity, name, optional description, enabled flag,
`stopOnError` flag and ordered steps. Each step references an existing action
key and stores enabled state, an optional delay in milliseconds and an optional
output-to-next flag. Limits are 200 chains, 64 steps per chain, 60,000 ms per
delay, 80 characters per name, 500 characters per description, and 8 nested
activation levels. Chain identities and step identities must match their
prefix patterns; `action_chain_stop`, `action_chains_settings` and reserved
non-prefixed keys are rejected.

Each saved chain is appended to `UA_GetActions()` as
`Action Chain: <name>` with global scope, and `Configure Action Chains` opens
the editor. Chains map to the **Action Chains** module in the shared module
manager, so disabling the module hides/blocks chains and cancels active runs.
Invalid configuration is reported in Diagnostics and blocks saving rather than
overwriting the file. Commits refresh action mappings, synchronize dynamic
shortcut bindings, clear the provider cache and clear the Action Palette source
cache.

### Shortcut and launcher behavior

`UA_Chain_RegisterShortcuts()` runs from `UA_Settings_Define()`, so saved
chains are ordinary bindings in Settings > Shortcuts and support direct keys,
chord bindings and application exclusions through the existing registry.
Chain shortcut callbacks use the `$` prefix like External Run, preventing
synthetic Send keystrokes from retriggering a chain. Adding, renaming or
deleting a chain updates bindings and labels; restored shortcut conflicts are
cleared with a diagnostics entry. `Stop running action chain` is a configurable
global binding and is also exposed in the tray/menu paths; it is unassigned by
default. Because chains are in the shared catalog, QAP, Pie, Floater, Action
Palette, launcher pickers and shortcut/chord paths invoke them through the same
availability and dispatch rules as other actions.

### Execution semantics

`UA_Chain_Run(key, context)` runs enabled steps one at a time in saved order.
The first step waits for the previous action to return before starting. When
no explicit context is supplied (for example a shortcut or launcher entry that
uses the normal action dispatcher), the source window/context is captured
before execution; steps share that captured context so focus restoration and
selection-based actions keep their original target. Steps are dispatched
through `UA_Action_Invoke(..., rawResult := true)` and the raw-result helper in
`actionEngine.ahk`, preserving existing action handlers and diagnostics.

- **Errors:** a step returning `0` or raising an error is a failure. With
  `stopOnError` enabled the chain stops and returns false; otherwise the failure
  is diagnosed and later steps continue. Handlers that do not return a boolean
  success result are treated as successful, matching legacy behavior.
- **Delays:** an enabled step's `delayMs` runs after that step completes and
  before the next step starts. Delays sleep in short slices and poll the run's
  cancellation flag.
- **Cancellation:** each active run has a cancellation token. The stop binding
  (`UA_Chain_CancelAll`), a targeted `UA_Chain_Cancel(key)` or disabling the
  module marks runs cancelled; the chain stops at the next boundary (between
  steps, during a delay or after the current action returns). A cancellation
  cannot interrupt a blocking action or native dialog already in progress.
- **Output handoff:** when a successful step has `outputToNext` enabled and the
  clipboard sequence changed during that step, non-empty clipboard text is
  captured. Before the immediately following enabled step runs, the text is
  placed back on the clipboard only when that step is a recognized
  clipboard-text consumer (`clipboard_append`, `paste_as_file_desktop` or a
  Text Cleanup preset). If the next enabled step is not compatible, the
  output is ignored. Disabled steps and step delays do not break the pairing.
  File-list clipboard formats are not captured.
- **Recursion and duplicates:** the active-run stack rejects a chain that is
  already active, rejects re-entry into the same chain, and enforces the
  maximum depth. Different chains may nest sequentially up to that depth. A
  separate external trigger of another chain during a delay is not blocked.
- **Diagnostics and notices:** chain load/validation/shortcut failures and
  failed steps are recorded under the Action Chains module. User-facing status
  uses tooltips/notifications; the executor has injectable hooks for
  deterministic isolated tests.

The executor is intentionally synchronous and extensible: future conditions,
variables or scheduling can wrap or filter the ordered enabled-step list
without replacing the registry, availability or dispatch layers.

### Editor

Open **Tray > Action Chains...** or invoke `Configure Action Chains`. The
editor works on a draft copy of the saved chains. It supports New, Duplicate,
Delete, rename, description, enabled and stop-on-error editing, Save changes,
Revert, Run saved chain and Close. New and duplicated chains receive unique
draft names; names can be edited afterward, and validation runs again on save.

Select a chain to edit its steps. **Add step...** opens the shared built-in
action picker; steps can be removed, enabled/disabled, assigned a delay,
configured for output-to-next, moved with Up/Down, or reordered by dragging
rows. Selecting or reordering rows keeps the selected step in sync. The editor
shows a hint when output-to-next has a compatible or incompatible next enabled
step. Save commits through the shared transaction path; a corrupt
`ActionChains.json` disables edits until repaired. Dirty close/Revert/Delete
prompt for confirmation. **Run saved chain** runs the saved definition using
the context captured when the editor opened and does not include unsaved
edits.

Isolated coverage lives in `Tests/ActionChains.Tests.ahk` (validation,
persistence, catalog/mapping/shortcut synchronization, execution ordering,
errors, delays, cancellation, output handoff, recursion/duplicate/depth guards
and identity helpers). GUI rendering, drag-and-drop hit testing, real shortcut
and chord dispatch, focus restoration, clipboard integration and cancellation
during blocking actions require manual Windows smoke testing.

## QAP context panel

`Modules/qapPanel.ahk` adds an always-visible, non-activating panel owned by
the Quick Access Popup module. It renders one QAP menu — the context-aware
Default menu or any named menu — as buttons or a list, filtered against the
current foreground window. It is a presentation surface, not a second action
registry: content, `when` rules, providers and editing remain QAP's, through
`UA_QAP_MenuById`, `UA_Context_Matches`, `UA_QAP_GetProviderItems`,
`UA_QAP_BuildMenu` and the shared item dispatcher.

- **Open/close:** Tray > Quick Access Popup > Toggle Context Panel, or the
  `qap_panel` binding in Settings > Shortcuts (unassigned by default). The
  header × hides it. Visibility, source menu, layout and position persist in
  `Documents\UnifiedAssist\QAPPanel.json` (schema version 1), separate from
  QAP.json so panel writes never conflict with the QAP editor's stale-save
  checks. Disabling the QAP module destroys the panel.
- **Context refresh:** the existing provider-engine foreground hook
  (`EVENT_SYSTEM_FOREGROUND`) triggers a coalesced rebuild on app switches;
  QAP configuration reloads also rebuild it. When a Unified Assist window
  takes focus, the last external app is kept via the provider MRU list. The
  panel never activates itself (`WS_EX_NOACTIVATE`), so `send`/`shortcut`
  items still reach the app you are working in; dispatch reuses the captured
  context and its HWND/PID validation.
- **Per-context customization:** use the existing QAP editor and its visual
  context rules. Items whose `when` rules fail for the active app are omitted;
  unavailable `ua_action` entries render disabled with the reason as tooltip.
- **Hybrid submenu rule:** a submenu whose visible children are all executable
  leaves (at most six) is inlined as a labelled group; larger or nested
  submenus stay one button that opens the native QAP submenu. Providers expand
  through the normal QAP provider path; small labelled providers become
  groups, large ones a submenu button. A `maxRows` cap (default 12, range
  3–40) truncates whole rows and appends a More… button opening the full
  native menu for the captured context.
- **Layout:** right-click the panel for the source-menu picker, grid/list
  switch, Edit QAP and Reset position. Drag by the header; positions clamp to
  the monitor work area and are remembered.

Isolated coverage lives in `tests/QapPanel.Tests.ahk` (config validation and
fallbacks, menu resolution, rule filtering, the hybrid submenu/provider rules,
row cap and clamping). Panel rendering, dragging, focus behavior and native
submenu popups require manual Windows smoke testing.
