# Explorer context menu (classic Windows shell)

Unified Assist can register its file/folder actions for the **current Windows user** using native registry entries. No admin privileges or Explorer extension DLLs are required.

## Installation

1. Update the AHK scripts and start `1- Running/Unified-Assist-v2.ahk`.
2. In the Unified Assist tray menu, open **Settings > Install Explorer commands...**.
3. Right-click a file, a folder, or an empty area inside a folder. On Windows 11, choose **Show more options > Unified Assist**.

**Remove:** Tray > Settings > Remove Explorer commands...

The installed registrations live only under:

- `HKCU\Software\Classes\*\shell\UnifiedAssist`
- `HKCU\Software\Classes\Directory\shell\UnifiedAssist`
- `HKCU\Software\Classes\Directory\Background\shell\UnifiedAssist`

This is a static classic shell menu using `MultiSelectModel=Player` for batch commands (legacy Explorer limit: **up to 100 selected items**). Paste as File accepts one destination folder. Windows can launch the registered command separately for each selected path; Unified Assist gathers those paths briefly, removes duplicates, and executes the selected action as one batch. Existing WinRAR, ZIP and archive operations are not registered. Unpack Folder Contents moves each selected folder's immediate children to its parent; it does not extract an archive.

The Explorer command launches `ExplorerShellBridge.ahk`, which sends the selected path and a fixed action identifier to the running Unified Assist process. It starts Unified Assist if necessary. Stateful features (Shelf, Clipboard Queue) and folder operations remain owned by the existing modules; no parallel implementations are introduced. Multi-folder Tree View combines output in a single window; Simplify Structure keeps its existing batch preview and validation. Create Folder & Move Selection requires files/folders with one shared parent (it creates a sibling folder), while Move to Existing Folder supports different source locations. Both actions validate name collisions before moving anything.

**If scripts are moved or the AutoHotkey interpreter path changes:** use **Install Explorer commands...** again to refresh the stored command paths. **If a command fails:** check that the corresponding module is enabled and confirm the selected path still exists.

This integration has not been runtime-tested on a Windows machine.

## Additional commands (PR #14)

| Explorer surface | Commands |
| --- | --- |
| Files | Create Folder & Move Selection, Move to Existing Folder, Copy File Names |
| Selected folders | Same three commands, plus Paste as File, Git Sync... |
| Folder background | Paste as File, Git Sync... |

**Paste as File** reuses the existing Desktop action with the clicked directory as an explicit destination. Text becomes a timestamped `.txt`; an image becomes a timestamped `.png` (image takes precedence when both exist). The existing Desktop action still defaults to Desktop. Names are automatically made unique; no files are deliberately overwritten. Paste as File requires only one destination folder; it does not write one file to every selected folder.

**Copy File Names** copies the base names of all selected files/folders (one per line) without their parent paths; duplicate file names from different directories are preserved. It does not read or modify file contents.

**Git Sync...** syncs the selected folder(s) or current folder background repository using the optional Git Sync module. It requires **Git Sync** to be enabled in Tray > Modules (otherwise it shows the enable reminder). One folder runs an interactive single-repo sync; multiple selected folders are treated as one batch. It does not open the status dialog; use Tray > Git Sync > Status... or the Action Palette for status, saved repositories and Sync All. The folder background verb uses `%V`, the current folder. See `GIT-SYNC.md` for sync rules, consent prompts, logs and safety limits. **Reinstall the Explorer menu** (Tray > Settings > Install Explorer commands...) after updating so existing registrations gain the folder and background Git Sync commands.


## Multi-selection checks on Windows

1. Select 5 files and use Add to Shelf: one update, five unique Shelf entries; repeat to check duplicates.
2. Select 5 files and Queue Copy, then 5 other files and Queue Move: ensure the queue reflects all paths and modes.
3. Select several folders and run Simplify Structure: verify a single batch preview and no changes before confirmation.
4. Select several folders and run Show Folder Tree: verify one combined window.
5. Select several folders and Unpack Folder Contents: verify collision checks and no unintended partial moves.
6. Repeat with 30-100 selected files/folders and names containing spaces, and verify no extra windows or missed paths.
7. Reinstall the menu to update existing Single registrations to Player; verify uninstall still deletes only Unified Assist-owned keys.

**Note:** Static registry verbs are limited by Windows and may invoke one bridge process per item. Large selections and mixed file/folder selection require a Windows smoke test; only supported, context-appropriate Explorer menu entries can be shown.

