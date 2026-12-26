# Quick Capture → Obsidian (Phases 1–2)

## One Quick Note window and one save engine

- **Win+A — Quick Note / Simple Capture.** Opens a resizable floating QuickNote. Without saving it remains a scratchpad; it can be hidden, minimized, restored, resized and used with drag-and-drop. **Enter** inserts a newline and **Tab** inserts a literal tab; it does not save simply by pressing Enter.
- **Ctrl+S (inside QuickNote):** Appends to the shared `Inbox.md` at the configured **Simple Capture** destination (Unified Assist or Obsidian). **Closes the Quick Note after a successful save by default.** To keep it open, uncheck **Close Quick Note after saving to Inbox** in Quick Capture settings → Simple capture. When kept open, pressing Ctrl+S again with the same content and destination skips the duplicate; editing then saving appends a new entry without overwriting the old one. Short one-line notes (up to 160 characters without attachments) become Markdown tasks (`- [ ]`); longer/multiline content becomes a timestamped note section. Failed saves always keep the editor open.
- **Ctrl+Shift+S (inside QuickNote):** Opens the searchable AHK QuickAdd choice picker. Type to filter, press **Down** or **Tab** to focus the selected result, use **Up/Down** to navigate, and **Enter** to run it. QuickNote closes only after a verified successful template save; an unconfirmed save keeps the original editor and local backup.
- **Ctrl+Shift+X:** Copies the note text to the clipboard and closes it (the previous QuickNote copy-and-close behavior). **Ctrl+Plus / Ctrl+Minus**, mouse-wheel scrolling, drag-and-drop, hide/show and tray restore continue to work. **Esc** minimizes the QuickNote rather than discarding it.
- **Win+Shift+A — Advanced Capture.** Remains a separate full editor with selected text, clipboard, Explorer files, screenshot and optional QuickAdd routing. **Ctrl+Enter** saves; **Esc** cancels.
- The Win+A editor and Advanced Capture share the same Markdown save engine and configured folders, but preserve separate Simple and Advanced destination settings. Source context is captured before the editor takes focus. Older unsaved QuickNote windows are not automatically migrated.

## Docked Scratchpad

- **Scratchpad** is a separate shared action owned by Quick Capture Inbox. Assign it in Floater, QAP, Pie, or Hot Corners (Left Middle / Right Middle for mouse-edge activation); an optional shortcut is available in Unified Assist Settings. No default shortcut or Hot Zone is overwritten.
- Right-click inside a Quick Note and choose **Dock as Scratchpad**. The same native editor becomes a full-height panel on the cursor's monitor (right by default, left when invoked near the left edge).
- If a Scratchpad already exists, choose **Append to Scratchpad**, **Swap with Scratchpad**, or **Cancel**. Append retains the incoming note's selected source text and file references as visible text. Swap keeps the previous scratchpad as a separate floating note.
- Right-click the docked editor to **Undock to Quick Note**, **Pin Scratchpad / Unpin Scratchpad**, or **Check Spelling**. The latter is available in both note modes and uses the existing Windows spelling review directly against selected text (or the entire editor), without clipboard-based replacement. A changed or closed note is not overwritten.
- Moving away hides the panel after a short delay when not typing, pinned, or reviewing spelling/QuickAdd. Escape and the window close button hide the scratchpad instead of destroying it. Reinvoke the action to show the same window.
- Draft text is saved separately to `%LOCALAPPDATA%\UnifiedAssist\Scratchpad.txt` and restored on first use after a restart. It is not an Inbox entry. Existing Ctrl+S, Ctrl+Shift+S and copy-and-close retain their explicit-save/close semantics; a successful close clears the local draft. Undocking also removes the docked draft because the content remains in the floating note. Only draft text is restored across restarts, not transient capture source metadata or pin state.
- **Settings → Quick Capture settings → Scratchpad** (also accessible through the Scratchpad right-click menu): width 200–1000 physical px (default 350), edge Auto/Left/Right, auto-hide on/off (default on), hide delay 100–5000 ms (default 500), and pin by default (default off). Saving applies geometry and behaviour to the current panel. Pin/Unpin in the context menu changes the current session, not the saved default. Activation dwell and zone selection remain in Hot Corners settings.
- Windows smoke test: map Scratchpad to Left/Right Middle Hot Zones, reveal/type/hide/reveal, restart and restore, append/swap/cancel, undock, pin/unpin, spell-check a selected word and the full note, verify clipboard unchanged, save to Inbox/QuickAdd, and verify ordinary Win+A notes still work. Check mixed-DPI/negative-origin monitors and fullscreen suppression.

## Independent capture settings and shared folders

