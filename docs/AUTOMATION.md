# Unified Assist Automation

Open Tray > Settings > Automation, search Automation in Action Palette, or use the Floater context menu. Bind optional recording/replay shortcuts in Unified Assist Settings. Ctrl+Alt+Shift+F12 stops an active session even while shortcuts are suspended.

## Recorder

- **Desktop (default):** record physical keyboard, mouse clicks, scrolling and sampled drag paths across applications, taskbar, menus and monitors. Replay follows screen coordinates and the physical sequence; restore the same starting desktop state and virtual desktop geometry. It does not require matching application titles or HWNDs. It is not UI-element-aware and will not automatically locate relocated buttons. Unexpected application layout changes may misdirect input.
- **Single window:** optional previous behavior. Capture a target and replay in the same executable/class/client size; confirm a changed title. Existing saved recordings without a scope are treated as single-window recordings.
- Explicit recording only. Ignore injected input, ordinary pointer motion and controller UI input in desktop mode. Desktop playback refuses to type into or click Unified Assist's own controls. Existing UA module actions remain available separately through the action registry, not through replaying their physical hotkeys.
- Speed 0.5–5x; repeat 1–100; maximum session ten minutes. Physical keys, clicks and wheel input cancel playback; emergency stop always works in the normal desktop. Secure or elevated desktop input is unsupported. No idle recorder worker.
- Live and final event counts. Initial idle delay omitted. Save/load data under %LOCALAPPDATA%\UnifiedAssist\Automation, never executable scripts. Last recording is in memory until saved; temporary worker data is cleaned up on normal completion. Unexpected shutdown can leave temporary data. Do not record credentials; no password detection. Saved recordings may be renamed/deleted from Saved files. 
- Saved recording invocation via registered provider function UA_Automation_PlaySaved is foreground only and returns launch acceptance, not completion. Existing interactive provider workflows retain their launch semantics.

## Native scheduler

One-time, daily and interval schedules use Windows Task Scheduler under the logged-on user's token, least privilege, ignore overlapping runs, no wake and no catch-up. New background command tasks use the fixed bundled AutomationCommandWorker.ps1 through existing PowerShell policy settings. They do not load the main application. The optional trusted-worker bypass applies only to that bundled worker; arbitrary scripts retain system policy.

For a Git pull: select git.exe, set arguments to pull --ff-only, and set the working folder to the repository. For a multi-step backup, open Configure steps to add, replace, remove and reorder commands or native actions. Every command must use a local executable path with explicit arguments. The worker waits for each process to exit, stops on nonzero exit code, and returns the result to Windows. Programs which spawn detached processes must themselves wait for completion; child processes may continue if Windows forcibly stops the task. No arbitrary UI actions, shell interpolation or automatic rollback. Avoid secrets in arguments. Existing native single-command tasks remain usable without migration.

New tasks store local definitions and up to 50 metadata-only history entries; no command output or arguments in history. Run history shows start time, last step reached, status and exit code. Native result code remains available even if the worker was not started or could not write history. Module disable does not cancel native background schedules; explicitly pause or delete them.

## Attended recording schedules

Save a recording and select Schedule macro. It references the saved name (renaming/deleting it invalidates the schedule). At the due time the native one-shot bridge requests approval from the existing Unified Assist instance. If Unified Assist is unavailable, disabled or busy, the task fails without input. You have 60 seconds to approve; after approval there is a three-second starting-state preparation period. The bridge waits for the real playback result rather than reporting launch success. If it dies, the controller requests playback cancellation. The same foreground worker and safety restrictions apply; unattended playback and elevated/secure desktop playback are unsupported.

## Windows validation

1. Run the default syntax check from the root README, then the focused Automation and UnifiedSettings suites when relevant.
2. Record in Notepad and another app, switch via taskbar/Alt+Tab, drag and scroll, stop via keyboard or Floater. Restore starting layout, replay and confirm event count and actual application behavior. Test single-window mode and a legacy saved recording. Test monitor layout change, physical interruption, locked desktop, master exit and no idle worker.
3. Register a harmless command and a three-step workflow with a deliberately failing second step; confirm the third is not executed, correct exit code/history, pause/resume/delete, overlap prevention, and PowerShell execution-policy behavior.
4. Schedule a saved recording, test approve, decline, timeout, disabled module, missing saved file, busy recorder, no running master, and stopping the bridge while replaying. Ensure no silent input and that result/history reflect playback completion.
5. Check Floater menu source context, task history UI, and mixed-DPI multi-monitor behavior.