## Checks for additional commands

8. Clipboard text and PNG -> Paste as File from a selected folder and empty folder area; verify chosen destination, correct extension, no overwrite, and Desktop shortcut still targets Desktop.
9. Multi-select files and folders in one directory -> Create Folder & Move; verify one prompt and no files lost on collisions.
10. Multi-select from different directories -> Move to Existing Folder; verify one picker and safe handling of destination collisions and nested selections.
11. Multi-select names -> Copy File Names; verify clipboard line endings and correct base names, including Unicode and spaces.
12. Confirm Paste as File does not create multiple copies for multiple selected folders. Reinstall registry menu, then remove it and confirm all new verbs disappear.
13. Select one Git repository folder and run Git Sync...; confirm it syncs that repo (or prompts before a new upstream push). Multi-select two repositories and run Git Sync...; confirm a single batch summary is shown and a dirty/diverged repo does not stop the other. Run Git Sync... from the repository folder background; confirm the same module handles the current folder. Disable Git Sync and confirm Explorer commands show the enable reminder instead of syncing.


## Native file transfers and filesystem links

Reinstall Explorer commands after updating the scripts: **Tray > Settings > Install Explorer commands...**, then **Show more options > Unified Assist** in Windows 11.

| Surface | Commands |
| --- | --- |
| Selected files | Pick Link Source, Inspect Links, Open Link Target, Copy Link Target, Repair Link, Find Hard Links |
| Selected folders | Pick Link Source, Inspect Links, Open Link Target, Copy Link Target, Repair Link, Paste as Link, Advanced File Transfer / Presets |
| Folder background | Paste as Link, Advanced File Transfer / Presets |

The static Explorer menu cannot dynamically hide incompatible link operations. The handlers validate the selected item; single-item operations reject multi-selection. Remove Link is available inside Inspect Links. The shared action catalog exposes Advanced File Transfer, Pick Link Source, Paste as Link, Inspect Links and named Transfer presets for configurable QAP/pie/Floater/chord actions. No default shortcuts are assigned. Launching a preset opens the configured transfer dialog, never starts a destructive job directly.

### Links

Pick Link Source stores selected paths in memory without changing the clipboard. Paste as Link allows hard links, symbolic links and directory junctions according to source type. Names must not collide. Hard links require files on the same drive; symbolic links may require Developer Mode or privileges. There is no automatic elevation. Link creation accepts existing local non-root targets and rejects reparse ancestors. Inspect Links reports the type, target, availability and hard-link name count. Find Hard Links uses native volume-name enumeration. Open Link Target opens the directory or selects the target file in Explorer, not the executable itself. Copy Link Target copies the resolved path, or the stored target if resolution fails.

Repair Link accepts only an unavailable symbolic link or ordinary junction and a replacement of the same file/directory type. It renames the original link to a unique sibling, creates the replacement and attempts to restore the old link on failure. Unexpected backups are retained and reported. Remove Link uses nonrecursive Win32 APIs with explicit confirmation; ordinary files, hard-link names, volume mounts and unknown reparse tags are not removed by this inspector. Both features must be validated on disposable NTFS trees.

### Advanced transfer

Four modes:

- Copy missing files only (default).
- Copy new and changed files (can overwrite changed destination files).
- Move files into an empty destination (Robocopy /MOV; retains source folders and deletes transferred source files).
- Mirror source to destination (Robocopy /E /PURGE; permanently removes destination extras).

All interactive transfers require a read-only /L preview and confirmation. Move and mirror also require typing MOVE or MIRROR and a matching source/destination metadata snapshot from the preview; a detected change requires another preview. A snapshot is not a transactional lock or content hash. Do not modify either tree during a transfer. Cancellation leaves completed filesystem changes in place, with no automatic rollback.

Thread count 1–128, semicolon-separated file and directory name patterns, restartable transfer, bounded retries, preserved data/attributes/timestamps, elapsed status, cancellable process and Unicode logs under Documents/UnifiedAssist/TransferLogs. The Robocopy log is the detailed result; codes 0–7 are nonfailure states, 8+ are failure states. A single operation lease prevents concurrent transfers and coordinates with existing file-operation callers that use the shared diagnostics lease.

Source and destination must be existing local non-root directories. Overlapping resolved paths, reparse-point ancestors/entries (including some cloud placeholders), hard-linked destination files, and overlap with the transfer-log directory are rejected. The exclusions do not bypass these preflight restrictions. Network paths and drive roots are intentionally unsupported.

