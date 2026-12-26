# Window Dock

Window Dock is an independent, always-on-top switcher for manually selected live windows. It is enabled by default but draws nothing until the first pin. It does not change the Windows taskbar or minimize a window when it is pinned.

- In the Action Palette, choose **Window Dock: Pin / unpin active window**. Assign the same action in the chord editor, QAP, Pie, Floater or the unified shortcut settings. No factory shortcut is assigned.
- **Select window to pin** lists eligible running windows. Selecting a pinned window unpins it.
- Click an icon to activate its exact window (restore it first if minimized). Hover for the title; middle-click or use the context menu to unpin.
- Drag an icon onto another icon to reorder. Drag the dotted grip to detach and move the dock.
- Use **Settings > Window Dock settings** for attachment, orientation, icon size, opacity, title tooltip and active indicator.
- Turn off Floater and the pins remain available in the independent dock. Turn off Window Dock itself to clear its session pins. Closing a pinned window removes its icon automatically.
- Preferences live in Documents/UnifiedAssist/WindowDock.json. Live HWNDs are never persisted or relaunched. The dock holds at most 32 windows and the chooser lists up to 60.

## Manual Windows validation

1. Pin two windows of the same application from the palette and from a chord; click each to verify exact identity and no focus stealing.
2. Minimize and restore one; close the other and verify its icon disappears. Reopen the application and verify it is not implicitly pinned.
3. Verify middle-click, context menu, chooser, clear-all, icon reorder and grip drag. Confirm empty dock is hidden.
4. Enable/disable Floater with pins present; drag Floater, expand its hover/notification dock, and check positioning on both edges and multiple monitors.
5. Change layout, size, opacity, tooltip and indicator; reload script and verify preferences but no persisted pins.
6. Check module enable/disable, elevated/unresponsive applications, 100/125/150% DPI and monitor disconnect. Verify no idle polling in the normal hook path and no stuck mouse capture.
7. Run the existing project validation on Windows with AutoHotkey v2 /ErrorStdOut. Runtime interaction, fullscreen and other topmost windows require manual testing.
