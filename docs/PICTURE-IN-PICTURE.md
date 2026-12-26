# Picture in Picture

Picture in Picture keeps a browser's floating video window docked in the corner while you work, and expands it to the current monitor's work area when you need a larger view. It is enabled by default and only acts on browser PiP windows.

## Shortcuts

While the pointer is over a browser Picture-in-Picture window:

- Press **F** or **Middle mouse** to toggle full-work-area view. The expanded window is always on top; toggling again restores the saved position, size and topmost state.
- These two bindings are editable under **Tray > Settings > Unified Assist Settings > Shortcuts**. Both live in the **PiP** hover context, so they never capture typing or clicks elsewhere. They show under the module-specific filter.
- The **Picture in Picture: Toggle full screen** action is also available to the Action Palette, chords, Quick Access Popup, Pie and Floater. You can optionally assign it a global shortcut in Unified Assist Settings.

## Automatic sizing

Every 1.5 seconds, non-expanded PiP windows are moved to the bottom-right of the monitor's work area with a 16px margin and a 9:16 aspect ratio:

- 18% of work-area width normally.
- 36% of work-area width while a configured large application (default `Code.exe`) is active.

Use **Picture in Picture options...** in the Settings menu or the settings window to change the browser process list, large-application list, sizes, margin, or turn automatic position/size off. Options are saved to `Documents\UnifiedAssist\PictureInPicture.json`.

## Detection and lifecycle

- PiP windows are matched by a top-level visible browser process from the configured list (default `chrome.exe`, `vivaldi.exe`, `msedge.exe`, `firefox.exe`, `brave.exe`) and a title matching `Picture-in-Picture` or `Picture in Picture`.
- Disabling the module from Tray > Modules stops the timer and restores any windows expanded by the module.
- The PiP hover scope takes precedence over overlapping window or mouse shortcuts only while the pointer is over a PiP window.