### Presets and scheduler

Presets save source, destination, mode, threads and exclusions in Documents/UnifiedAssist/TransferPresets.json via the existing configuration writer. Save, replace, load and delete through Advanced File Transfer. Named actions open the preset for a fresh preview.

Schedule safe copy uses the existing Automation/Windows Task Scheduler service. Once, daily and interval schedules capture the fixed paths and options; later changes to a preset do not change registered tasks. Move and mirror cannot be scheduled. Tasks run in the logged-on account, revalidate paths, honor cancellation, and return completion codes through the existing native-action bridge. The Automation workflow editor also offers Robocopy missing/changed copy actions with default transfer options.

### Existing folder-management safety

Unpack, simplify, flatten and move plans now reject linked/reparse ancestors or selected items, with tree checks for directory movement and rechecks at application. The change is focused on Folder Management; it is not a completed audit of every filesystem consumer in the repository. Existing ordinary Explorer file operations are not replaced.

### Windows smoke checks

1. Run the existing master syntax validation: `powershell -NoProfile -File "1- Running/Tests/Run-AhkTest.ps1"`. Run the focused P0Safety suite if needed.
2. Create hard links, file/directory symlinks and junctions in disposable local NTFS folders with spaces and Unicode. Inspect, enumerate names, copy and open targets; test cross-drive hard-link refusal, permission errors and collisions.
3. Repair dangling file/folder links, including a forced creation failure; confirm originals or their backups survive. Remove a symlink and junction; verify targets remain untouched. Confirm refusal to remove ordinary files and unsupported reparse points.
4. Preview/copy in both copy modes, confirm missing-only preserves existing files, and inspect logs. Test cancellation and exit codes. Test move only into an empty directory and mirror with disposable extras; cancel confirmation and edit a tree after preview to verify no destructive operation starts.
5. Verify exclusions and saved preset reload/delete, QAP/chord launch, source/destination alias rejection, reparse and hard-linked destination refusal, and folder-management safeguards.
6. Schedule a small missing-only copy; check task results, cancellation, option snapshot, and refusal of scheduled move/mirror. Test menu installation, module enablement and normal Explorer operations.

Windows syntax/runtime validation remains pending. Aggregate transfer speed, ETA and overall percentage are not provided; progress is elapsed status plus the Robocopy log. Do not use these new features on valuable data until the focused checks pass.


## Additional native file utilities

The existing Folder Management module owns these commands. No new third-party dependencies or default keyboard bindings are required. Reinstall Explorer commands after updating. The same actions are exposed in the shared catalog and configurable shortcut/chord settings.

| Utility | Explorer surface | Behavior |
| --- | --- | --- |
| Change File Properties | Files, folders | Batch creation/modification/access timestamps and read-only/hidden/system/archive flags; selected items only, no recursion; hard-linked files refused |
| Analyze Folder Sizes | Folders, background | Resizable graphical storage distribution, sortable size/share/file-count table, immediate subfolder totals, drill-down and top 20 largest files; hard-link names counted separately |
| Find Empty Folders | Folders, background | Preview empty folders and parents that become empty; remove only listed folders using nonrecursive deletion, deepest first; selected roots retained |
| Calculate / Verify Checksum | Files | MD5, SHA-1, SHA-256, SHA-512; optional expected hash for one selected file |
| Copy File Content | One file | Strict UTF-8 or BOM-marked UTF-16, up to 4 MiB, no binary/legacy encoding conversion |
| Split File | One file | Stream into uniquely named output directory, by MiB or requested maximum number of parts; manifest with original name, total length, ordered part sizes and SHA-256 |
| Join File Parts | One manifest | Validate part names/lengths and SHA-256, stage output and publish without overwriting |
| Find Duplicate Files | Files, folders, background | Group by file size and SHA-256; distinguish native file identities and hard-link names; report estimated logical recoverable space from single-link copies; interactive checked-copy recycling with keeper/hash verification |

The asynchronous bundled FileUtilitiesWorker.ps1 uses the existing trusted-worker PowerShell policy and request/response files. The user can request cooperative cancellation while scanning, hashing or streaming. Cancellation may leave partial split/join output and already completed empty-folder removals. It does not force-kill a worker or roll back completed operations. Folder scans skip reparse entries and reject selected reparse paths/ancestors; inaccessible trees fail strict scans; the read-only Folder Sizes scan instead skips unreadable entries and explicitly reports partial totals. Do not concurrently alter files/folders during operations. Empty-folder removal is permanent, not a Recycle Bin operation.