## Deliberately deferred

UI Automation element targeting and adaptive repositioning; additional completion-aware adapters for other Unified Assist actions; individual recorded-event editing/pause. No new persistent scheduler service or dependency.


## Native actions and event triggers (P1)

Create a task > Configure steps. Available actions: Command, Create RAR archive, Extract archive to folder, Move file / folder. Native steps reuse the existing archive queue and folder move planner. The worker waits for the module's terminal result, then continues only on success. Unified Assist and the owning module must be enabled and running. Native steps are explicit fixed local paths, not current selections. The bridge can reject a busy request. Output archive must be new and outside its source; staged output is published without overwriting. Extraction retains the source archive and uses a unique folder. Password-protected archives are unsupported. Cancellation attempts to stop the owned WinRAR process, preserves partial output and never rolls back completed moves. Some WinRAR prompts may still require attention; unattended behavior needs Windows testing. Dynamic filenames and per-event file variables are deferred.

Choose Manual / event to create a task without a time trigger; use Event trigger to attach a rule to it or an existing scheduled task. Supported: new/changed files in a shallow local folder (two stable observations, temp files ignored), application starts (presence sampled every three seconds), application becomes active (existing foreground hook). One rule per task, maximum 20; default cooldown 30 seconds. Existing files/apps are baselined; short-lived processes may be missed. Changes coalesce, busy/paused/cooldown events are dropped, not replayed. Unified Assist must be open. No polling without configured folder or launch rules. Keep task outputs outside watched folders to avoid feedback. Native time schedules continue independently.

Windows smoke checks: create archive then run a command that checks the output exists; verify failed/colliding archive stops later steps; test extraction, move, cancellation, disabled modules, previous manual operations, native task status/history, and event baseline, cooldown, pause and deletion. 1- Running/Tests/Automation.Tests.ahk has focused pure checks. Windows runtime and WinRAR integration remain unverified in the development environment.


## Recorder toolbar, pause and editor

Open Quick toolbar from Recorder, Floater or the action palette; assign a shortcut if desired. A compact non-activating toolbar appears automatically while recording or replaying; it stays open after completion only when explicitly opened. Record, Play, Pause/Resume and Stop reuse the same worker. Playback chooses a monitor corner away from recorded pointer points; if none is clear (including a maximized single-window target), the toolbar hides rather than obstructing playback. Ctrl+Alt+Shift+F12 remains the emergency stop. Use the toolbar for playback pause: ordinary physical keyboard or mouse input outside it interrupts an active replay. The configurable pause shortcut is intended for recording; prefer the toolbar to avoid capturing shortcut input. During pause, recording ignores input and omits paused time. Playback pauses only between complete held-input gestures, retains timing across the pause and resumes after physical input is released. The ten-minute wall-clock session limit still applies. Single-window mode still requires the selected window to remain valid.

Edit steps opens the in-memory recording, groups complete key chords and mouse drags, and supports deleting/reordering groups and adjusting the delay before a group. Apply changes the last recording; Save recording persists the result. The first step always has zero initial delay. Existing six-column recording data is compatible. Reordering is intentional and can change application state.

Adaptive native clicks is an opt-in recording mode for desktop capture. Native Win32 controls with a positive stable control ID (ordinary buttons, edits, combo/list boxes, tabs and trackbars) can be identified by executable, window/control class and control ID. Capture occurs outside the low-level hook; unstable or unsupported targets retain coordinates. Replay relocates isolated click pairs when the matching control is uniquely visible and enabled; missing/ambiguous/obscured targets stop rather than guessing. Dragging, scrolling, browser/Office/custom-rendered controls without eligible HWNDs still use coordinates. No full UI Automation provider tree traversal or automatic browser DOM targeting is implemented; those need a separately bounded, tested integration. No new library or idle hook.

Windows validation: start recording from the toolbar, pause, perform ignored actions, resume, stop and replay. Verify pause removes idle time, toolbar clicks are excluded, playback pause/resume and emergency stop work, toolbar does not activate the window or obstruct replay, and no persistent worker remains. Edit a chord/drag and replay. Test existing recordings and an opt-in native control click after repositioning the control. Test ambiguous targets and fallback coordinate behavior. Verify legacy scheduled macros, event triggers and module actions still work. 1- Running/Tests/Automation.Tests.ahk includes focused codec and gesture checks; they require Windows/AHK to execute.


## Toolbar-first recording and cleanup

