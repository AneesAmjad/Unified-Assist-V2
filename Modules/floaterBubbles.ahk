;=======================================================================
; FLOATER BUBBLE MANAGER
; Event-driven temporary bubbles beside the duck: recent exports, Shelf
; entries, queue contents, captures, completions and attention requests.
;
; Multiple independent bubbles stack vertically on whichever side of
; the duck has room. Each bubble owns its content, state, pinning and
; timers; Floater owns rendering, ordering and lifecycle. One shared
; scheduler runs only while bubbles exist — no idle polling.
;
; Pure helpers (UA_FB_Evaluate, UA_FB_ChooseVisible, UA_FB_Rank) are
; testable without a GUI. Each bubble reuses one GUI and one control
; pool for its whole life; controls are never rebuilt per render.
;=======================================================================
global UA_FB_Bubbles := []
global UA_FB_Dismissed := Map()  ; provider + group -> last dismissed content signature
global UA_FB_Sequence := 0
global UA_FB_Pending := []
global UA_FB_Sources := Map()      ; provider -> callback returning current spec
global UA_FB_PinnedKeys := []      ; persisted "provider|groupKey" restore list
global UA_FB_TimerOn := false
global UA_FB_Chip := 0
global UA_FB_ChipText := 0
global UA_FB_LastLayout := ""
global UA_FB_Drag := 0
global UA_FB_SettingsGui := 0
global UA_FB_AppearanceGui := 0

; Shared preview duration for dropped Shelf content and watched file announcements.
UA_FB_DropPreviewMs() => 4000

UA_FB_DefaultSettings() {
    return Map("maxVisible", 3, "collapseAfterMs", 5000, "dismissAfterMs", 20000,
        "expandOnHover", false, "middleClickPin", true, "restorePinned", false,
        "interactionVersion", 2,
        "motion", "balanced", "initialState", "expanded", "collapsedState", "bubble",
        "restoreContainers", true, "enabledProviders", Map("shelf", true,
            "queue", true, "inbox", true, "exports", true, "status", true))
}

; Migrate legacy multi-step hover/icon notifications once. Explicit
; provider content and pinned data stay untouched.
UA_FB_MigrateSettings(settings) {
    if !(settings is Map) || settings.Has("interactionVersion")
        return false
    settings["initialState"] := "expanded"
    settings["collapsedState"] := "bubble"
    settings["expandOnHover"] := false
    settings["interactionVersion"] := 2
    return true
}

UA_FB_Setting(name) {
    global UA_Floater_Config
    defaults := UA_FB_DefaultSettings()
    stored := UA_Floater_Config.Get("bubbles", 0)
    if !(stored is Map)
        return defaults[name]
    return stored.Get(name, defaults[name])
}

UA_FB_ProviderEnabled(provider) {
    enabled := UA_FB_Setting("enabledProviders")
    key := StrLower(provider)
    ; Status notifications are published as status:<source>.
    if SubStr(key, 1, 7) = "status:"
        key := "status"
    return !(enabled is Map) || !!enabled.Get(key, true)
}

UA_FB_ValidateSettings(settings) {
    if !(settings is Map)
        throw ValueError("Floater bubble settings must be an object.")
    for key, value in settings
        if !UA_FB_DefaultSettings().Has(key) && key != "pinnedKeys"
            throw ValueError("Unknown bubble setting: " key)
    maxVisible := settings.Get("maxVisible", 3)
    if !IsInteger(maxVisible) || maxVisible < 1 || maxVisible > 12
        throw ValueError("Bubble limit must be between 1 and 12.")
    for key in ["collapseAfterMs", "dismissAfterMs"] {
        ms := settings.Get(key, 0)
        if !IsInteger(ms) || ms < 0 || ms > 600000
            throw ValueError(key " must be between 0 and 600000 (0 disables).")
    }
    motion := settings.Get("motion", "balanced")
    for key in ["initialState", "collapsedState"]
        if !InStr("|icon|bubble|expanded|", "|" settings.Get(key, key = "initialState" ? "expanded" : "icon") "|")
            throw ValueError("Invalid bubble display state: " key)
    if settings.Get("collapsedState", "icon") = "expanded"
        throw ValueError("Collapsed state must be icon or compact title.")
    if !InStr("|quiet|balanced|expressive|", "|" motion "|")
        throw ValueError("Bubble motion must be quiet, balanced or expressive.")
    for key in ["expandOnHover", "middleClickPin", "restorePinned", "restoreContainers"]
        if settings.Has(key) && !(settings[key] is Integer)
            throw ValueError(key " must be true or false.")
    enabled := settings.Get("enabledProviders", UA_FB_DefaultSettings()["enabledProviders"])
    if !(enabled is Map)
        throw ValueError("Bubble source preferences must be an object.")
    for provider, on in enabled
        if !UA_FB_DefaultSettings()["enabledProviders"].Has(provider) || !(on is Integer)
            throw ValueError("Invalid bubble source preference: " provider)
}

;--- Publishing --------------------------------------------------------

; spec: Map("title", str, "items", [Map("label","x","path","y")*],
;     "text", str, "kind", "files"|"info", "priority", "normal"|"attention",
;     "groupKey", str, "progress", -1..100)
UA_FB_Publish(provider, spec) {
    Critical  ; render/lifecycle mutations must not interleave
    if !UA_ModuleEnabled("Floater") || !UA_FB_ProviderEnabled(provider)
        return
    if !(spec is Map)
        throw ValueError("Bubble spec must be an object.")
    if UA_FB_UserBusy() {
        UA_FB_Pending.Push([provider, UA_Item_Clone(spec)])
        UA_FB_EnsureTimer()  ; drain the first pending event, even with zero bubbles
        return
    }
    bubble := UA_FB_MergeOrCreate(provider, spec)
    if IsObject(bubble) {
        if !spec.Get("quietUpdate", false)
            bubble["activity"] := A_TickCount
        UA_FB_RefreshVisibility()
        UA_FB_RenderChanged()
    }
}

; Batched file handoff for external producers (e.g. ShareX after-capture
; commands). Group files exported together by passing them in one call.
UA_FB_PublishFiles(provider, title, paths, groupKey := "", quietUpdate := false, recallable := false, count := 0) {
    items := []
    for path in paths {
        SplitPath(path, &name)
        items.Push(Map("label", name != "" ? name : path, "path", path))
    }
    spec := Map("title", title, "items", items, "kind", "files",
        "groupKey", groupKey, "priority", "normal", "initialState", UA_FB_Setting("initialState"))
    if provider = "exports"
        spec["collapseAfterMs"] := UA_FB_DropPreviewMs()
    if recallable {
        spec["recallable"] := true
        spec["collapsedState"] := "icon"
        spec["collapseAfterMs"] := 5000
        spec["initialState"] := "expanded"
        spec["eventCount"] := count
    }
    if quietUpdate {
        spec["quietUpdate"] := true
        spec.Delete("initialState")
    }
    UA_FB_Publish(provider, spec)
    ; Watched exports can arrive without a cursor drag; acknowledge them
    ; by holding the duck receiving pose briefly instead of blipping
    ; through the full reaction in under half a second.
    if provider = "exports" && !quietUpdate && UA_ModuleEnabled("Floater")
        && !UA_FB_UserBusy()
        UA_FA_Hold("receiving", 1200)
}

UA_FB_ContentSignature(spec) {
    return Json.stringify([spec.Get("title", ""), spec.Get("kind", ""),
        spec.Get("text", ""), spec.Get("fullText", ""),
        spec.Get("items", []), spec.Get("actions", []),
        spec.Get("priority", "normal")], 0)
}

UA_FB_Identity(provider, groupKey) => StrLower(provider) Chr(31) groupKey

; Keep the in-session dismissal cache bounded. Watched export batches can
; use unique group IDs, and their history must not accumulate indefinitely.
UA_FB_RememberDismissed(provider, groupKey, signature) {
    global UA_FB_Dismissed
    identity := UA_FB_Identity(provider, groupKey)
    if !UA_FB_Dismissed.Has(identity) && UA_FB_Dismissed.Count >= 128 {
        oldest := ""
        for key in UA_FB_Dismissed {
            oldest := key
            break
        }
        if oldest != ""
            UA_FB_Dismissed.Delete(oldest)
    }
    UA_FB_Dismissed[identity] := signature
}

UA_FB_ClearDismissedProvider(provider) {
    global UA_FB_Dismissed
    prefix := StrLower(provider) Chr(31)
    for identity in UA_FB_Dismissed.Clone()
        if InStr(identity, prefix) = 1
            UA_FB_Dismissed.Delete(identity)
}

UA_FB_MergeOrCreate(provider, spec) {
    global UA_FB_Bubbles, UA_FB_Sequence, UA_FB_Dismissed
    groupKey := spec.Get("groupKey", "")
    identity := UA_FB_Identity(provider, groupKey)
    signature := UA_FB_ContentSignature(spec)
    ; A group refresh can only update its existing representation. Explicit
    ; dismissal or history eviction must not resurrect it.
    if spec.Get("quietUpdate", false) {
        for bubble in UA_FB_Bubbles
            if bubble["provider"] = provider && bubble["groupKey"] = groupKey && !bubble.Get("frozen", false)
                return UA_FB_MergeInto(bubble, spec)
        return 0
    }
    if UA_FB_Dismissed.Has(identity) {
        if UA_FB_Dismissed[identity] = signature
            return 0  ; dismissed content remains dismissed until it changes
        UA_FB_Dismissed.Delete(identity)
    }
    for bubble in UA_FB_Bubbles
        if bubble["provider"] = provider && bubble["groupKey"] = groupKey && !bubble.Get("frozen", false)
            return UA_FB_MergeInto(bubble, spec)
    now := A_TickCount
    bubble := Map("id", ++UA_FB_Sequence, "provider", provider,
        "groupKey", groupKey, "title", spec.Get("title", provider),
        "text", spec.Get("text", ""), "items", UA_FB_NormalizeItems(spec.Get("items", [])),
        "actions", UA_FB_NormalizeActions(spec.Get("actions", [])),
        "kind", spec.Get("kind", ""), "fullText", spec.Get("fullText", ""),
        "priority", spec.Get("priority", "normal"),
        "signature", signature,
        "progress", spec.Get("progress", -1),
        "state", spec.Get("initialState", UA_FB_Setting("initialState")),
        "returnState", spec.Get("collapsedState", UA_BC_CollapsedState()),
        "collapseMs", spec.Get("collapseAfterMs", 0),
        "hoverPreview", false, "heldOpen", false, "frozen", false,
        "recallable", spec.Get("recallable", false), "eventCount", spec.Get("eventCount", 0),
        "storageKey", spec.Get("storageKey", "collection-" A_NowUTC "-" A_TickCount "-" UA_FB_Sequence),
        "pinned", false,
        "created", now, "activity", now, "collapsedAt", 0, "visible", false, "presented", false,
        "paintedState", "", "everPresented", false, "animating", false,
        "gui", 0, "ctrl", 0, "scroll", 0, "selected", Map(),
        "h", UA_FB_HeaderHeight() + 10)
    bubble["attention"] := bubble["priority"] = "attention"
    UA_FB_Bubbles.Push(bubble)
    if bubble["recallable"]
        UA_FB_TrimWatchHistory()
    UA_FB_EnsureTimer()
    return bubble
}

