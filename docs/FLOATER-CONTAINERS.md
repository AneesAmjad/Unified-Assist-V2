# Shared dock and content containers

## Everyday use

Notifications and hover actions share one dock. Action icons appear when you
hover the character; notification icons remain available for their lifetime.
A divider separates actions from notifications in the horizontal layout.
The same content and interactions work in radial layout. Larger collections
of icons fall back to a bounded grid with a “more collections” selector.

In **Floater Settings → Bubbles** choose how notifications arrive and what they
collapse into. The default is **expanded preview → icon only**. The existing
compact title badge is also available. Icon sizing and horizontal/radial
layout are shared through **Appearance**.

| Gesture | Result |
| --- | --- |
| Hover a notification icon | Full temporary preview; moving away returns it to its previous mode |
| Click a notification icon | Open the expanded container |
| Click its header | Toggle expanded/collapsed mode |
| Drag its header or dock icon | Detach and move the container |
| Drag a file row | Copy the selected files to an external drop target |
| Hover the text icon | Preview the whole note above or below the dock |
| Drag the text body | Export the complete note |
| Drop files/text on a notification icon | Open its container and append the drop |
| Drop files/text inside a container | Append to that collection; duplicate paths are ignored |
| Drop files/text on the character | Add directly to the existing Shelf; no separate collection |
| Right-click a file | File actions for the selected rows, followed by container controls |
| Shift + right-click | Extended Windows file menu, including installed shell extensions |
| Right-click an icon or empty container area | Pin, rename, view mode, save, or dismiss |

Ctrl-click file rows to select several. The count control selects all. The
mixed container shows file rows and its text together; text and files are
exported separately, using their native Windows data formats.

Hover handoff has a short grace period so the preview stays open while moving
from its icon to its contents. Hovering an action icon only shows its label;
clicking executes the action. A held expanded container returns to its selected
collapsed mode after its inactivity timeout or an outside click. Pinning pauses
automatic collapse/dismissal; an icon can remain pinned without a large popup.

Dragging out offers **copy**, preserving original files. Moving a container only
moves its UI. Dismissing a container does not delete its files or Shelf entries.

## Pin, save, and independent copies

- **Pin** keeps a content snapshot, independent of subsequent live provider
  updates. Pinned collections retain full text and file references across restarts
  when **Restore pinned collections after restart** is enabled (default).
- **Save to Shelf** saves file references and complete text through the existing
  Shelf API.
- **Keep independent copies in Shelf** copies files into Shelf's cache and adds
  those copies to Shelf. It does not move originals or silently change the
  container's existing references.

Pinned content is written atomically to `Documents/UnifiedAssist/FloaterContainers.json`.
The file stores the complete text, not only its on-screen preview. Referenced
files remain at their original locations. Temporary notifications and hover
action definitions are not stored in this content file.

## File tools and installed applications

Use **Windows file menu…** (or Shift + right-click) for installed shell extensions,
including Send to and image resizing handlers where installed. The menu is built
from the actual selected file identities and supports selections from different
directories. Owner-drawn and lazy submenu messages are forwarded to
`IContextMenu2`/`IContextMenu3` using the Windows
[context-menu interfaces](https://learn.microsoft.com/en-us/windows/win32/shell/context-menu-reference).

**Open selection with an app…** chooses an executable and passes the selected
files to it. No application is installed or chosen automatically.

For reusable commands, select **Configure file tools…**. This opens
`Documents/UnifiedAssist/FloaterFileActions.json`. A disabled example is created
on first use. A tool definition looks like:

```json
{
  "version": 1,
  "tools": [
    {
      "name": "My image workflow",
      "enabled": true,
      "executable": "C:\\Tools\\MyImageApp.exe",
      "arguments": ["--open", "{files}"],
      "extensions": "png|jpg|jpeg|webp",
      "perFile": false
    }
  ]
}
```

Use the application's documented arguments. Each array element is one argument;
do not add surrounding quotes. `{files}` expands to one safely quoted argument
per selected path. `{file}` inserts the first path; with `perFile: true`, the
command runs separately for every selected file. `extensions: "*"` accepts all
file types. Tools with an extension filter appear only when the whole selection
matches. Commands launch the executable directly rather than being interpreted
as shell command text. Resize/send behavior is supplied by the selected app.

## Shared architecture

| Module | Owns |
| --- | --- |
| `floaterDock.ahk` | Action/notification entry models, icon rendering, hit testing, horizontal/radial placement, overflow, character following |
| `floaterContainers.ahk` | Content changes, view transitions, pin snapshots, restoration, selection and container menus |
| `floaterBubbles.ahk` | Reusable expanded/compact windows, lifecycle and existing provider publication API |
| `floaterDropTargets.ahk` | Per-window native IDropTarget objects and file/text format handling |
| `floaterFileActions.ahk` | Windows context menus and external application command adapters |
| `floaterHoverDock.ahk` | Existing hover-surface adapter and shared geometry helpers |

Providers still publish through `UA_FB_Publish` / `UA_FB_PublishFiles`; they do
not own dock windows. Hover surfaces still supply actions through the existing
action engine. Neither purpose duplicates the dock renderer. New content can be
appended through `UA_BC_Drop(id, paths, text)`; file tools can be added through
their JSON definitions without changing the renderer or watch-folder code.

Drop targets retain COM references per window and are revoked before UI teardown.
Hit testing uses numeric HWNDs rather than destroyed Gui references. Dock rebuilds
are deferred during native drag/drop. Every popup is placed outside the dock and
the character. Pinned/hidden notifications are retained; explicitly opening an icon
takes precedence over the popup-slot limit.

Dock construction is also serialized against synchronous native callbacks from
`Gui.Show` and OLE registration. Refresh, reposition, bubble painting and teardown
requests are queued while a build is active. Teardown takes precedence, and drag
completion wakes deferred rebuilds without a polling retry loop. The native tests
inject hide/refresh/destroy requests during `WM_WINDOWPOSCHANGED` for both layouts.

## Validation

Manually smoke-test icon display, both dock layouts, action/notification coexistence, hover/click transitions, header movement, mixed drops, OLE data objects, text export, pinned persistence, selection, Windows menu construction, argument quoting, overflow and teardown. Verify bubble, character, drag-race, appearance and watcher behavior when affected. Interactive operations inside third-party applications depend on those applications and their installed shell handlers.


## Compact notification dismissal and file-row layout

- Compact-title notifications keep an always-visible, 32px dismiss target in the header. It remains separate from the pin and item-count controls, including after an automatic collapse.
- Dismissing a notification removes only the temporary bubble representation; the source files and Shelf contents are unchanged. Use the header X in expanded/compact-title states, or right-click an icon-only dock notification and choose **Dismiss bubble**.
- Expanded file rows use separate icon and filename controls. Both align on the same first line; wrapped filename lines stay in the padded text column rather than flowing underneath the icon.
- Row height follows the measured wrapped line count with explicit vertical spacing. Long filenames retain their full visible name within the bounded row preview.