**Shortcuts:** Win+A opens Simple capture and overrides Windows Quick Settings while Unified Assist is running. Win+Shift+A opens Advanced capture. Old built-in Win+Alt+I / Win+Alt+Shift+I shortcut defaults migrate automatically; explicitly customized shortcuts are preserved.

Set your default destination and folders once in **Unified Assist Settings → Module options → Quick Capture settings...**, via **Quick Capture destination...** in the tray menu, or through **Destination...** in the detailed **Win+Shift+A** capture window. The floating Win+A QuickNote intentionally has no settings control; use Unified Assist Settings.

| Setting | Purpose |
|---|---|
| **Simple capture default** | Select Unified Assist or Obsidian; set a dedicated vault-relative subfolder (e.g., `Inbox\\Simple`), plus automatic selected-text and Explorer-file inclusion. |
| **Advanced capture default** | Select Unified Assist or Obsidian; set a different vault-relative subfolder (e.g., `Inbox\\Advanced`), plus selected-text, files, clipboard and screenshot defaults. |
| **Unified Assist Inbox folder** | Any selected absolute local or UNC path. Defaults to `Documents\UnifiedAssist\Inbox`. |
| **Obsidian vault folder** | An existing local vault containing `.obsidian`. |
| **Obsidian destination folders** | Configured separately on the Simple and Advanced tabs. The vault itself is shared. Both start at the previous `Inbox` destination until changed. |

The **Simple capture** and **Advanced capture** tabs now each contain their own Obsidian folder, while **Folders & QuickAdd** owns the shared vault path and CLI. For example, Simple can save to `<vault>\\Folder_A` and Advanced to `<vault>\\Folder_B`. Both folders are discovered by the embedded and standalone Inbox viewers; duplicate paths are indexed once. Both destinations' configured folders are remembered when switching defaults. If the active destination cannot be written, saving fails visibly and does not silently redirect a capture. An unavailable Obsidian destination for one mode does not block the other mode's local Inbox. Settings are stored in `Documents\UnifiedAssist\QuickCapture.ini` and are backward-compatible with the earlier settings format.

Advanced captures, QuickAdd backups and rich captures remain individual `Capture-YYYYMMDD-HHMMSS-ms-random.md` files written in BOM-free UTF-8, with YAML frontmatter. Only QuickNote Ctrl+S uses the shared `Inbox.md`. Saved screenshots live in the selected Inbox's `_attachments` subfolder.

## Inbox compatibility

- Original daily `Inbox-YYYY-MM-DD.md` and saved Sticky Notes remain untouched and readable. Ctrl+S appends to one `Inbox.md`, using daily headings to group short tasks and longer note sections.
- Standalone and embedded viewers read legacy captures, individual captures and shared `Inbox.md` from the original local Inbox, configured Unified Assist folder and **both** Obsidian capture folders (when accessible).
- Floater's today counter includes new captures in both destinations.
- Moving to a **different** folder later does not automatically move or index previous custom folders; files remain where they were saved.

## Global native QuickAdd chooser (Win+C)

**Win+C** launches/opens the configured vault, restores any hidden or minimized
Obsidian window, activates it, and then launches its own **QuickAdd: Run** picker
with `Obsidian.com vault=<vault> command id=quickadd:runQuickAdd`.
QuickAdd owns the choice list, prompting, title/body fields, and template properties.
No AHK copy of the native form is created. The shortcut is editable in
**Unified Assist Settings → Shortcuts** and uses a keyboard-hook binding to
override Windows' Win+C while Quick Capture Inbox is enabled.

