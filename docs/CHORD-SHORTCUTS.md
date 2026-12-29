# Unified shortcuts and chords

## Enable chords

1. Open Tray > Settings > Unified Assist Settings > Shortcuts.
2. Use **Configure...** beside the pinned Chord leader summary. Use **Record...** next to Direct, then **Record**, press a modified keyboard shortcut (for example Ctrl+Win+J), release the keys and choose **Use recording**. The default leader is Win+W; you can change or clear it. Existing direct shortcuts remain unchanged.
3. In the same Shortcuts tab, search for an action and select it. Use **Record...** next to Chord. Choose one, two or three keys, click **Record**, press and release the keys in order, and select **Use recording**. You can also type a sequence (for example T U or T S P).
4. Switching rows/filters or saving stages valid direct and chord edits automatically. **Save** applies everything together. Cancel discards the draft. Clear an individual input to unbind that key or use **Clear** to remove both bindings.

Press and release the leader, then press and release the follow-up keys. The guide appears after roughly 350 ms of waiting. Escape, invalid keys, a foreground-window change, a detected mouse click, suspension or ten seconds of inactivity (reset when the leader is released and after each valid prefix) cancel the session. The dark-themed native guide opens at the lower-right of the foreground window's monitor, measures and wraps labels within that monitor's work area, and does not activate or intercept clicks. The Action Palette shows direct shortcuts and a compact Chord column containing only the one-to-three follow-up keys, without the leader. Chord labels reflect the original window's available bindings, including custom actions targeting built-in actions; the primary sequence is displayed and alternate sequences remain searchable. Search builds one catalogue and shortcut index for each palette opening, then filters that snapshot immediately as you type (no debounce). Reopening refreshes context and availability, and action dispatch still checks current availability. If its native window cannot be created, it falls back to a non-activating tooltip. ScrollLock and the emergency input unlock remain available.

## Starter assignments

| Keys after leader | Action |
|---|---|
| T U / T L | Uppercase / lowercase |
| T S / T C / T D | Spellcheck / text cleanup / quick lookup |
| N Q / N S | Quick Note / Scratchpad |
| F R / F E / F Z | Smart Rename / Extract Here / Archive |
| W R | Running Programs |
| C C / C P | Queue file copy / paste queued files |

### Expanded mnemonic groups

| Keys after leader | Action |
|---|---|
| F A O / P / I / D | AI organize / customer-project / invoices-documents / artwork |
| F I I / C / P / H | File info / content / properties / checksum |
| F B C / S / E / D / T / F / A | Compare / sizes / empty folders / duplicates / tree / templates / advanced selection |
| F N S / T / R / C / U | Simplify / translate / replace / CSV rename / undo |
| F L P / A / I | Pick link / paste link / inspect links |
| F M C / M / T / U / S | Create-and-move / move / transfer / unpack / simplify structure |
| F X E / S / J | Extract separately / split / join |
| F H B / A | Shelf bubble / add selection |
| F U Z / F U H | Undo last file operation / file operation history |
| F O / F P | Explorer / paste as file on desktop |
| F V D / T / I / L / G | Explorer details / thumbnails / large icons / list / grouping |
| T G / T B | General Text / Code Cleanup clipboard presets |
| T K I / C / L | Markdown inline / block / list |
| T F / T H / T J | Saved corrections / snippets / save snippet |
| N O / N I / N H / N V | QuickAdd / inbox / hide notes / show notes |
| N B V / L / A | Obsidian vault / last result / archive |
| W C / W H / W U / W T / W S | Clear dock / hide / restore / Task View / desktop |
| W M N / P | Move window to next / previous monitor |
| A S | Pause / resume automation |
| C X / C R / C A | Queue move / clear queue / append clipboard |
| I S / I R | Local AI settings / refresh models |
| G I / G B | GitHub issue / issue browser |
| Q T / Q W / Q S / Q P | Terminal here / Windows Terminal / search palette / pie |
| U C / U A / U I T / U I S / U L / U R | Calculator / advanced calculator / idle mouse toggle / idle settings / Input Lock / resource monitor |

Existing mappings remain unchanged. Expanded defaults migrate once, skip any already assigned action or exact/prefix collision (including custom scopes), and never reapply after being cleared. Context-specific and emergency controls retain their normal shortcuts. User-defined presets, scripts and actions are assigned individually through the shortcut editor.

These are editable, and only enabled actions whose context matches are offered.

## Custom actions and app-specific bindings