Open **Recorder toolbar...** directly from the Unified Assist tray menu. The toolbar remains open after a session when launched explicitly. Record, Play, Loop, Pause/Resume, Stop, Save, Load, Cleanup and Options are accessible without shortcuts or Action Palette. Loop repeats until stopped or the existing ten-minute session limit is reached; physical interference outside the toolbar still interrupts playback. Play uses configured speed and repeat count (1–100). Closing the toolbar during a session requests a stop. Manage opens the full automation window.

Options persist locally in Recorder.ini: speed, repeat count, capture scope, adaptive clicks, excluded executable names and enabled interaction types. Exclusions can be entered or selected from running applications. Capture tags each event with its observed executable basename, resolving process names outside the low-level input hook. Filters are applied to whole balanced gestures before the worker writes the finished recording; excluded input may briefly exist in worker memory, so this is not a credential/privacy protection feature. Unknown application tags are represented by ?. Removing a gesture can alter focus/application state, so inspect the edited recording before replay. Existing six/seven-field recordings still play, but have unknown application tags.

Cleanup supports multi-select removal, app/category batch filters, delay caps, reordering, and Reset draft. Apply changes the in-memory recording; Save is explicit. 1- Running/Tests/Automation.Tests.ahk includes app-tag codec and complete-gesture filter cases. Windows smoke checks: launch toolbar from tray, record across two apps, exclude one, verify saved tags and cleanup, play and loop, pause/resume and stop using toolbar only; check options persist after reload, and older recordings remain playable.


## Smart Fast timing

The toolbar Timing button cycles Original → Smart → Fast. It applies to Play, Loop and the Recorder window's Play action. Original is the default; the selected mode persists locally. The timing optimizer works on a temporary copy, not the saved recording, and displays the estimated raw event duration before/after (excluding loop overhead and playback-speed multiplier). Scheduled playback and existing direct actions keep original timing unless a cleaned recording is explicitly saved.

Unheld pointer movement was already omitted by the recorder: playback jumps directly to click coordinates. Smart caps gaps between well-separated simple clicks in the same known application at 750 ms. Fast caps these at 300 ms, also allowing legacy unknown-app click pairs, and caps gaps after ordinary letter/number taps before another such tap or simple click in the same known application at 650 ms. Near clicks, known app transitions, mixed-app gestures and intra-gesture delays remain unchanged. No actions, coordinates, drag paths, wheel deltas, anchors or app metadata are removed. Timing caps are heuristics, not detection of application readiness; even a same-app click may initiate loading or a modal dialog, so verify replay before looping. Use Original for timing-sensitive tasks. The regular speed setting still applies.

Cleanup > Smart cleanup previews the same optimizer with estimated duration and shortened gap count. Apply to draft only; use Reset draft or Cancel to discard changes, or Apply and Save to retain them. Use the existing step-delay editor to restore required waits. No additional input hooks, timers or dependencies.

Focused Windows checks: capture two separated clicks in one application five seconds apart, confirm Original retains the gap and Smart/Fast shorten it, and verify the saved data is unchanged after playback. Confirm nearby clicks, known app transitions, chords and drags retain timing; check preview/reset and loop cancellation. Run Automation.Tests.ahk for the pure optimizer checks.


## Persistent recorder toolbar

Open Recorder toolbar directly from the Unified Assist tray menu. Compact (default) contains Record, Play, Loop, Pause/Resume, Stop, Full and Close plus a status line. Full reveals Save, Load, Cleanup, Options, Manage, Timing and Pin toolbar; Less collapses it again. Layout is remembered in local Recorder.ini. Pin toolbar makes the window return when Unified Assist starts or Automation is re-enabled. Unpin keeps it open for the current session only; closing with × clears the pin and stops an active session. Disabling Automation hides the toolbar without clearing its saved pin preference. Pinning does not install a Windows startup task; Unified Assist must already start with Windows if that behavior is desired.

Layout and pin changes are disabled during active recording/replay so the worker's control geometry stays stable. Playback tries its normal non-obstructing placement, temporarily uses Compact when Full cannot fit, and hides when neither can safely fit; it restores the chosen layout afterward. The emergency stop remains available. Idle pinned toolbar has no recorder worker or additional polling timer.

Windows smoke test: open from tray, expand/collapse, pin, reload, confirm the chosen layout restores without focus stealing; unpin or close and reload, confirm it stays hidden; disable/re-enable Automation and check pin restoration. Record, play and loop in both layouts; verify fallback placement, Pause/Stop, and no worker remains after completion.
