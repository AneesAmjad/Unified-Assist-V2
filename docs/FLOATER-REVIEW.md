# Floater review — 2026-10-25

Reviewed the character playback/idle scheduling, dock lifecycle and action
callbacks, bubble rendering/layout, hover transitions, container content,
persistence, watch folders, and native drop adapters.

## Changes

- Replaced the dock's delimiter-based cache signature with a structured
  signature containing the action payload. Changing an action while retaining
  its caption now replaces its captured click callback.
- Routed popup positioning through one `UA_FB_MoveIfNeeded` helper. It compares
  rounded native pixel positions and avoids redundant moves, including detached
  windows visited by the lifecycle timer.
- Used the shared whole-note accessor before appending files/text. Notes
  supplied through the older `text` field retain their original content.
- Removed unused menu-choice state. Menu callbacks remain responsible for
  queuing their own action, including when AHK dispatches them after Menu.Show.

## Validation

Passed the PowerShell suites for FloaterAppearance, FloaterCharacters,
FloaterWatch, FloaterDrag, FloaterBubbles, FloaterContainers, Shelf, and
Diagnostics. Added regression checks for same-caption action changes,
unchanged/fractional window positions, and appending to older text-only notes.
The container suite selects Edit/Hide through the actual native popup menu
using a separate driver restricted to the test process's popup HWND.

UnifiedSettings passed its synchronous settings and persistence checks, but
its asynchronous Hot Corners editor lifecycle phase repeatedly timed out.
Instrumentation in an isolated temporary copy located a stall during editor
save/reopen, before the final shutdown assertion. This remains unresolved;
it must not be counted as a passing settings lifecycle test. No speculative
Hot Corners or theme changes were applied to the application.

Native payload/menu tests cover OLE data and shell menu construction; they do
not establish compatibility with every third-party receiving application.

## Architecture decision

Keep the dock's deferred refresh/teardown queue and explicit build guards.
Regression tests inject synchronous Windows callbacks during Gui.Show in both
layouts; these guards prevent destroying the window still being constructed.
Likewise keep content, rendering, character packs, and OLE adapters separate.
Further broad consolidation would remove useful boundaries rather than reduce
the number of states the system must handle.