; Bound only automatic watch history; never evict pinned, active or
; manually opened content. No separate notification GUI or disk history.
UA_FB_TrimWatchHistory() {
    global UA_FB_Bubbles
    dormant := []
    for index, bubble in UA_FB_Bubbles
        if UA_FB_IsDormantWatch(bubble)
            dormant.Push(index)
    excess := dormant.Length - 10
    loop Max(0, excess) {
        index := dormant[excess - A_Index + 1]
        UA_FB_ReleaseGui(UA_FB_Bubbles[index])
        UA_FB_Bubbles.RemoveAt(index)
    }
}

UA_FB_IsDormantWatch(bubble) {
    return bubble.Get("recallable", false) && bubble["state"] = "icon"
        && !bubble["pinned"] && !bubble.Get("frozen", false)
}

UA_FB_NormalizeActions(actions) {
    result := []
    if actions is Array
        for item in actions
            if item is Map
                result.Push(item)
    return result
}

UA_FB_MergeInto(bubble, spec) {
    bubble["signature"] := UA_FB_ContentSignature(spec)
    bubble["title"] := spec.Get("title", bubble["title"])
    if spec.Has("eventCount")
        bubble["eventCount"] := spec["eventCount"]
    items := spec.Get("items", 0)
    if items is Array {
        bubble["items"] := UA_FB_NormalizeItems(items)
        bubble["selected"] := Map()
    }
    actions := spec.Get("actions", 0)
    if actions is Array
        bubble["actions"] := UA_FB_NormalizeActions(actions)
    if spec.Get("text", "") != ""
        bubble["text"] := spec["text"]
    if spec.Has("fullText")
        bubble["fullText"] := spec["fullText"]
    if spec.Has("progress")
        bubble["progress"] := spec["progress"]
    if spec.Get("priority", "normal") = "attention"
        bubble["attention"] := true
    ; Explicit new-content announcements reveal their preview again.
    ; Refreshes of other providers preserve the user's current view.
    if spec.Get("initialState", "") = "expanded" && !bubble["pinned"] {
        bubble["state"] := "expanded"
        bubble["collapsedAt"] := 0
    }
    return bubble
}

UA_FB_NormalizeItems(items) {
    result := []
    for item in items {
        if !(item is Map)
            continue
        entry := Map("label", String(item.Get("label", "")), "path", String(item.Get("path", "")),
            "text", String(item.Get("text", "")))
        entry["kind"] := entry["path"] = "" ? "text" : ""
        if entry["path"] != "" {
            attr := FileExist(entry["path"])
            if attr
                entry["kind"] := InStr(attr, "D") ? "folder" : "file"
        }
        result.Push(entry)
    }
    return result
}

; Providers owning live data register a read-only source callback; when
; their data changes, open bubbles refresh without respawning.
UA_FB_SetSource(provider, callback) {
    global UA_FB_Sources
    UA_FB_Sources[StrLower(provider)] := callback
}

UA_FB_ProviderChanged(provider) {
    global UA_FB_Sources
    Critical
    key := StrLower(provider)
    if !UA_FB_Sources.Has(key) || !UA_FB_ProviderEnabled(key)
        return
    if UA_FB_UserBusy() {
        UA_FB_Pending.Push(["#changed", provider])
        UA_FB_EnsureTimer()
        return
    }
    spec := 0
    try spec := UA_FB_Sources[key].Call()
    UA_FB_SyncProvider(key, spec)
}

UA_FB_SyncProvider(provider, spec) {
    global UA_FB_Bubbles
    Critical
    existing := []
    for bubble in UA_FB_Bubbles
        if bubble["provider"] = provider && !bubble.Get("frozen", false)
            existing.Push(bubble)
    if !(spec is Map) || (spec.Get("items", []).Length = 0 && spec.Get("text", "") = "") {
        for bubble in existing
            UA_FB_Remove(bubble["id"], true)
        UA_FB_ClearDismissedProvider(provider)
        return
    }
    for bubble in existing {
        UA_FB_MergeInto(bubble, spec)
        bubble["activity"] := A_TickCount
    }
    if !existing.Length
        UA_FB_MergeOrCreate(provider, spec)
    UA_FB_RefreshVisibility()
    UA_FB_RenderChanged()
}

;--- Lifecycle ---------------------------------------------------------

; Pure decision: what should happen to this bubble at time now?
UA_FB_Evaluate(bubble, now, settings) {
    if UA_FB_IsDormantWatch(bubble)
        return "none"
    if bubble["pinned"] || bubble.Get("menuOpen", false) || UA_Files_State.Busy
        return "none"
    if UA_Drag_InProgress() || UA_CT_IsHovering(bubble.Get("id", 0)) || UA_FB_OurEditFocused()
        return "none"
    ; Overflow and placement must not consume a notification's display time.
    if bubble.Has("presented") && (!bubble["presented"] || !bubble["visible"])
        return "none"
    ; A clicked preview stays open until the user clicks outside/close.
    ; Only automatically presented previews use inactivity collapse.
    if bubble.Get("heldOpen", false)
        return "none"
    idle := now - bubble["activity"]
    ; A bubble can carry its own faster collapse clock (the Shelf bubble
    ; confirms a drop for four seconds instead of the global default).
    own := bubble.Get("collapseMs", 0)
    collapse := own ? own : settings["collapseAfterMs"]
    dismiss := settings["dismissAfterMs"]
    if bubble["state"] = "expanded" && collapse > 0 && idle >= collapse
        return "collapse"
    if dismiss > 0 {
        ; "Dismiss after further inactivity": the dismiss window starts
        ; when the bubble collapsed, or from last activity if never expanded.
        base := bubble["collapsedAt"] ? bubble["collapsedAt"] : bubble["activity"]
        if now - base >= dismiss
            return "dismiss"
    }
    return "none"
}

UA_FB_Tick() {
    global UA_FB_Bubbles, UA_FB_Pending, UA_FB_TimerOn, UA_FB_LastLayout
    if UA_Floater_MenuState.Open
        return
    ; This timer destroys GUIs; it must never interrupt a render that
    ; still holds the destroyed window's handle.
    Critical
    now := A_TickCount
    lifecycleChanged := false
    settings := Map("collapseAfterMs", UA_FB_Setting("collapseAfterMs"),
        "dismissAfterMs", UA_FB_Setting("dismissAfterMs"))
    ; A stationary pointer is still user interaction: do not dismiss a
    ; bubble merely because WM_MOUSEMOVE has stopped firing.
    MouseGetPos(, , &hoverHwnd, &hoverControl, 2)
    hoveredBubble := UA_FB_BubbleAt(hoverHwnd)
    hoveredIconId := UA_Dock_EntryAt(hoverControl ? hoverControl : hoverHwnd).Get("bubbleId", 0)
    for bubble in UA_FB_Bubbles.Clone() {
        if (IsObject(hoveredBubble) && bubble["id"] = hoveredBubble["id"]) || hoveredIconId = bubble["id"] {
            bubble["activity"] := now
            continue
        }
        action := UA_FB_Evaluate(bubble, now, settings)
        if action = "collapse" {
            UA_BC_Collapse(bubble)
            lifecycleChanged := true
        } else if action = "dismiss"
            UA_FB_Remove(bubble["id"])
    }
    if !UA_FB_UserBusy() && UA_FB_Pending.Length {
        queued := UA_FB_Pending
        UA_FB_Pending := []
        for entry in queued {
            if entry[1] = "#changed"
                UA_FB_ProviderChanged(entry[2])
            else {
                bubble := UA_FB_MergeOrCreate(entry[1], entry[2])
                if IsObject(bubble) && !entry[2].Get("quietUpdate", false)
                    bubble["activity"] := A_TickCount
            }
        }
        UA_FB_RefreshVisibility()
        UA_FB_RenderChanged()
    }
    ; Reflow is event-driven. Recalculating geometry on each lifecycle tick
    ; makes the shelf jump as dock hover bounds change.
    if lifecycleChanged {
        UA_FB_TrimWatchHistory()
        if UA_FB_Bubbles.Length
            UA_FB_RenderChanged()
    }
    needsTimer := UA_FB_Pending.Length > 0
    for bubble in UA_FB_Bubbles {
        if UA_FB_IsDormantWatch(bubble)
            continue
        if !bubble["pinned"] || bubble["state"] = "expanded" {
            needsTimer := true
            break
        }
    }
    if !needsTimer {
        ; A pinned icon-only dock needs no periodic lifecycle checks.
        UA_FB_TimerOn := false
        SetTimer(UA_FB_Tick, 0)
        if !UA_FB_Bubbles.Length
            UA_FB_LastLayout := ""
    }
}

UA_FB_EnsureTimer() {
    global UA_FB_TimerOn
    if !UA_FB_TimerOn {
        UA_FB_TimerOn := true
        SetTimer(UA_FB_Tick, 400)
    }
}

UA_FB_HasExpanded() {
    global UA_FB_Bubbles
    for bubble in UA_FB_Bubbles
        if bubble["state"] = "expanded"
            return true
    return false
}

UA_FB_Remove(id, immediate := false) {
    global UA_FB_Bubbles, UA_FB_Dismissed
    Critical
    for index, bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            ; Dismiss is immediate and final. No delayed fade callback can
            ; race with a new notification or resurrect a stale GUI.
            wasPinned := bubble["pinned"]
            if !immediate
                UA_FB_RememberDismissed(bubble["provider"], bubble["groupKey"], bubble.Get("signature", ""))
            UA_FB_ReleaseGui(bubble)
            UA_FB_Bubbles.RemoveAt(index)
            if wasPinned
                UA_BC_SavePinned()
            break
        }
    UA_FB_RefreshVisibility()
    UA_FB_RenderChanged()
}

; Dismiss affects only the temporary representation; provider data stays.
UA_FB_Dismiss(id, *) => UA_FB_Remove(id)