### Additional Windows smoke checks

1. Run the existing AHK master syntax validator and parse the worker in Windows PowerShell:
   `[void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path "1- Running/Modules/FileUtilitiesWorker.ps1"), [ref]$tokens, [ref]$errors)` (initialize both variables to $null first, and inspect $errors).
2. In a disposable NTFS tree, modify attributes/timestamps on a file and folder; confirm unselected children remain unchanged and hard links are refused.
3. Compare size results against known file lengths. Scan nested empty folders with hidden files, symlinks and junctions; ensure nonempty folders and selected roots are retained, including changes between scan and removal.
4. Compare checksums with Get-FileHash; verify match, mismatch and cancellation. Copy UTF-8 and UTF-16 text; reject binary and oversized files without replacing clipboard.
5. Split a disposable file into multiple parts, join from manifest in another folder, compare SHA-256. Check corrupted/missing parts, output conflicts, cancellation and manifest traversal names.
6. Find independent duplicate files plus hard-link aliases and unequal same-size files; verify logical recoverable bytes are conservative. Confirm no file deletion occurs during scanning; separately test explicit recycling on disposable files.
7. Reinstall Explorer menu, test file/folder/background commands, multi-selection, launcher and chord availability and disabled Folder Management behavior.

Source registration checks were performed; Windows syntax, worker execution and filesystem/GUI behavior have not been tested. Folder Sizes now has its own graphical analyzer, retaining the text report and leaving the existing Tree View unchanged.

### Graphical Folder Sizes

The analyzer shows a proportional stacked bar for up to seven leading groups and a combined Other segment, a sortable native ListView (MiB, percentage, file count and raw bytes), and a largest-files mode. Direct files are grouped separately; empty subfolders remain listed with zero size. Each selected root has its own total and percentage denominator; switch roots with the root picker. Double-click a folder to open a new scan of that folder, or a largest-file row to select it in Explorer. The window and column widths are resizable. Sizes are logical file lengths, not allocated space; hard-link names count separately, and skipped reparse entries are disclosed. Folder Sizes continues past inaccessible entries, lists skipped paths and marks partial groups or unknown sizes. Percentages are relative to scanned bytes only, not the entire folder's actual usage. Other scan operations retain their previous error behavior. Copy report preserves the original textual results.

Windows smoke checks: scan a known 6/3/1 MiB breakdown; confirm 60/30/10 shares and matching bar segments. Check empty roots, empty children, direct-file bucket vs same-named directory, 3+ GiB totals, more than seven nonzero groups, numeric ascending/descending sorts, resizing, multi-root switching, drill-down, largest-file selection, cancellation/rescan and copy report. Verify dark/light themes. Native Windows execution and appearance remain unverified.

Regression check: scan a folder containing an access-denied child (e.g. C:\Users\WsiAccount when scanning C:\Users). Verify accessible siblings remain in the results, the denied item is marked skipped/unknown, and the summary and copied report disclose partial totals. Verify empty-folder scanning still fails on inaccessible enumeration rather than treating that folder as empty.


### Explorer icons and small-file transfer tuning

Reinstall Explorer commands to apply the parent AutoHotkey icon and action-specific native Windows stock icons. Icon resolution/registration is best effort and does not block installing the commands. No new icon files or shell extensions are required.

Advanced File Transfer now has an **Optimize for small files** button. It selects 32 Robocopy worker threads and turns off restartable mode (/Z). Existing defaults remain eight threads and restartable mode on. Both values are editable; lower thread counts may perform better on mechanical disks or busy drives. Without /Z, an interrupted file must be recopied rather than resumed partway through it. Other transfer safety, preview and logging settings are unchanged. Presets and scheduled safe copies retain the restartable setting; older saved configurations default to enabled.

Windows checks: reinstall menus, inspect the parent and action icons; verify the optimized command uses /MT:32 without /Z, the default uses /MT:8 /Z, and preview, saved presets and scheduled copies use the selected settings. Compare elapsed times on a disposable many-small-file tree before selecting a permanent preset. Verify UA_FL_Paste uses linkTypeCtrl, not the obsolete local type variable. Windows runtime and performance benchmarks are pending.


## Expanded file-management workflows