- **Add custom action...** in the Shortcuts tab uses the same action editor as Floater, QAP and Hot Corners. The default Recommended filter hides module-local and intrinsic controls; use Module-specific, Built-in, Custom or All actions to reveal them. The Action, Direct, Chord and Context columns show binding details, and search still matches module names.
- Choose a built-in action, send a keyboard shortcut, type text, launch/switch/open an app, or run a program/path/command. For **Send keyboard shortcut**, use **Record keys...** to capture the outgoing combination directly.
- Select an action and open **Advanced...**. Custom actions can specify an included executable name (e.g. Photoshop.exe) or a running app; leave it blank for global scope. Built-in actions retain their existing context. For any editable action (including the leader), exclude applications using comma-, semicolon- or newline-separated executable names or the running-app picker. Apply stages context changes; Cancel discards dialog-only edits. Exclusions narrow the existing scope for both direct and chord bindings. Excluding an app from the leader prevents opening the chord session there. The included app cannot also be excluded.
- After configuring the custom action, set its Direct and/or Chord bindings on the selected row and its optional application restrictions in Advanced. **Edit action** changes its behavior; **Remove** stages its deletion. No changes take effect until the single Unified Settings Save.
- **Setup actions...** opens a single editor for app-scoped scenarios. Add, edit or remove as many scenarios as needed: choose any built-in action from the shared catalog, enter or pick the application executable, optionally adjust the auto-generated label, and set a direct and/or chord shortcut. Changes are staged in the current Settings draft; **Save** applies them and **Cancel** discards them. The shipped default **Archive selection in Everything** scenario is a normal editable entry scoped to `everything.exe` with default `Win+Shift+Z`, so it can be changed, cleared or removed from the same dialog. The separate `Files`-scoped Archive shortcut remains its fallback when that application binding is cleared or removed.
- Archive Selection, Extract Archives Here and Extract to Separate Folders are available in the same built-in action picker, so a custom action or scenario can scope them to another file manager such as XYplorer.
- An exact application-specific binding takes precedence over a global fallback for the same direct key or chord. Duplicate bindings in overlapping contexts and ambiguous chord prefixes are rejected (e.g. T S and T S P cannot coexist in the same scope). Different executable scopes can reuse a binding.
- Intrinsic controls, mouse-position/physical-wheel actions and instant recovery/input-lock triggers retain their direct shortcuts; recovery actions can instead be chosen through the shared action catalog with its confirmation rules.
- Windows or other applications' reserved shortcuts cannot be fully detected. Sending input to elevated applications may be blocked by Windows.

## Keyboard recorder

The same native recorder is used for direct shortcuts, the chord leader, follow-up sequences and keys sent to external apps. Ctrl, Alt, Shift and Win are supported for direct and outgoing shortcuts; follow-up chord keys are unmodified letters/digits. The recorder previews keys live and accepts only after release. Direct shortcuts accept modifiers in any order while the main key is held. Invalid attempts show a specific reason and automatically rearm after all held keys are released; Escape, focus loss, suspension and timeout stop capture. A cancelled or timed-out recording never changes the draft. Escape cancels recording; F12 and ScrollLock are not captured so the existing emergency controls stay available. Enter those keys manually where allowed. Mouse/wheel inputs and advanced AHK Send expressions remain manually editable. The recorder is keyboard-only and does not run continuously.

## Configuration

Direct keys remain in Documents/UnifiedAssist/Modules.ini, including the leader and custom direct keys. Chord sequences, per-action excluded applications and custom item definitions remain in Documents/UnifiedAssist/ChordShortcuts.json. Unified Settings stages and validates both files together; runtime bindings and the previous chord file are restored on a reported save failure. The two files are not a single crash-atomic transaction. Invalid chord configuration is not automatically overwritten. No external dependency or persistent modal layer is introduced. Module changes retain the existing reload lifecycle. Restore shortcuts restores built-in defaults and clears custom bindings without deleting the custom actions.

## Validation

Run the existing Windows regression script from the repository root:

```powershell
powershell -File "1- Running/Tests/UnifiedSettings.Tests.ps1"
```

Run on a logged-in, interactive Windows desktop and avoid using the keyboard during synthetic input checks. It includes chord normalization, prefix collisions, persistence, direct application precedence, live InputHook dispatch, native guide focus/cleanup, Win-modifier recording, one/two/three-key sequences, outgoing Send syntax, unified draft creation and cancellation, one Save for both bindings, custom action deletion, Recommended/module-specific filtering, pinned leader, Advanced dialog cancellation, failed-save rollback, Escape, timeout and owner cleanup. Also manually try Photoshop/Explorer and a text editor, rapid sequences, focus changes, ScrollLock and emergency unlock, multi-monitor/DPI placement, and verify selected text remains intact.