UA_FB_UserBusy() {
    if GetKeyState("LButton", "P") || GetKeyState("RButton", "P")
        return true
    if UA_Drag_InProgress()
        return true
    return UA_FB_OurEditFocused()
}

UA_FB_OurEditFocused() {
    hwnd := DllCall("GetFocus", "Ptr")
    if !hwnd
        return false
    ctrl := 0
    try ctrl := GuiCtrlFromHwnd(hwnd)
    if !IsObject(ctrl) || ctrl.Type != "Edit"
        return false
    return UA_FS_IsSurfaceWindow(ctrl.Gui.Hwnd)
}

;--- Visibility selection ---------------------------------------------

UA_FB_Rank(bubble) {
    ; Higher rank wins a visible slot: pinned, then attention, then the
    ; rest ordered newest first.
    tier := bubble["pinned"] ? 2 : bubble["attention"] ? 1 : 0
    if bubble["id"] = UA_BC_State.ActiveId
        tier := 3 ; explicitly opening an icon must reveal it, even with pinned popups
    ; Sequence ids are monotonic; a tick-based subtraction used to rank
    ; older bubbles ahead of new export notifications.
    return tier * 1000000000 + bubble["id"]
}

; Pure: which bubbles are visible and how many overflowed?
UA_FB_ChooseVisible(bubbles, maxVisible) {
    ordered := []
    for bubble in bubbles
        ordered.Push(bubble)
    UA_Provider_Sort(ordered, (a, b) => UA_FB_Rank(a) > UA_FB_Rank(b) ? -1 : UA_FB_Rank(a) < UA_FB_Rank(b) ? 1 : 0)
    visible := [], overflow := 0
    for index, bubble in ordered {
        if index <= maxVisible
            visible.Push(bubble)
        else
            overflow++
    }
    return Map("visible", visible, "overflow", overflow)
}

UA_FB_RefreshVisibility() {
    global UA_FB_Bubbles
    popups := []
    for bubble in UA_FB_Bubbles
        if bubble["state"] != "icon"
            popups.Push(bubble)
    choice := UA_FB_ChooseVisible(popups, UA_FB_Setting("maxVisible"))
    wasVisible := Map()
    for bubble in UA_FB_Bubbles
        wasVisible[bubble["id"]] := bubble["visible"]
    for bubble in UA_FB_Bubbles
        bubble["visible"] := bubble["state"] = "icon"
    for bubble in choice["visible"] {
        bubble["visible"] := true
        if !wasVisible[bubble["id"]] {
            bubble["activity"] := A_TickCount
            if bubble["collapsedAt"]
                bubble["collapsedAt"] := A_TickCount
        }
    }
    UA_FB_UpdateChip(choice["overflow"])
}

; Rotate: demote the least important visible bubble, promote the best
; hidden one. Pinned and attention bubbles stay reachable this way.
UA_FB_Rotate(*) {
    global UA_FB_Bubbles
    Critical
    hidden := []
    for bubble in UA_FB_Bubbles
        if !bubble["visible"]
            hidden.Push(bubble)
    if !hidden.Length
        return
    best := hidden[1]
    for bubble in hidden
        if UA_FB_Rank(bubble) > UA_FB_Rank(best)
            best := bubble
    worst := 0
    for bubble in UA_FB_Bubbles {
        if !bubble["visible"]
            continue
        if bubble["pinned"]
            continue
        if bubble["attention"] && UA_FB_Rank(worst || bubble) < 100
            continue
        if !IsObject(worst) || bubble["activity"] < worst["activity"]
            worst := bubble
    }
    if !IsObject(worst)
        return
    worst["visible"] := false
    best["visible"] := true
    best["activity"] := A_TickCount
    if best["collapsedAt"]
        best["collapsedAt"] := A_TickCount
    UA_FB_RenderChanged()
}

;--- Rendering ---------------------------------------------------------

UA_FB_BubbleWidth() => 336

; A collapsed title is a real compact chip, not a mostly empty 264px
; content window. Expanded bubbles keep their usual width and row layout.
UA_FB_DisplayWidth(bubble) {
    if bubble["state"] != "bubble"
        return UA_FB_BubbleWidth()
    ; Keep enough room for the pin, a readable title, item count and a
    ; genuinely clickable dismiss target in the compact notification.
    caption := StrLengthClamp(bubble["title"], 32)
    return Max(208, Min(336, 144 + UA_FB_TextPxWidth(caption)))
}

UA_FB_HeaderHeight() => 38
UA_FB_RowHeight() => 22

;--- Measuring ---------------------------------------------------------

; Pixel width of a string in the bubble's actual GUI font (Segoe UI 10pt; the
; window has no DPI scaling, so logical pixels are the truth). Falls
; back to an average-char estimate on failure; the row and body
; controls word-wrap, so a slightly wide estimate can never clip.
global UA_FB_MeasureFont := 0
global UA_FB_MeasureDpi := 0

UA_FB_ReleaseMeasureFont(*) {
    global UA_FB_MeasureFont
    if UA_FB_MeasureFont {
        DllCall("DeleteObject", "Ptr", UA_FB_MeasureFont)
        UA_FB_MeasureFont := 0
    }
}

UA_FB_TextPxWidth(text) {
    global UA_FB_MeasureFont, UA_FB_MeasureDpi
    static cache := Map(), exitRegistered := false
    dpi := A_ScreenDPI
    if UA_FB_MeasureDpi != dpi {
        UA_FB_ReleaseMeasureFont()
        UA_FB_MeasureDpi := dpi
        cache.Clear()
    }
    cacheable := StrLen(text) <= 256
    if cacheable && cache.Has(text)
        return cache[text]

    width := Round(StrLen(text) * 5.8)
    hdc := 0, oldFont := 0
    try {
        if !UA_FB_MeasureFont {
            UA_FB_MeasureFont := DllCall("CreateFontW", "Int", -Round(10 * dpi / 72),
                "Int", 0, "Int", 0, "Int", 0, "UInt", 400,
                "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 0,
                "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 0,
                "Str", "Segoe UI", "Ptr")
            if !UA_FB_MeasureFont
                throw Error("Could not create measurement font.")
            if !exitRegistered {
                OnExit(UA_FB_ReleaseMeasureFont)
                exitRegistered := true
            }
        }
        hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !hdc
            throw Error("Could not obtain a measurement DC.")
        oldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", UA_FB_MeasureFont, "Ptr")
        if !oldFont || oldFont = -1
            throw Error("Could not select the measurement font.")
        size := Buffer(8, 0)
        if DllCall("GetTextExtentPoint32W", "Ptr", hdc, "Str", text,
            "Int", StrLen(text), "Ptr", size)
            width := NumGet(size, 0, "Int")
    } catch {
        ; Keep a conservative fallback if the Windows drawing API is unavailable.
    } finally {
        if hdc {
            if oldFont && oldFont != -1
                DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont)
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
        }
    }
    if cacheable {
        if cache.Count >= 512
            cache.Clear()
        cache[text] := width
    }
    return width
}

;--- Rows --------------------------------------------------------------

UA_FB_LabelChars() => 36
UA_FB_PreviewChars() => 40

UA_FB_EntryGlyph(entry) => entry["kind"] = "folder" ? "▣" : entry["kind"] = "file" ? "▤" : "◆"
; Wrap a word sequence inside the filename column using real pixel
; budgets. Long words (including URLs and long filenames) hard-break.
UA_FB_WrapText(text, firstBudget, restBudget) {
    out := ""
    line := ""
    budget := firstBudget
    Loop Parse, text, " " {
        word := A_LoopField
        if word = ""
            continue
        candidate := line != "" ? line . " " . word : word
        if line != "" && UA_FB_TextPxWidth(candidate) > budget {
            out .= line . "`n"
            line := word
            budget := restBudget
        } else
            line := candidate
        while StrLen(line) > 1 && UA_FB_TextPxWidth(line) > budget {
            cut := StrLen(line)
            while cut > 1 && UA_FB_TextPxWidth(SubStr(line, 1, cut)) > budget
                cut--
            out .= SubStr(line, 1, cut) . "`n"
            line := SubStr(line, cut + 1)
            budget := restBudget
        }
    }
    return out . line
}

; Expanded file names wrap across multiple lines. Long text remains
; available via the full-text viewer instead of inflating the popup.
UA_FB_EntryPreview(label, prefix, expanded := false, isFile := false, textBudget := 0) {
    budget := textBudget ? textBudget : UA_FB_BubbleWidth() - 24
    first := Max(80, budget - UA_FB_TextPxWidth(prefix))
    ; Full data stays on the item; only the rendered preview is bounded.
    normalized := Trim(RegExReplace(label, "\s+", " "))
    previewText := expanded && isFile ? normalized
        : StrLengthClamp(normalized, expanded ? 400 : UA_FB_PreviewChars() * 4)
    wrapped := UA_FB_WrapText(previewText, first, budget)
    if wrapped = ""
        return ""
    pieces := StrSplit(wrapped, "`n")
    limit := expanded ? (isFile ? 8 : 4) : 2
    preview := ""
    Loop Min(limit, pieces.Length)
        preview .= (A_Index = 1 ? "" : "`n") pieces[A_Index]
    if pieces.Length > limit
        preview .= "…"
    return preview
}

UA_FB_PreviewLines(entry, expanded := false) {
    if entry["label"] = ""
        return 1
    ; Keep the glyph in a fixed leading column. The filename wraps only
    ; within its own padded column, with enough width for the real control.
    preview := UA_FB_EntryPreview(entry["label"], "", expanded,
        entry["path"] != "", UA_FB_BubbleWidth() - 64)
    StrReplace(preview, "`n", "", , &count)
    return count + 1
}

UA_FB_ItemRowHeight(entry, expanded := false) {
    lines := UA_FB_PreviewLines(entry, expanded)
    ; 20px line rhythm plus 12px vertical breathing room prevents
    ; multi-line filenames from clipping or colliding with adjacent rows.
    return lines > 1 ? 20 * lines + 12 : 32
}

UA_FB_MaxRows(bubble) {
    switch bubble["state"] {
        case "expanded": return 4
        case "peek": return 3
    }
    return 0
}

