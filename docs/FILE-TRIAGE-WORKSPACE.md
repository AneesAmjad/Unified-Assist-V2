# File Triage workspace

The existing File Triage engine remains authoritative for source identity, collision checks, Recycle Bin, moves, sorting rules, and undo.

## Workflow

- Review mode is the default each time a folder is opened. Select an action, inspect the destination, and use Apply & Next.
- Quick mode immediately applies archive, project/favorite destination, rename-later, and confident suggested moves for files only. Delete, folders, uncertain suggestions, and all inline rename operations remain reviewed.
- Previous/Next navigate matching unprocessed items without changing their status. Use Revisit skipped items to return skipped items to the queue.
- Extension, size and modification-date filters apply to the current queue and Batch review. Clear removes all filters.
- Find destination searches six existing favorite slots and up to 20 recent destinations. Browse opens the Windows folder picker.
- Rename & move uses one reviewed destination and one reversible operation.
- Show preview opens a companion window, with bounded plain-text preview and Windows shell thumbnails for supported image/PDF files. PDF thumbnails depend on installed thumbnail providers; this is not a full PDF reader.
- Find duplicates opens the existing Folder Management utility. No files are automatically recycled.
- Suggest a rule becomes available after three manual moves of the same extension to the same destination. Review and save the proposed pattern in the existing rules editor.
- History shows successful moves and renames; Undo restores the latest verified operation. Recycled items must be restored through the Recycle Bin.

## Persistence

TriageSessions.json in the Unified Assist configuration directory retains per-folder queue progress, skipped item identities, recent destinations and move history. Sessions are saved on successful/attempted operations and normal close. Reopening the same folder incorporates new files, restores skipped status only for matching identities, and retains undo entries only when the destination identity still matches and the original path remains empty. Preview preference is stored in Triage.ini; Quick mode and filters reset on reopen.

## Local shortcuts (configurable)

Left / Right: previous / next item; Space: toggle preview; M: find destination; Shift+N: rename and move. Existing Triage shortcuts remain unchanged. The scoped shortcuts are suppressed while text/filter inputs have focus.

## Windows smoke checks (not executed here)

1. Start a disposable folder containing two images, a PDF, text files, a subfolder, and conflicting names in a destination.
2. Verify Review requires Apply and Quick only moves eligible files. Confirm Delete and folders remain reviewed.
3. Change filters, navigate both directions and verify batch review contains only matching unprocessed items. Ensure editing filter inputs cannot execute an old plan.
4. Test slot destinations, searchable recents, rename-and-move, source changes while the picker is open, and collision handling.
5. Close and reopen the folder after moves/skips; add a new file; verify progress, skip identity, and undo after reopening, including when no original items remain.
6. Replace a moved destination or occupy the original path; verify unsafe undo is rejected.
7. Preview text, image, and PDF; verify fallback for unsupported/missing thumbnail providers.
8. Move three matching extensions to the same destination, inspect the proposed rule, and confirm nothing is saved automatically.
9. Confirm duplicate detection uses the existing Folder Management utility, and verify AutoHotkey v2 startup with #Warn enabled.


## AI sorting mode

On the File Triage sorting selector choose **AI**, then **AI current...** or **AI organize...**. Choose a built-in preset or describe the desired grouping. Select **Include bounded text excerpts** and/or **Allow suggested filenames** only when wanted. Analyze uses the machine's configured Local AI text model, four files per request. Stop and review keeps completed proposals; closing cancels analysis. No files are moved during analysis.

The existing batch review shows exact destinations, reasons, and unresolved files. AI suggestions are unchecked by default; there is no automatic confident-sort path. Check only the files you approve, then **Sort checked files**. The existing collision-safe mover and per-file undo history are used. AI-created folders stay under the source folder's `_Sorted\AI`; explicit rename-in-place retains the original extension. You can manually choose a different local destination in the shared review.

Only eligible top-level files matching Triage filters are analyzed. Local drive paths only; reparse points, offline files and inaccessible entries are excluded. Filenames, categories, sizes and modification times go to the configured loopback runtime; the optional text excerpt is limited to 500 characters from supported plain-text formats. PDF, Office, images and other binary files are metadata-only in this milestone. No document OCR, recursive traversal, copy/delete operations or model commands are added. Cross-batch group names are hints, not a guarantee of perfect global grouping.

Save and delete named presets in the AI dialog. Presets appear in the shared launcher action catalog (search palette, QAP, Floater and configurable chords). Launching a preset opens the setup for the captured Explorer folder or asks for a folder, then requires Analyze and review. No new default hotkeys. Explorer folder/background menu has **AI organize folder...**; direct preset verbs are opt-in under Customize Explorer menu. Reapply the menu layout after creating or deleting presets. Presets persist in `TriageAIPresets.json` in the existing Unified Assist configuration directory; file excerpts and raw model outputs are not saved by Triage. The shared Local AI worker still uses transient request/response files. Standard sorting works without a local model.
