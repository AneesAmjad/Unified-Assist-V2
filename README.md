![Banner](Banner.png)
# Unified Assist V2 (AHK)


Windows desktop utilities built with AutoHotkey v2 and PowerShell.

[Process Cleanup](docs/PROCESS-CLEANUP.md) lets you review optional Windows services and background apps, save named profiles and run a one-time cleanup from Running Programs.

## Repository layout

- `Unified-Assist-v2.ahk` — main entry point.
- `Modules/` — features, shared code, PowerShell workers and assets.
- `Lib/` — third-party libraries.
- `ExternalRun/` — bundled standalone utilities registered in the External Run module.
- `Tests/` — AutoHotkey and PowerShell regression tests and test helpers.
- `docs/` — feature and architecture documentation.


## Saved settings

User settings are stored in the Windows Documents folder under `UnifiedAssist` (`A_MyDocuments`). Modules supply built-in defaults when their settings files are missing. The repository does not contain or import user configuration files; existing Documents settings are preserved.

## Lightweight validation on Windows

From the repository root, use this default check after changing any AHK module:

```powershell
powershell -NoProfile -File "Tests/Run-AhkTest.ps1"
```

The runner uses AutoHotkey v2's `/Validate /ErrorStdOut` switches to load and check the master and its includes without starting the application. Supply `-AhkPath` if the interpreter is installed in a nonstandard location. Syntax validation is not a runtime test.

Only run the focused regression suite relevant to the change:

| Suite | Purpose |
| --- | --- |
| `P0Safety.Tests.ps1` | File collision, archive, clipboard queue and PowerShell execution safety |
| `Triage.Tests.ps1` | File operation preview, application and undo |
| `UnifiedSettings.Tests.ps1` | Settings, shortcuts, persistence and integration |
| `GitSync.Tests.ps1` | Git Sync worker, safety guards and AHK helper checks |
| `QuickCapture.Tests.ps1` | Capture, notes and Inbox persistence |
| `Automation.Tests.ahk` | Automation recording, scheduling and replay logic |
| `ActionChains.Tests.ahk` | Action Chain validation, persistence, shortcut sync, sequencing, cancellation and output handoff |
| `PictureInPicture.Tests.ahk` | PiP detection, sizing geometry, hover scope and full-screen restore |
| `SmartRename.Tests.ahk` | Rename transforms and filename safety |
| `TextCleanup.Tests.ahk` | Log filtering, cleanup, redaction and presets |
| `LocalAI.Tests.ps1` | Local endpoint policy, worker contracts, model metadata and hardware inventory |

Examples:

```powershell
powershell -NoProfile -File "Tests/Run-AhkTest.ps1" -Name TextCleanup
powershell -NoProfile -File "Tests/Run-AhkTest.ps1" -Name ActionChains
powershell -NoProfile -File "Tests/P0Safety.Tests.ps1"
powershell -NoProfile -File "Tests/LocalAI.Tests.ps1"
```

Run PowerShell suites directly with `-AhkPath` when necessary. Some suites exercise GUI, input or clipboard behavior; use an appropriate Windows desktop session. Do not treat a syntax check as proof of correct behavior. For cosmetic and Floater UI changes, manually smoke-test the affected interactions instead of creating separate regression suites by default.

## Documentation

- [Automation](docs/AUTOMATION.md)
- [Chord shortcuts](docs/CHORD-SHORTCUTS.md)
- [Action and provider engines](docs/ACTION_ENGINE.md)
- [Floater](docs/FLOATER.md) and [containers](docs/FLOATER-CONTAINERS.md)
- [Explorer integration](docs/EXPLORER-SHELL.md)
- [Quick capture](docs/QUICK-CAPTURE-OBSIDIAN.md)
- [Text cleanup](docs/TEXT-CLEANUP.md)
- [Smart rename](docs/SMART-RENAME.md)
- [Local AI foundation](docs/LOCAL-AI.md)
- [Picture in Picture](docs/PICTURE-IN-PICTURE.md)
- [GitHub quick issue](docs/GITHUB-QUICK-ISSUE.md)
- [Git Sync](docs/GIT-SYNC.md)

### Text Cleanup presets

The preset picker exposes Smart Log Cleanup, Errors and Warnings, General Text,
Code Cleanup, Privacy Masking, and Custom. Saved user presets remain available.

Smart Log Cleanup is a combination of checkboxes: Smart log mode, Group similar
events, Aggregate HTTP requests, Compact JSON logs, Compact stack traces, Timing
statistics, Group retry attempts, and Include cleanup summary, along with the
selected privacy options. Unchecking an aggregation option leaves unrelated
aggregation operations enabled. JSON remains understood even if formatting
compaction is disabled. Smart mode always preserves lifecycle events, source
positions, retry timestamps and correlation metadata; severity filtering and
timestamp removal are disabled in this mode. Selecting any Smart-specific
checkbox enables Smart mode.

AI-ready Logs, Exact Log Cleanup and Maximum Logs are retired from new preset
and action pickers. Existing launcher actions retain their original behavior,
and existing AI-ready Logs shortcut bindings remain supported on upgrade.
New installations use Win+W, T, M for the Smart clipboard preset.



# Roadmap
- Integrate local LLM
- Floater enhancments regarding shelf updates and text holders
- Support the Unified Browser Extension for the data context switching

# Credits
- Quick Access Popup: https://www.quickaccesspopup.com
- Pie Menu: https://github.com/XMCQCX/RadifyClass-RadifySkinEditor
- Action Chains: Inspird by vivalid Chains
- Scroll Anywhere: Inspired by chrome and firefox extension
- Huge thanks to AHK Community and the Steve Gray.