UA_FB_HeightFor(bubble) {
    ; The compact title uses its measured width and header height only:
    ; no dead background band below the content.
    if bubble["state"] = "bubble" || bubble["state"] = "icon"
        return UA_FB_HeaderHeight()
    maxRows := UA_FB_MaxRows(bubble)
    ; RenderRows starts its first row at y=40 (= header + 2px gap) and
    ; advances by each row's real height, so the maths mirror that.
    height := UA_FB_HeaderHeight() + 2
    if bubble["items"].Length {
        maxOffset := Max(0, bubble["items"].Length - maxRows)
        Loop maxRows {
            dataIndex := Min(bubble["scroll"], maxOffset) + A_Index
            if dataIndex > bubble["items"].Length
                break
            height += UA_FB_ItemRowHeight(bubble["items"][dataIndex], bubble["state"] = "expanded")
        }
    } else if bubble["text"] != "" {
        ; Body previews wrap across the full control width exactly the
        ; way the painted control does; cap the preview at six lines.
        budget := UA_FB_BubbleWidth() - 28
        lines := 0
        ; Only geometry is estimated: the Edit control still receives every
        ; character and offers native scrolling. Bound measurement work.
        Loop Parse, StrLengthClamp(UA_BC_Text(bubble), 1200), "`n" {
            wrapped := UA_FB_WrapText(A_LoopField, budget, budget)
            StrReplace(wrapped, "`n", "", , &piece)
            lines += piece + 1
        }
        height += Min(lines, 6) * 16
    }
    if bubble["items"].Length > maxRows
        height += 18
    ; Existing queue/module actions stay reachable in expanded state.
    if bubble["state"] = "expanded" {
        height += bubble["actions"].Length * UA_FB_RowHeight()
        if bubble["items"].Length || bubble["kind"] = "text"
            height += 28  ; Copy content without opening Shelf
    }
    if bubble["kind"] = "mixed" && bubble["state"] = "expanded"
        height += 84
    return height + 6
}

; One GUI plus one control pool per bubble for its entire life; renders
; only update texts, positions and visibility (targeted invalidation).
UA_FB_EnsureControls(bubble) {
    if IsObject(bubble["ctrl"])
        return bubble["ctrl"]
    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 -DPIScale", "Floater bubble")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.BackColor := Theme.Get("SurfaceElevated")
    g.MarginX := 0, g.MarginY := 0
    width := UA_FB_DisplayWidth(bubble)
    pin := g.AddText("x8 y8 w22 h22 +0x100 +0x200 Center c" Theme.Get("TextMuted")
        " BackgroundTrans", "○")
    pin.OnEvent("Click", UA_FB_TogglePin.Bind(bubble["id"]))
    caption := g.AddText("x38 y8 w" Max(64, width - 134) " h22 +0x100 c" Theme.Get("TextPrimary")
        " BackgroundTrans", "")
    ; The count and dismiss affordance remain separate, non-overlapping
    ; header controls in both expanded and compact-title states.
    count := g.AddText("x" width - 84 " y8 w32 h22 +0x100 +0x200 Center c"
        Theme.Get("TextSecondary") " BackgroundTrans", "")
    count.OnEvent("Click", UA_FB_SelectAll.Bind(bubble["id"]))
    close := g.AddText("x" width - 42 " y6 w32 h26 +0x100 +0x200 Center c"
        Theme.Get("TextSecondary") " Background" Theme.Get("Surface"), "×")
    close.OnEvent("Click", UA_FB_Dismiss.Bind(bubble["id"]))
    g.OnEvent("ContextMenu", UA_BC_MenuEvent.Bind(bubble["id"]))
    g.OnEvent("DropFiles", (guiObj, ctrlObj, files, *) => UA_BC_Drop(bubble["id"], files))
    UA_CT_Register(g.Hwnd, bubble["id"])
    bubble["ctrl"] := Map("gui", g, "pin", pin, "caption", caption,
        "count", count, "close", close, "rows", [], "actrows", [],
        "more", 0, "body", 0, "copy", 0)
    return bubble["ctrl"]
}

UA_FB_ReleaseGui(bubble) {
    ctrl := bubble["ctrl"]
    ; Native teardown sends mouse-leave messages. Detach the model before
    ; destroying its window so a re-entrant hook cannot read a dead Gui.
    bubble["ctrl"] := 0
    bubble["gui"] := 0
    bubble["renderKey"] := ""
    if IsObject(ctrl) {
        UA_CT_Revoke(ctrl["gui"].Hwnd)
        UA_FM_Cancel(ctrl["gui"].Hwnd)
        ctrl["gui"].Destroy()
    }
    bubble["scroll"] := 0
}

UA_FB_RenderKey(bubble) {
    selection := "", labels := []
    for index in bubble["selected"]
        selection .= index ","
    for action in bubble["actions"]
        labels.Push(action.Get("label", "action"))
    return Json.stringify([bubble["state"], bubble["title"], bubble["kind"],
        bubble["text"], bubble.Get("fullText", ""), bubble["items"], labels,
        bubble["pinned"], bubble["scroll"], selection], 0)
}

UA_FB_RenderBubble(bubble) {
    Critical
    DetectHiddenWindows true  ; raw Win* calls below must resolve hidden windows
    if !bubble["visible"] || bubble["state"] = "icon" {
        if IsObject(bubble["ctrl"]) {
            UA_FM_Cancel(bubble["ctrl"]["gui"].Hwnd)
            bubble["ctrl"]["gui"].Hide()
        }
        return
    }
    if bubble.Get("painting", false) {
        UA_DockState.PendingBubbles := true
        UA_Dock_ScheduleDrain()
        return
    }
    ctrl := UA_FB_EnsureControls(bubble)
    if !WinExist("ahk_id " ctrl["gui"].Hwnd) {
        ; The window was lost behind our back; rebuild once and record it.
        UA_Diag_Record("Floater bubbles", "Bubble GUI stale before render",
            Error("hwnd=" ctrl["gui"].Hwnd))
        bubble["ctrl"] := 0
        ctrl := UA_FB_EnsureControls(bubble)
    }
    key := UA_FB_RenderKey(bubble)
    if bubble.Get("renderKey", "") = key {
        if bubble.Get("everPresented", false)
            && !DllCall("IsWindowVisible", "Ptr", ctrl["gui"].Hwnd)
            ctrl["gui"].Show("NA")
        return
    }
    ; Paint the target state directly. Transitions never own model state.
    bubble["painting"] := true
    try {
        UA_FB_PaintBubble(bubble, ctrl)
        bubble["renderKey"] := key
        bubble["paintCount"] := bubble.Get("paintCount", 0) + 1
    } catch as err {
        UA_Diag_Record("Floater bubbles", "Bubble render failed; rebuilt", err)
        UA_FB_ReleaseGui(bubble)
        UA_FB_PaintBubble(bubble, UA_FB_EnsureControls(bubble))
        bubble["renderKey"] := key
        bubble["paintCount"] := bubble.Get("paintCount", 0) + 1
    } finally {
        bubble["painting"] := false
    }
    bubble["paintedState"] := bubble["state"]
    ; No height/fade animation: the same GUI is repainted at its final size.
}

UA_FB_PaintBubble(bubble, ctrl) {
    g := ctrl["gui"]
    width := UA_FB_DisplayWidth(bubble)
    ctrl["caption"].Move(38, 8, Max(64, width - 134), 22)
    ctrl["count"].Move(width - 84, 8, 32, 22)
    ctrl["close"].Move(width - 42, 6, 32, 26)
    ctrl["pin"].Visible := true
    ctrl["caption"].Visible := true
    ctrl["close"].Visible := true
    ctrl["pin"].Text := bubble["pinned"] ? "●" : "○"
    ctrl["pin"].Opt("c" Theme.Get(bubble["pinned"] ? "Accent" : "TextMuted"))
    ctrl["caption"].Text := StrLengthClamp(bubble["title"], 32)
    itemCount := bubble["selected"].Count ? bubble["selected"].Count : bubble["items"].Length
    countLabel := itemCount > 999 ? "999+" : String(itemCount)
    ctrl["count"].Text := itemCount ? (bubble["selected"].Count ? "✓" : "") . countLabel : ""
    ctrl["count"].Visible := itemCount > 0
    ; Gui.Opt does not accept ±Redraw (that is a GuiControl option) and
    ; there is no WinSetRedraw built-in; window-level batching goes
    ; through WM_SETREDRAW, then WinRedraw forces the repaint. Note:
    ; SendMessage()'s 4th parameter is a CONTROL spec, not WinTitle —
    ; call the API directly to avoid title/control resolution entirely.
    DllCall("SendMessageW", "Ptr", g.Hwnd, "UInt", 0x000B, "UPtr", 0, "Ptr", 0) ; WM_SETREDRAW off
    for row in ctrl["rows"] {
        row["icon"].Visible := false
        row["label"].Visible := false
    }
    if IsObject(ctrl["more"])
        ctrl["more"].Visible := false
    if IsObject(ctrl["body"])
        ctrl["body"].Visible := false
    if IsObject(ctrl["copy"])
        ctrl["copy"].Visible := false
    if bubble["state"] != "bubble" {
        if bubble["items"].Length
            UA_FB_RenderRows(bubble, ctrl)
        else if bubble["text"] != "" {
            body := UA_FB_EnsureBody(bubble, ctrl)
            content := UA_BC_Text(bubble)
            if body.Value != content
                body.Value := content
            body.Visible := true
            if bubble["state"] = "expanded" && bubble["kind"] = "text" {
                copy := UA_FB_EnsureCopy(bubble, ctrl)
                copy.Text := "  ⎘  Copy or drag note"
                copy.Move(12, UA_FB_HeightFor(bubble) - 30, UA_FB_BubbleWidth() - 24, 23)
                copy.Visible := true
            }
        }
    }
    if bubble["kind"] = "mixed" && bubble["state"] = "expanded" {
        body := UA_FB_EnsureBody(bubble, ctrl)
        content := UA_BC_Text(bubble)
        if body.Value != content
            body.Value := content
        body.Move(12, UA_FB_HeightFor(bubble) - 82, width - 24, 72)
        body.Visible := true
    }
    DllCall("SendMessageW", "Ptr", g.Hwnd, "UInt", 0x000B, "UPtr", 1, "Ptr", 0) ; WM_SETREDRAW on
    WinRedraw("ahk_id " g.Hwnd)
    height := UA_FB_HeightFor(bubble)
    bubble["h"] := height
    ; Keep a brand-new bubble hidden until the layout has anchored it.
    ; Showing at a default location first makes it flash above the duck.
    if bubble.Get("everPresented", false)
        g.Show("NA w" width " h" height)
    else
        g.Show("Hide w" width " h" height)
    ; Layout can cancel/replace a window's animation with a position move.
    ; Never depend on an opacity animation to make a notification visible.
    WinSetTransparent(230, "ahk_id " g.Hwnd) ; 90% of 255, rounded
}