- **Customize context menu**: Settings > PowerShell / Explorer context menu > Customize context menu. Independently show/hide and reorder commands for files, folders and folder backgrounds, restore defaults and reinstall. New commands appear enabled at the end of saved layouts. Stores IDs only in Documents/UnifiedAssist/ExplorerMenuLayout.json; no arbitrary registry commands. Registration checks ownership of its three known menu roots and rebuilds them on explicit install. Nested category submenus are not implemented; Windows menu rebuild is not transactional.
- **Compare Folders**: select one folder and browse for the right side, or select two folders. Compare files by relative path, size/time or optional SHA-256. Distinguishes left-only, right-only, different size, timestamp and content. Same size/time is not proof of equality. No synchronization or deletion. Skipped reparse entries are disclosed; inaccessible paths fail the strict scan.
- **Advanced File Selection**: wildcard or time-bounded regex, size range, modification age and attribute filters. Check files and pass the selection to existing checksum, property editing, metadata export and duplicate operations. This does not change Explorer's own selection.
- **Interactive Duplicate Manager**: check independent copies or use keep newest/oldest. Each group must retain an unchecked keeper; hard-linked candidates are refused. The worker rechecks file identity and SHA-256 before each recycle operation. Fixed local drives only; Windows recycle dialogs are enabled. Cancel any permanent-deletion warning. This is not transactional; do not concurrently edit the files, and verify the feature on disposable data first. A cancellation or failure may leave previously completed recycling in place.
- **Transfer dashboard**: bounded live Unicode log tail plus sortable history of existing Robocopy logs, including scheduled runs that write the same logs. Full log opens in Notepad. Exact aggregate progress, current speed, remaining files, ETA and automatic failed-file retry are not implemented; no estimates are invented from localized log output.
- **Copy File Information**: names, full or relative paths, CSV, JSON and Markdown metadata with a preview; folder size is blank (use the analyzer for recursive totals). CSV protects leading formula-like values. Available from filtered selections as well.
- **Folder Templates / Clone Structure**: scan a single plain local source folder and preview subdirectory names, save/load reusable templates under Documents/UnifiedAssist/FolderTemplates.json, create a new folder tree via a unique staging directory and publish without overwriting. No files copied. Linked/unreadable trees are rejected; a failed or cancelled creation may retain staging output. Up to 20000 directories. Template deletion UI is not provided.
- **Storage treemap**: default proportional rectangles, optional stacked bar. Clicking a leading folder's block opens a new scan; other groups are aggregated. Uses native controls and the existing read-only scanner. This is a per-level treemap with drill-down rather than a fully nested recursive view.

New actions reuse the existing Explorer bridge, module ownership, shortcut settings and action catalog. No third-party libraries or additional default shortcuts. File-operation-wide history and general undo are deferred (existing rename undo and Windows recycle behavior are unchanged).

### Focused Windows validation

1. Reinstall the menu, hide/reorder commands in each context, restart/reinstall, restore defaults; check command dispatch and icons.
2. Compare two disposable trees with same-size differing files, missing files, different timestamps, skipped links and hash mode; test cancellation.
3. Scan duplicates and hard links, sort the table, select keep newest/oldest, check that all-checked groups and changed candidates are refused. Test Windows Recycle Bin behavior with disposable files only.
4. Filter wildcard, regex, attributes, dates and sizes; apply a checked selection to the existing actions. Verify metadata export escaping and relative paths.
5. Save and load a folder template; clone into a new name, confirm no files copied, and reject existing destination and traversal paths. Verify staging retention on cancellation.
6. Compare treemap and stacked bar shares, resize and click blocks; inspect live log and history on a small transfer.

Source registration and response binding checks were performed. Windows AutoHotkey and PowerShell syntax/runtime, GUI rendering, actual recycle behavior and transfer performance remain unverified.

### Custom menu dividers

In Customize context menu, select a row and choose Add divider to insert a separator after it (or at the end if no row is selected). Move divider rows up/down, uncheck to hide, or select Remove divider. Dividers persist independently per file/folder/background layout. Save and reinstall applies native CommandFlags ECF_SEPARATORAFTER (0x40) to the preceding visible command; no dummy executable verbs are created. Leading/trailing separators are omitted and consecutive separators collapse, including when commands between them are hidden. Existing layouts remain compatible. Windows smoke check: insert multiple separators, move/hide/remove them, switch surfaces, save, restart and inspect the classic Explorer submenu. Native separator rendering remains untested on Windows.