The vault and CLI executable are shared with the existing QuickAdd integration.
When either is missing or unavailable, a visible error is shown; the shortcut
does not silently open an AHK picker or type keystrokes into another window.
Win+A (existing QuickNote save), Win+Shift+A (Advanced Capture), and
Ctrl+Shift+S (QuickNote's original AHK QuickAdd workflow) are unchanged.

**Windows smoke check:** from another app with Obsidian running, hidden,
minimized, and closed, press Win+C. Confirm it opens/activates the configured
vault and shows the QuickAdd choice picker; select
a template and verify its native prompts. Also check a closed Obsidian app,
missing CLI/vault, and a customized Win+C binding. This UI integration has
not been runtime-tested by repository-only changes.

## Phase 2 — QuickAdd CLI workflows

**Setup**: Install Obsidian with a current **1.12+ installer**, enable **Settings → General → Command line interface**, and enable the **QuickAdd community plugin** in your target vault. QuickAdd CLI handlers require Obsidian **1.12.2+**. On Windows use **Obsidian.com**, not Obsidian.exe. QuickAdd's latest `quickadd:list`, `quickadd:run` and `quickadd:run-template` handlers are used directly.

**Configure once:** In **Unified Assist Settings → Module options → Quick Capture settings** (or Detailed Capture → Destination...), select the Obsidian vault even if Unified Assist remains the default capture destination. The optional CLI executable defaults to `%LOCALAPPDATA%\Obsidian\Obsidian.com`. If you have multiple vaults with the same folder name, enter Obsidian's specific vault name/ID. Leave the template folder blank to use Obsidian's configured core Templates folder (or `_System\_Templates` when present), or enter your vault-relative templates directory.

**Run a workflow from QuickNote (Win+A):**
1. Type or drop text in the floating QuickNote editor.
2. Press **Ctrl+Shift+S** and search the existing QuickAdd choices or vault templates.
3. Select a choice. The note is backed up to the configured Unified Assist local Inbox, then the QuickAdd CLI executes in the background.
4. On a **verified created/changed** result, the note window closes if its text has not changed. If the CLI fails, times out or returns an ambiguous result, the note remains open and the backup is retained. **Ctrl+S** is always the direct Simple Capture save instead.

**Run QuickAdd from Advanced Capture:** Open **Win+Shift+A**, choose a workflow using **Choose QuickAdd...**, then save with **Ctrl+Enter**. Advanced Capture retains its existing screenshot and backup behavior. Its picker can also return to **normal save**.

**Choice payload:** The picker uses a fixed `value` input variable; no separate mapping field is needed in AHK. Configure your workflow's placeholders and destination in Obsidian QuickAdd itself.

**QuickAdd variables supplied:** `value`, `body` (full captured text), `title` (first line of the typed note), `app` (source executable), `window` (source title), `folder` (source folder) and `captured` (timestamp). For direct vault templates, `value` supplies the note title as expected by `quickadd:run-template`; `body` retains the full text.

**Safety and outcomes:** The bridge requests `verify=true` and uses the CLI's `verified` and `effect` fields. On a confirmed `created` or `changed` result, the original text-only backup is **moved to `Documents\UnifiedAssist\QuickAddArchive`**, not deleted: a template may use only part of the input. Errors, missing QuickAdd inputs, `unchanged`, unknown effects and timeouts retain the backup in the configured local Inbox. No automatic retries are performed because they could duplicate content. If you include a screenshot, the PNG and its backup note are retained in the local Inbox; the QuickAdd choice receives text only. A QuickAdd workflow requiring an active Obsidian note is rejected in the selector because the external capture does not have a reliable current-note context. Choose a vault-relative target in QuickAdd instead.

**Navigation:** The existing Unified Assist action picker (Action Palette, QAP, Pie and other mapped surfaces) now includes **Open Obsidian Vault**, **Open Last QuickAdd Result** and **Open QuickAdd Capture Archive**, using Obsidian's official `obsidian://open` URI for the first two and Explorer for the archive. The latter works only when QuickAdd returned a verified result with a destination file during the current AHK session.

**Keyboard capture behavior:** Win+A opens the floating QuickNote without contacting the Obsidian CLI. The CLI is used only for the explicit Ctrl+Shift+S action. Win+Shift+A remains Advanced Capture and only invokes QuickAdd when a choice is selected. All non-QuickAdd captures use the configured mode-specific folder. The old standalone Simple Capture popup and the Shift+Alt+Enter QuickNote shortcut are no longer active.

**Focused validation:** `1- Running/Tests/QuickCapture.Tests.ps1` covers settings preservation, shared Inbox routing/content, QuickAdd output parsing, local vault template discovery and capture payload formation. Windows integration still requires a smoke test of the CLI, choice list, noninteractive template run, failure backup and LiveSync behavior.

References: [QuickAdd CLI](https://quickadd.obsidian.guide/docs/Advanced/CLI/), [QuickAdd Capture](https://quickadd.obsidian.guide/docs/Choices/CaptureChoice/), [Obsidian CLI](https://obsidian.md/help/cli).

## Reliability boundaries and validation

- Native password edits are excluded from selected-text copy. Existing clipboard content is preserved and restored.
- Screenshot capture uses the existing GDI+ library (no synchronous PowerShell process); PNG encoding only occurs after saving.
- Saving uses new filenames and a temporary-file handoff, with no overwrite of existing notes.
- Run `1- Running/Tests/QuickCapture.Tests.ps1` on a Windows machine with AHK v2 and smoke-test Win+A, Ctrl+S, Ctrl+Shift+S, Ctrl+Shift+X, Tab insertion, Ctrl+Plus/Minus, multiple floating notes, Win+Shift+A, failure backups, screenshot and LiveSync ingestion. Windows runtime and LiveSync testing are not established by source-level checks alone.