UA_FB_RenderRows(bubble, ctrl) {
    maxRows := UA_FB_MaxRows(bubble)
    maxOffset := Max(0, bubble["items"].Length - maxRows)
    if bubble["scroll"] > maxOffset
        bubble["scroll"] := maxOffset
    y := 40
    shown := 0
    for index, entry in bubble["items"] {
        if shown >= maxRows
            break
        dataIndex := bubble["scroll"] + shown + 1
        if dataIndex > bubble["items"].Length
            break
        entry := bubble["items"][dataIndex]
        row := UA_FB_EnsureRow(bubble, ctrl, shown + 1)
        selected := bubble["selected"].Has(dataIndex)
        glyph := UA_FB_EntryGlyph(entry)
        expanded := bubble["state"] = "expanded"
        preview := UA_FB_EntryPreview(entry["label"], "", expanded,
            entry["path"] != "", UA_FB_BubbleWidth() - 64)
        rowH := UA_FB_ItemRowHeight(entry, expanded)
        row["icon"].Text := selected ? "✓" : glyph
        row["icon"].Opt("c" Theme.Get(selected ? "Accent" : "TextSecondary"))
        row["icon"].Move(14, y + 5, 24, 22)
        row["icon"].Visible := true
        row["label"].Text := preview
        row["label"].Move(46, y + 4, UA_FB_BubbleWidth() - 64, rowH - 8)
        row["label"].Visible := true
        y += rowH

        shown++
    }
    if maxOffset > 0 {
        more := UA_FB_EnsureMore(bubble, ctrl)
        more.Text := "… " maxOffset " more (wheel to scroll)"
        more.Move(12, y, UA_FB_BubbleWidth() - 24, 16)
        more.Visible := true
        y += 18
    }
    if bubble["state"] = "expanded" {
        for actionIndex, action in bubble["actions"] {
            row := UA_FB_EnsureActionRow(bubble, ctrl, actionIndex)
            row.Text := "  ⌘  " StrLengthClamp(action.Get("label", "action"), UA_FB_LabelChars())
            row.Move(12, y, UA_FB_BubbleWidth() - 24, 20)
            row.Visible := true
            y += UA_FB_RowHeight()
        }
        if bubble["items"].Length {
            copy := UA_FB_EnsureCopy(bubble, ctrl)
            copy.Text := "  ⎘  Copy " (bubble["selected"].Count ? bubble["selected"].Count " selected" : "all items")
            copy.Move(12, y + 3, UA_FB_BubbleWidth() - 24, 23)
            copy.Visible := true
        }
    }
}

UA_FB_EnsureRow(bubble, ctrl, index) {
    while ctrl["rows"].Length < index {
        slot := ctrl["rows"].Length + 1
        ; A dedicated icon and filename column keep the file glyph aligned
        ; with the first line; wrapped filename lines remain inside their
        ; own padded column instead of colliding with or indenting the icon.
        icon := ctrl["gui"].AddText("x14 y0 w24 h26 +0x100 +0x200 Center c"
            Theme.Get("TextSecondary") " BackgroundTrans", "")
        icon.OnEvent("DoubleClick", UA_FB_RowDouble.Bind(bubble["id"], slot))
        label := ctrl["gui"].AddText("x46 y0 w" UA_FB_BubbleWidth() - 64 " h26 +0x80 c"
            Theme.Get("TextPrimary") " BackgroundTrans", "")
        label.OnEvent("DoubleClick", UA_FB_RowDouble.Bind(bubble["id"], slot))
        ctrl["rows"].Push(Map("icon", icon, "label", label))
    }
    return ctrl["rows"][index]
}

UA_FB_EnsureCopy(bubble, ctrl) {
    if !IsObject(ctrl["copy"]) {
        copy := ctrl["gui"].AddText("x12 y0 w" UA_FB_BubbleWidth() - 24 " h23 +0x100 +0x200 c"
            Theme.Get("Accent") " Background" Theme.Get("Surface"), "")
        copy.OnEvent("Click", UA_FB_CopySelected.Bind(bubble["id"]))
        ctrl["copy"] := copy
    }
    return ctrl["copy"]
}

UA_FB_CopySelected(id, *) {
    global UA_FB_Bubbles
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            if bubble["kind"] = "text" {
                if bubble.Get("fullText", "") != "" {
                    A_Clipboard := UA_BC_Text(bubble)
                    UA_Floater_ShowDropFeedback("Text copied", true)
                }
                bubble["activity"] := A_TickCount
                return
            }
            paths := [], texts := []
            for index, item in bubble["items"] {
                if bubble["selected"].Count && !bubble["selected"].Has(index)
                    continue
                if item["path"] != "" && FileExist(item["path"])
                    paths.Push(item["path"])
                else if item["path"] = "" {
                    value := item.Get("text", "") != "" ? item["text"] : item["label"]
                    if value != ""
                        texts.Push(value)
                }
            }
            if paths.Length && UA_Shelf_SetFileClipboard(paths, false)
                UA_Floater_ShowDropFeedback("Copied " paths.Length " file reference(s)", true)
            else if texts.Length {
                A_Clipboard := UA_Shelf_Join(texts)
                UA_Floater_ShowDropFeedback("Text copied", true)
            } else
                UA_Floater_ShowDropFeedback("Could not copy selected entries", false)
            bubble["activity"] := A_TickCount
            return
        }
}

UA_FB_EnsureActionRow(bubble, ctrl, index) {
    while ctrl["actrows"].Length < index {
        row := ctrl["gui"].AddText("x12 y0 w" UA_FB_BubbleWidth() - 24 " h20 +0x100 c"
            Theme.Get("Accent") " BackgroundTrans", "")
        row.OnEvent("Click", UA_FB_RunAction.Bind(bubble["id"], index))
        ctrl["actrows"].Push(row)
    }
    return ctrl["actrows"][index]
}

; Bubble actions reuse the shared dispatcher with the source context.
UA_FB_RunAction(id, actionIndex, *) {
    global UA_FB_Bubbles
    Critical
    item := 0
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            if actionIndex <= bubble["actions"].Length
                item := UA_Item_Clone(bubble["actions"][actionIndex])
            break
        }
    if !IsObject(item)
        return
    context := UA_Floater_Context()
    UA_FB_Remove(id)
    ; Confirm prompts inside actions must not freeze the scheduler.
    ; (v2.0.26 parses the bare-word "Critical Off" form as a separate
    ; variable reference — the quoted form is the reliable one.)
    Critical "Off"
    UA_Item_Invoke(item, context, "Floater bubble")
}

UA_FB_EnsureMore(bubble, ctrl) {
    if !IsObject(ctrl["more"]) {
        ctrl["more"] := ctrl["gui"].AddText("x12 y0 w" UA_FB_BubbleWidth() - 24
            " h16 c" Theme.Get("TextMuted") " BackgroundTrans", "")
    }
    return ctrl["more"]
}

UA_FB_EnsureBody(bubble, ctrl) {
    if !IsObject(ctrl["body"]) {
        body := ctrl["gui"].AddEdit("x14 y40 w" UA_FB_BubbleWidth() - 28
            " h80 ReadOnly +VScroll -HScroll c" Theme.Get("TextPrimary")
            " Background" Theme.Get("Surface"), "")
        ctrl["body"] := body
    }
    ctrl["body"].Move(14, 40, UA_FB_BubbleWidth() - 28, Max(30, UA_FB_HeightFor(bubble) - 80))
    return ctrl["body"]
}

UA_FB_RowDouble(id, rowSlot, ctrlParam, *) {
    ; Resolved through the current scroll offset at double-click time.
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            dataIndex := bubble["scroll"] + rowSlot
            if dataIndex <= bubble["items"].Length {
                entry := bubble["items"][dataIndex]
                if entry["path"] = ""
                    UA_FB_OpenText(entry.Get("text", "") != "" ? entry["text"] : entry["label"])
                else
                    UA_FB_OpenItem(entry)
            }
            return
        }
}

UA_FB_OpenText(content) {
    g := Gui("+Resize", "Floater text")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.AddEdit("w560 h320 ReadOnly +VScroll -HScroll", content)
    g.AddButton("w90", "Copy all").OnEvent("Click", (*) => (A_Clipboard := content))
    g.OnEvent("Close", (*) => g.Destroy())
    g.Show()
}

UA_FB_RenderChanged() {
    started := A_TickCount
    if UA_DockState.Finalizing
        return
    if UA_DockState.Building || UA_DockState.Closing {
        UA_DockState.PendingBubbles := true
        return
    }
    UA_Dock_Refresh()
    for bubble in UA_FB_Bubbles
        UA_FB_RenderBubble(bubble)
    UA_FB_Layout()
    if UA_FB_HasExpanded()
        SetTimer(UA_Floater_DismissWatch, 80)
    UA_Diag_PerfRecord("Floater bubble render (ms)", A_TickCount - started)
}

UA_FB_UpdateChip(overflow) {
    global UA_FB_Chip, UA_FB_ChipText
    Critical
    DetectHiddenWindows true
    if UA_DockState.Entries.Length
        overflow := 0 ; every hidden popup already has a shared-dock icon
    if overflow <= 0 {
        if IsObject(UA_FB_Chip)
            UA_FB_Chip.Hide()
        return
    }
    if !IsObject(UA_FB_Chip) {
        chip := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "Floater overflow")
        Theme.ApplyWindow(chip)
        chip.BackColor := Theme.Get("SurfaceElevated")
        chip.MarginX := 0, chip.MarginY := 0
        UA_FB_ChipText := chip.AddText("x0 y0 w52 h24 +0x100 +0x200 Center c"
            Theme.Get("TextSecondary") " BackgroundTrans", "")
        UA_FB_ChipText.OnEvent("Click", UA_FB_Rotate)
        UA_FB_Chip := chip
    }
    UA_FB_ChipText.Text := "+" overflow
    UA_FB_ChipText.Opt("Background" Theme.Get("SurfaceElevated"))
    UA_FB_Chip.Show("NA w52 h24")
    WinSetTransparent(230, "ahk_id " UA_FB_Chip.Hwnd)
}

;--- Stack layout ------------------------------------------------------

; Position the visible stack on whichever side of the duck has room,
; avoiding the open quick-action panel. Above the duck when it fits,
; otherwise below; never past the monitor's actual work area.
UA_FB_MoveIfNeeded(g, x, y) {
    global UA_FM_Active, UA_FB_Drag
    x := Round(x), y := Round(y)
    current := UA_FL_WindowRect(g.Hwnd)
    if IsObject(current) && current["left"] = x && current["top"] = y
        return false
    if !DllCall("IsWindowVisible", "Ptr", g.Hwnd) {
        g.Move(x, y)
        return true
    }
    ; A displayed bubble must not slide away while the pointer is
    ; selecting a row. Deliberate container dragging is exempt.
    MouseGetPos(, , &underMouse)
    if DllCall("GetAncestor", "Ptr", underMouse, "UInt", 2, "Ptr") = g.Hwnd
        && !(UA_FB_Drag is Map && UA_FB_Drag.Get("container", false))
        return false
    ; Stable placement is preferable to animated movement under the pointer.
    UA_FM_Cancel(g.Hwnd)
    g.Move(x, y)
    return true
}

