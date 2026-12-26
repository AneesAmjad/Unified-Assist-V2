# External Run

Register trusted standalone scripts in Unified Assist Settings → Module options → External Run, or Tray → Settings → External Run.

- Add a label, absolute script path, optional interpreter executable, arguments and working directory. Save applies immediately. Enable/disable individual scripts or the entire module.
- Built-in Column View and Create empty RAR file retain their existing action IDs and shortcut defaults. They now live in ExternalRun rather than MasterRun. Column View favorites.ini is copied forward if the new location has no favorites.
- Supported directly: AutoHotkey v2 scripts (the running AutoHotkey interpreter), PowerShell scripts (Windows PowerShell, no execution-policy bypass), executables, BAT and CMD files. For Python, AutoHotkey v1 or other script types choose the absolute interpreter executable. Arguments are trusted literal command-line arguments; do not register untrusted scripts.
- Search by name or type @scripts in the Action Palette. Registered scripts are available in the shared built-in action picker used by QAP, Pie, Floater, Hot Corners and shortcut/workflow editors. Place only the desired scripts in each launcher. Set direct/chord shortcuts under Unified Assist Settings → Shortcuts; reopen that window after registering scripts if it was already open.
- Configuration is stored in Documents/UnifiedAssist/ExternalRun.json; removing a registration never removes a script file. Stable IDs survive edits.
- Existing saved action IDs continue working. Manually configured absolute paths to the old MasterRun scripts outside the action registry need to be updated to ExternalRun.

## Action Palette sources

Type @ to discover sources. Choose a source or type its alias directly, optionally followed by a search term. @actions lists available actions, @scripts lists enabled available external scripts, @folders searches favorites/recent folders, @windows recent windows, @files recent files, @queue queued files. Choose an actual result to execute it; typing an alias does not execute anything.

## Windows smoke checks

1. Select lowercase text and run uppercase from the palette, then lower/title/sentence case. Check direct shortcuts and menu actions, unchanged text, clipboard preservation, and password-field guards.
2. Type @, partial aliases, @actions, @scripts, and each existing source. Select a source with Enter and then choose a result; test empty results and cancellation.
3. Add a benign AHK script and a PS1 script with arguments, enable/disable, rename and remove registrations, and verify launcher action pickers and shortcut settings. Test a missing script and disabled module.
4. Verify bundled utility shortcuts and saved action IDs, Column View favorites migration, and unchanged PowerShell execution policy. Confirm startup with AutoHotkey v2 #Warn.

Runtime validation requires Windows; this checklist is not a claim of executed tests.