UA_FB_Layout() {
    global UA_FB_Bubbles, UA_FB_LastLayout, UA_Floater_Gui
    Critical
    DetectHiddenWindows true
    if !IsObject(UA_Floater_Gui)
        return
    duck := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    if !IsObject(duck)
        return
    work := UA_FL_WorkAreaFor(UA_Floater_Gui.Hwnd)
    protected := UA_Dock_ProtectedRect(duck)
    signature := protected["left"] "|" protected["top"] "|" protected["right"] "|" protected["bottom"]
    anchored := []
    for bubble in UA_FB_Bubbles {
        if !bubble["visible"] || bubble["state"] = "icon" || !IsObject(bubble["ctrl"])
            continue
        signature .= "|" bubble["id"] ":" bubble["state"] ":" bubble["h"]
        if bubble.Get("floating", false) {
            position := bubble["position"]
            displayWidth := UA_FB_DisplayWidth(bubble)
            pos := UA_FL_ClampRect(position, displayWidth, bubble["h"], work)
            rect := Map("left", pos["x"], "top", pos["y"],
                "right", pos["x"] + displayWidth, "bottom", pos["y"] + bubble["h"])
            if UA_FL_RectOverlap(rect, protected) {
                safe := UA_FL_Place(protected, displayWidth, bubble["h"], work)
                if IsObject(safe)
                    pos := safe
            }
            g := bubble["ctrl"]["gui"]
            UA_FB_MoveIfNeeded(g, pos["x"], pos["y"])
            bubble["presented"] := true
            continue
        }
        if bubble["kind"] = "text" {
            icon := protected
            for hitHwnd, entry in UA_DockState.Hits {
                if entry.Get("bubbleId", 0) = bubble["id"] {
                    candidate := UA_FL_WindowRect(hitHwnd)
                    if IsObject(candidate) {
                        icon := candidate
                        break
                    }
                }
            }
            center := (icon["left"] + icon["right"]) / 2
            verticalAnchor := Map("left", center - UA_FB_BubbleWidth() / 2,
                "right", center + UA_FB_BubbleWidth() / 2,
                "top", protected["top"], "bottom", protected["bottom"])
            textPlace := UA_FL_Place(verticalAnchor, UA_FB_BubbleWidth(), bubble["h"], work, 10, ["below", "above"])
            if IsObject(textPlace) && textPlace["maxH"] >= bubble["h"] {
                g := bubble["ctrl"]["gui"]
                UA_FB_MoveIfNeeded(g, textPlace["x"], textPlace["y"])
                UA_FB_StagePresentation(bubble, textPlace["x"], textPlace["y"])
                bubble["presented"] := true
                protected := Map("left", Min(protected["left"], textPlace["x"]),
                    "right", Max(protected["right"], textPlace["x"] + UA_FB_BubbleWidth()),
                    "top", Min(protected["top"], textPlace["y"]),
                    "bottom", Max(protected["bottom"], textPlace["y"] + bubble["h"]))
            } else {
                bubble["visible"] := false
                bubble["ctrl"]["gui"].Hide()
            }
            continue
        }
        anchored.Push(bubble)
    }
    if signature = UA_FB_LastLayout
        return
    UA_FB_LastLayout := signature
    while anchored.Length {
        totalHeight := (anchored.Length - 1) * 8, totalWidth := 0
        for bubble in anchored {
            totalHeight += bubble["h"]
            totalWidth := Max(totalWidth, UA_FB_DisplayWidth(bubble))
        }
        place := UA_FL_Place(protected, totalWidth, totalHeight, work)
        if IsObject(place) && place["maxW"] >= totalWidth && place["maxH"] >= totalHeight
            break
        last := anchored[anchored.Length]
        if anchored.Length = 1 && last["state"] != "bubble" {
            last["state"] := "bubble"
            last["h"] := UA_FB_HeightFor(last)  ; fold target, not stale height
            UA_FB_RenderBubble(last)
            continue
        }
        anchored.Pop()
        last["visible"] := false
        last["ctrl"]["gui"].Hide()
    }
    if !anchored.Length
        return
    y := place["y"]
    for bubble in anchored {
        g := bubble["ctrl"]["gui"]
        UA_FB_MoveIfNeeded(g, place["x"], y)
        if !bubble["presented"] {
            bubble["presented"] := true
            bubble["activity"] := A_TickCount
        }
        UA_FB_StagePresentation(bubble, place["x"], y)
        y += bubble["h"] + 8
    }
}

; The first appearance of a bubble never hard-cuts into view. The
; window is restaged at its final anchor: shrunk to the header, fully
; transparent, then it grows into the painted full-height content while
; fading in — the "seamlessly expanding" notification behavior.
UA_FB_StagePresentation(bubble, x, y) {
    if bubble.Get("everPresented", false)
        return
    hwnd := bubble["ctrl"]["gui"].Hwnd
    if !hwnd
        return
    ; Only show at the final computed location, fully opaque at 90%.
    ; No zero-alpha frame or competing growth animation is permitted.
    UA_FM_Cancel(hwnd)
    bubble["ctrl"]["gui"].Show("NA x" x " y" y " w" UA_FB_DisplayWidth(bubble) " h" bubble["h"])
    WinSetTransparent(230, "ahk_id " hwnd)
    bubble["everPresented"] := true
}

UA_FB_Reflow(instant := false) {
    global UA_FB_LastLayout
    UA_FB_LastLayout := ""
    UA_FB_Layout()
}

;--- Interaction -------------------------------------------------------

UA_FB_BubbleAt(hwnd) {
    global UA_FB_Bubbles
    if !hwnd
        return 0
    for bubble in UA_FB_Bubbles
        if IsObject(bubble["ctrl"]) && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = bubble["ctrl"]["gui"].Hwnd
            return bubble
    return 0
}

UA_FB_IsBubbleWindow(hwnd) {
    global UA_FB_Chip
    if !hwnd
        return false
    if IsObject(UA_FB_Chip) && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = UA_FB_Chip.Hwnd
        return true
    return IsObject(UA_FB_BubbleAt(hwnd))
}

UA_FB_TogglePin(id, *) {
    global UA_FB_Bubbles
    Critical
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            bubble["pinned"] := !bubble["pinned"]
            bubble["frozen"] := true
            bubble["activity"] := A_TickCount
            if !bubble["pinned"]
                UA_FB_EnsureTimer()  ; restarting auto-hide on unpin
            UA_FB_SyncPinnedKeys(bubble)
            UA_BC_SavePinned()
            UA_FB_RefreshVisibility()
            UA_FB_RenderChanged()
            return
        }
}

UA_FB_SyncPinnedKeys(bubble) {
    global UA_Floater_Config, UA_FB_PinnedKeys
    key := bubble["provider"] "|" bubble["groupKey"]
    for i, existing in UA_FB_PinnedKeys
        if existing = key {
            UA_FB_PinnedKeys.RemoveAt(i)
            break
        }
    if bubble["pinned"]
        UA_FB_PinnedKeys.Push(key)
    bubblesCfg := UA_Floater_Config.Get("bubbles", 0)
    if bubblesCfg is Map && UA_Floater_Initialized {
        bubblesCfg["pinnedKeys"] := UA_FB_PinnedKeys
        UA_Config_Write(UA_Floater_ConfigFile, UA_Floater_Config)
    }
}

; Re-pin restored providers after a restart when restorePinned is on.
UA_FB_RestorePinned() {
    global UA_FB_Sources, UA_FB_PinnedKeys
    Critical
    try {
        UA_BC_RestorePinned()
        ; Content snapshots supersede legacy source-key restoration. Restoring
        ; both would duplicate a pinned Shelf/queue notification after restart.
        if UA_BC_State.Restored && FileExist(UA_GetConfigPath("FloaterContainers.json"))
            return
        if !UA_FB_Setting("restorePinned")
            return
        for key in UA_FB_PinnedKeys {
            pos := InStr(key, "|")
            if !pos
                continue
            provider := SubStr(key, 1, pos - 1)
            if !UA_FB_Sources.Has(provider)
                continue
            spec := 0
            try spec := UA_FB_Sources[provider].Call()
            if !(spec is Map)
                continue
            spec["groupKey"] := SubStr(key, pos + 1)
            bubble := UA_FB_MergeOrCreate(provider, spec)
            if IsObject(bubble)
                bubble["pinned"] := true
        }
        UA_FB_RefreshVisibility()
        UA_FB_RenderChanged()
    } finally {
        ; Startup calls this on the main thread; leaving it critical prevents
        ; native menu items from activating for the rest of the session.
        Critical "Off"
    }
}

UA_FB_ClickBody(id, *) {
    global UA_FB_Bubbles
    Critical
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            if A_TickCount < bubble.Get("ignoreClickUntil", 0)
                return
            if bubble.Get("hoverPreview", false) {
                bubble["hoverPreview"] := false
                bubble["state"] := "expanded"
            } else if bubble["state"] = "expanded"
                UA_BC_Collapse(bubble)
            else
                bubble["state"] := "expanded"
            bubble["heldOpen"] := bubble["state"] = "expanded"
            bubble["scroll"] := 0
            bubble["activity"] := A_TickCount
            UA_FB_RenderChanged()
            return
        }
}

UA_FB_OpenItem(entry) {
    if entry["path"] != "" {
        if DirExist(entry["path"])
            Run('explorer.exe "' entry["path"] '"')
        else if FileExist(entry["path"])
            Run('"' entry["path"] '"')
    }
}

; Bubble files are individually selected. Ctrl-click toggles membership; a
; regular click selects one, and clicking the count selects all visible data.
UA_FB_RowSlot(bubble, hwnd) {
    if !IsObject(bubble["ctrl"])
        return 0
    for i, row in bubble["ctrl"]["rows"]
        if hwnd = row["icon"].Hwnd || hwnd = row["label"].Hwnd
            return i
    return 0
}

UA_FB_SelectAll(id, *) {
    global UA_FB_Bubbles
    for bubble in UA_FB_Bubbles
        if bubble["id"] = id {
            if bubble["selected"].Count = bubble["items"].Length
                bubble["selected"] := Map()
            else {
                bubble["selected"] := Map()
                Loop bubble["items"].Length
                    bubble["selected"][A_Index] := true
            }
            bubble["activity"] := A_TickCount
            UA_FB_RenderChanged()
            return
        }
}

UA_FB_SelectRow(bubble, index) {
    if index < 1 || index > bubble["items"].Length
        return
    picked := bubble["selected"]
    if GetKeyState("Ctrl", "P") {
        if picked.Has(index)
            picked.Delete(index)
        else
            picked[index] := true
    } else if !picked.Has(index) {
        picked := Map()
        picked[index] := true
        bubble["selected"] := picked
    }
    bubble["activity"] := A_TickCount
    ; Update visible selection without rebuilding or moving the GUI.
    if IsObject(bubble["ctrl"]) {
        slot := index - bubble["scroll"]
        if slot > 0 && slot <= bubble["ctrl"]["rows"].Length {
            ; A redraw is sufficient to reflect all newly selected rows.
            UA_FB_RenderBubble(bubble)
        }
    }
}

; Middle-click pins this bubble only — duck gesture bindings are separate.
UA_FB_MouseDown(wParam, lParam, msg, hwnd) {
    global UA_FB_Drag
    Critical
    bubble := UA_FB_BubbleAt(hwnd)
    if !IsObject(bubble)
        return ""
    if msg = 0x0207 {
        if UA_FB_Setting("middleClickPin")
            UA_FB_TogglePin(bubble["id"])
        return 0
    }
    if msg = 0x0201 {
        slot := UA_FB_RowSlot(bubble, hwnd)
        ; Keep body text scroll/selection native; drag using its toolbar row.
        isText := (bubble["kind"] = "text" || bubble["kind"] = "mixed")
            && IsObject(bubble["ctrl"]["copy"]) && hwnd = bubble["ctrl"]["copy"].Hwnd
        if slot || isText {
            index := slot ? bubble["scroll"] + slot : 0
            if slot
                UA_FB_SelectRow(bubble, index)
            MouseGetPos(&mx, &my)
            UA_FB_Drag := Map("id", bubble["id"], "x", mx, "y", my,
                "moved", false, "hwnd", hwnd, "index", index)
            DllCall("SetCapture", "Ptr", hwnd, "Ptr")
        } else if hwnd = bubble["ctrl"]["caption"].Hwnd {
            MouseGetPos(&mx, &my)
            UA_FB_Drag := Map("id", bubble["id"], "x", mx, "y", my,
                "moved", false, "hwnd", hwnd, "index", 0, "container", true)
            DllCall("SetCapture", "Ptr", hwnd, "Ptr")
        }
    }
    bubble["activity"] := A_TickCount
    return "" ; preserve native pin/close/count and row double-click events
}

UA_FB_MouseMove(wParam, lParam, msg, hwnd) {
    global UA_FB_Drag
    Critical
    bubble := UA_FB_BubbleAt(hwnd)
    if !IsObject(bubble) {
        if IsObject(UA_FB_Chip) && hwnd = UA_FB_Chip.Hwnd
            UA_FB_TrackLeave(hwnd)
        return ""
    }
    UA_FB_TrackLeave(hwnd)
    drag := UA_FB_Drag
    if drag is Map {
        MouseGetPos(&mx, &my)
        if !(UA_FB_Drag is Map) || ObjPtr(drag) != ObjPtr(UA_FB_Drag)
            return 0
        if !drag["moved"] && (Abs(mx - drag["x"]) >= 6 || Abs(my - drag["y"]) >= 6)
            drag["moved"] := true
        if drag["moved"] {
            if drag.Get("container", false) {
                UA_BC_Move(bubble["id"], mx - 30, my - 10)
                return 0
            }
            ; Defer the modal OLE loop out of the message handler.
            target := bubble
            targetHwnd := drag["hwnd"]
            targetIndex := drag["index"]
            UA_FB_Drag := 0
            try DllCall("ReleaseCapture")
            SetTimer(() => UA_FB_StartDragOut(target, targetHwnd, targetIndex), -1)
        }
        return 0
    }
    bubble["activity"] := A_TickCount
    ; Hover keeps the timer active but never changes state. Click to expand.
    return 0
}

UA_FB_MouseUp(wParam, lParam, msg, hwnd) {
    global UA_FB_Drag
    Critical
    if !IsObject(UA_FB_Drag)
        return ""
    drag := UA_FB_Drag
    dragHwnd := UA_FB_Drag["hwnd"]
    UA_FB_Drag := 0
    try DllCall("ReleaseCapture")
    bubble := UA_FB_BubbleAt(hwnd)
    if drag.Get("container", false) && !drag["moved"] && IsObject(bubble) {
        SetTimer(UA_FB_ClickBody.Bind(bubble["id"]), -1)
        return 0 ; the header click is handled explicitly above
    }
    if hwnd = dragHwnd && IsObject(bubble) {
        bubble["activity"] := A_TickCount
        ; A stationary row/body release must reach the native control so
        ; its DoubleClick and text-selection behavior remains functional.
        return drag["moved"] ? 0 : ""
    }
    return 0 ; moved drag or release outside the source bubble
}

UA_FB_MouseLeave(wParam, lParam, msg, hwnd) {
    Critical
    bubble := UA_FB_BubbleAt(hwnd)
    if !IsObject(bubble)
        return ""
    ; Leaving an individual child control is not leaving this bubble.
    ; Otherwise the peek flickers while moving between rows/buttons.
    MouseGetPos(, , &underMouse)
    hovered := UA_FB_BubbleAt(underMouse)
    if IsObject(hovered) && hovered["id"] = bubble["id"]
        return 0
    bubble["activity"] := A_TickCount
    ; No hover-owned preview means there is nothing to collapse on leave.
    UA_FH_RequestClose()
    return 0
}

; Expanded bubbles scroll their item window; the duck's wheel gestures
; are untouched because this only runs over bubble windows.
UA_FB_Wheel(wParam, lParam, msg, hwnd) {
    Critical
    bubble := UA_FB_BubbleAt(hwnd)
    if !IsObject(bubble)
        return ""
    ; Let a read-only multiline Edit handle its own vertical scrolling.
    if IsObject(bubble["ctrl"]["body"]) && hwnd = bubble["ctrl"]["body"].Hwnd
        return ""
    if !bubble["items"].Length
        return 0 ; no list to scroll
    bubble["activity"] := A_TickCount
    delta := (wParam >> 16) & 0xFFFF
    step := delta >= 0x8000 ? 2 : -2
    bubble["scroll"] := Max(0, bubble["scroll"] + step)
    UA_FB_RenderChanged()
    return 0
}

; Drag-out from an expanded file bubble uses the shared OLE path.
UA_FB_SelectedIndices(bubble, sourceIndex := 0) {
    indices := []
    if bubble["selected"].Count {
        for index in bubble["selected"]
            indices.Push(index)
    } else if sourceIndex
        indices.Push(sourceIndex)
    return indices
}

UA_FB_DragPayload(bubble, sourceIndex := 0) {
    paths := [], texts := [], added := Map()
    if !sourceIndex && !bubble["selected"].Count && UA_BC_Text(bubble) != ""
        texts.Push(UA_BC_Text(bubble))
    for index in UA_FB_SelectedIndices(bubble, sourceIndex) {
        if index < 1 || index > bubble["items"].Length
            continue
        entry := bubble["items"][index]
        if entry["path"] != "" {
            if FileExist(entry["path"]) && !added.Has(StrLower(entry["path"])) {
                paths.Push(entry["path"])
                added[StrLower(entry["path"])] := true
            }
        } else {
            value := entry.Get("text", "") != "" ? entry["text"] : entry["label"]
            if value != ""
                texts.Push(value)
        }
    }
    return Map("paths", paths, "texts", texts)
}

UA_FB_StartDragOut(bubble, hwnd, sourceIndex := 0) {
    payload := UA_FB_DragPayload(bubble, sourceIndex)
    if !payload["paths"].Length && !payload["texts"].Length
        return
    bubble["activity"] := A_TickCount
    UA_Drag_Start(payload["paths"], payload["texts"], hwnd)
}

UA_FB_CollapseExpanded() {
    global UA_FB_Bubbles
    Critical
    changed := false
    for bubble in UA_FB_Bubbles
        if bubble["state"] = "expanded" && !bubble["pinned"] {
            ; Watch-folder announcements arrive while the user works elsewhere.
            ; Outside clicks must not cut short their initial drop-length preview.
            ; A preview the user explicitly opened retains normal click-outside behavior.
            if bubble["provider"] = "exports" && !bubble.Get("heldOpen", false)
                && A_TickCount - bubble["activity"] < bubble.Get("collapseMs", UA_FB_DropPreviewMs())
                continue
            UA_BC_Collapse(bubble)
            changed := true
        }
    if changed
        UA_FB_RenderChanged()
}

UA_FB_HideAll() {
    global UA_FB_Bubbles, UA_FB_Chip, UA_FB_LastLayout
    for bubble in UA_FB_Bubbles
        UA_FB_ReleaseGui(bubble)
    if IsObject(UA_FB_Chip)
        UA_FB_Chip.Hide()
    UA_FB_LastLayout := ""
}

; Module disable: stop the lifecycle scheduler and drop all state; the
; owning providers re-publish anything still relevant on re-enable.
UA_FB_Shutdown() {
    global UA_FB_Bubbles, UA_FB_Dismissed, UA_FB_Pending, UA_FB_TimerOn, UA_FB_Drag
    Critical
    UA_BC_SavePinned()
    UA_FB_HideAll()
    UA_FB_Bubbles := []
    UA_FB_Dismissed := Map()
    UA_FB_Pending := []
    UA_DockState.Actions := []
    UA_Dock_Destroy()
    UA_DockState.Signature := ""
    UA_BC_State.Restored := false
    UA_BC_State.ActiveId := 0
    UA_FB_Drag := 0
    if UA_FB_TimerOn {
        UA_FB_TimerOn := false
        SetTimer(UA_FB_Tick, 0)
    }
}

;--- Settings dialogs ---------------------------------------------------

UA_FB_ShowSettings(*) {
    global UA_Floater_Config, UA_Floater_ConfigFile
    global UA_FB_SettingsGui
    if IsObject(UA_FB_SettingsGui) {
        UA_FB_SettingsGui.Show()
        return
    }
    stored := UA_FB_SettingAll()
    baseline := UA_Floater_SettingsSnapshot(["bubbles"])
    g := Gui(UA_Floater_SettingsDialogOptions(), "Floater bubbles")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w430 h42", "Notification flow: expanded preview -> compact title -> dismissed. Click to keep the preview open, or pin to retain it. Hover never opens a second preview.")
    g.AddText("xm y+12 w170", "Max visible bubbles (1-12)")
    maxVisible := g.AddEdit("x+10 w60 Number", stored["maxVisible"])
    g.AddText("xm y+10 w170", "Collapse after (seconds, 0 = off)")
    collapse := g.AddEdit("x+10 w60 Number", Round(stored["collapseAfterMs"] / 1000))
    g.AddText("xm y+10 w170", "Dismiss after (seconds, 0 = off)")
    dismiss := g.AddEdit("x+10 w60 Number", Round(stored["dismissAfterMs"] / 1000))
    midPin := g.AddCheckBox("xm y+12 w430", "Middle-click a bubble to pin / unpin")
    midPin.Value := stored["middleClickPin"]
    restore := g.AddCheckBox("xm y+8 w430", "Restore pinned collections after restart")
    restore.Value := stored["restoreContainers"]
    g.AddText("xm y+12 w430", "Show bubbles from")
    sourceChecks := Map()
    for source in [["shelf", "Shelf"], ["queue", "Clipboard queue"],
        ["inbox", "Quick capture inbox"], ["exports", "Recent exports"],
        ["status", "Status / attention"]] {
        toggle := g.AddCheckBox("xm y+5 w430", source[2])
        toggle.Value := stored["enabledProviders"].Get(source[1], true)
        sourceChecks[source[1]] := toggle
    }
    status := g.AddText("xm y+10 w430 h24 c" Theme.Get("TextSecondary"), "Click outside to collapse an opened preview. Close (X) dismisses it.")
    g.AddButton("xm y+6 w100 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w90", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    UA_FB_SettingsGui := g
    g.Show("w470")
    Theme.ApplyControls(g)

    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["bubbles"], baseline)
            candidate := UA_Item_Clone(UA_Floater_Config)
            bubbles := candidate.Has("bubbles") && candidate["bubbles"] is Map
                ? candidate["bubbles"] : UA_FB_DefaultSettings()
            bubbles["maxVisible"] := Integer(maxVisible.Value)
            bubbles["collapseAfterMs"] := Integer(collapse.Value) * 1000
            bubbles["dismissAfterMs"] := Integer(dismiss.Value) * 1000
            bubbles["initialState"] := "expanded"
            bubbles["collapsedState"] := "bubble"
            bubbles["expandOnHover"] := false
            bubbles["interactionVersion"] := 2
            bubbles["middleClickPin"] := !!midPin.Value
            bubbles["restoreContainers"] := !!restore.Value
            enabled := UA_Item_Clone(bubbles.Get("enabledProviders",
                UA_FB_DefaultSettings()["enabledProviders"]))
            for source, toggle in sourceChecks
                enabled[source] := !!toggle.Value
            bubbles["enabledProviders"] := enabled
             candidate["bubbles"] := bubbles
            UA_Floater_Validate(candidate)
            UA_Config_Write(UA_Floater_ConfigFile, candidate)
            previous := UA_FB_SettingAll()["enabledProviders"]
            UA_Floater_Config := candidate
            UA_FB_ApplySourceVisibility(previous)
            Close()
        } catch as err
            status.Text := err.Message
    }
    Close() {
        global UA_FB_SettingsGui
        g.Destroy()
        UA_FB_SettingsGui := 0
    }
}

UA_FB_ApplySourceVisibility(previous) {
    ; Only suppress popup representations, not their underlying content.
    for bubble in UA_FB_Bubbles.Clone()
        if !UA_FB_ProviderEnabled(bubble["provider"])
            UA_FB_Remove(bubble["id"], true)
    for name, wasOn in previous
        if !wasOn && UA_FB_ProviderEnabled(name) && UA_FB_Sources.Has(name)
            UA_FB_ProviderChanged(name)
}

UA_FB_SettingAll() {
    global UA_Floater_Config
    defaults := UA_FB_DefaultSettings()
    stored := UA_Floater_Config.Get("bubbles", 0)
    result := Map()
    for key, value in defaults
        result[key] := (stored is Map) ? stored.Get(key, value) : value
    return result
}

UA_FB_ShowAppearance(*) {
    global UA_Floater_Config, UA_Floater_ConfigFile, UA_FB_AppearanceGui
    if IsObject(UA_FB_AppearanceGui) {
        UA_FB_AppearanceGui.Show()
        return
    }
    current := UA_Item_Clone(UA_Floater_Config)
    baselineAppearance := UA_Floater_SettingsSnapshot(["character", "duckWidth",
        "dimInactive", "opacity", "idleMotion", "hover", "bubbles"])
    hoverCfg := current.Get("hover", UA_FH_DefaultConfig())
    g := Gui(UA_Floater_SettingsDialogOptions(), "Floater appearance")
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.MarginX := 12, g.MarginY := 12
    g.AddText("w430", "Character appearance and action layout")
    g.AddText("xm y+12 w160", "Character")
    characterIds := [], characterNames := [], characterChoice := 1
    for id, pack in UA_FC_Registry(true) {
        characterIds.Push(id)
        characterNames.Push(pack["name"])
        if id = current.Get("character", "duck")
            characterChoice := characterIds.Length
    }
    character := g.AddDropDownList("x+10 w220", characterNames)
    character.Choose(characterChoice)
    g.AddText("xm y+5 w430 c" Theme.Get("TextSecondary"), "Save to switch characters. Preview plays the saved character.")
    g.AddText("xm y+10 w160", "Character width (48–240)")
    duckWidth := g.AddEdit("x+10 w72 Number", current.Get("duckWidth", 76))
    dimInactive := g.AddCheckBox("xm y+10 w390", "Dim Floater when inactive")
    dimInactive.Value := !!current.Get("dimInactive", true)
    g.AddText("xm y+10 w160", "Inactive dimming (0–80%)")
    dimAmount := g.AddEdit("x+10 w72 Number", Round((1 - current["opacity"] / 245) * 100))
    dimAmount.Enabled := !!dimInactive.Value
    dimInactive.OnEvent("Click", (*) => dimAmount.Enabled := !!dimInactive.Value)
    idleMotion := g.AddCheckBox("xm y+11 w390",
        "Animate while idle (including head turns)")
    idleMotion.Value := !!current.Get("idleMotion", true)
    g.AddButton("xm y+6 w150", "Preview animation").OnEvent("Click", (*) => PreviewIdle())
    g.AddText("xm y+17 w430", "Hover action appearance")
    g.AddText("xm y+8 w160", "Action layout")
    hoverLayout := g.AddDropDownList("x+10 w170",
        ["Horizontal icons", "Radial around duck"])
    hoverLayout.Choose(hoverCfg.Get("layout", "horizontal") = "radial" ? 2 : 1)
    g.AddText("xm y+10 w160", "Horizontal icon size")
    hIconSize := g.AddEdit("x+10 w72 Number", hoverCfg.Get("horizontalSize", 36))
    g.AddText("xm y+10 w160", "Radial icon size")
    rIconSize := g.AddEdit("x+10 w72 Number", hoverCfg.Get("radialSize", 40))
    g.AddText("xm y+18 w430", "Motion and accessibility")
    g.AddText("xm y+8 w160", "Motion intensity")
    motion := g.AddDropDownList("x+10 w170", ["Quiet", "Balanced", "Expressive"])
    motionValue := UA_FB_Setting("motion")
    motion.Choose(motionValue = "quiet" ? 1 : motionValue = "expressive" ? 3 : 2)
    note := g.AddText("xm y+11 w430 h40 c" Theme.Get("TextSecondary"),
        "Quiet disables decorative motion. Windows Reduced Motion always takes precedence.")
    g.AddButton("xm y+7 w100 Default", "Save").OnEvent("Click", (*) => Save())
    g.AddButton("x+8 w90", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    UA_FB_AppearanceGui := g
    g.Show("w470")
    Theme.ApplyControls(g)

    PreviewIdle() {
        global UA_FA_IdleCycle
        ; Explicit preview makes the distinction visible without waiting
        ; for the normal idle one-shot schedule.
        UA_FA_StopReaction()
        if UA_FC_Animated() {
            UA_FA_React("hover")
            return
        }
        UA_FA_IdleCycle := 1
        UA_FA_SetState("tilt-left")
        SetTimer(UA_FA_IdleReturn, -700)
    }
    Save() {
        global UA_Floater_Config
        try {
            UA_Floater_RequireUnchanged(["character", "duckWidth",
                "dimInactive", "opacity", "idleMotion", "hover", "bubbles"],
                baselineAppearance)
            if !IsInteger(duckWidth.Value) || !IsInteger(dimAmount.Value)
                || !IsInteger(hIconSize.Value) || !IsInteger(rIconSize.Value)
                throw ValueError("Sizes and dimming must be whole numbers.")
            if Integer(dimAmount.Value) < 0 || Integer(dimAmount.Value) > 80
                throw ValueError("Inactive dimming must be between 0 and 80 percent.")
            ; Merge from latest settings so it does not overwrite work from
            ; the concurrently open main editor or other focused dialogs.
            candidate := UA_Item_Clone(UA_Floater_Config)
            candidate["character"] := characterIds[character.Value]
            candidate["duckWidth"] := Integer(duckWidth.Value)
            candidate["dimInactive"] := !!dimInactive.Value
            candidate["opacity"] := Max(50, Round(245 * (1 - Integer(dimAmount.Value) / 100)))
            candidate["idleMotion"] := !!idleMotion.Value
            hoverSettings := UA_Item_Clone(candidate.Get("hover", UA_FH_DefaultConfig()))
            hoverSettings["layout"] := hoverLayout.Value = 2 ? "radial" : "horizontal"
            hoverSettings["horizontalSize"] := Integer(hIconSize.Value)
            hoverSettings["radialSize"] := Integer(rIconSize.Value)
            candidate["hover"] := hoverSettings
            bubbles := candidate.Get("bubbles", UA_FB_DefaultSettings())
            bubbles["motion"] := ["quiet", "balanced", "expressive"][motion.Value]
            candidate["bubbles"] := bubbles
            UA_Floater_Validate(candidate)
            UA_Config_Write(UA_Floater_ConfigFile, candidate)
            UA_Floater_Config := candidate
            UA_FA_ReloadCharacter()
            UA_FH_SettingsChanged()
            Close()
        } catch as err
            note.Text := err.Message
    }
    Close() {
        global UA_FB_AppearanceGui
        g.Destroy()
        UA_FB_AppearanceGui := 0
    }
}

UA_FB_TrackLeave(hwnd) {
    track := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
    NumPut("UInt", track.Size, track)
    NumPut("UInt", 2, track, 4)
    NumPut("Ptr", hwnd, track, 8)
    DllCall("TrackMouseEvent", "Ptr", track.Ptr)
}
