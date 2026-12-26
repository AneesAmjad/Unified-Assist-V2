;=======================================================================
; FLOATER LAYOUT MANAGER + MOTION CONTROLLER
; One shared positioning system for Floater popups, surfaces, bubble
; stacks and feedback toasts. Pure geometry helpers (UA_FL_Place and
; friends) take plain rects so they stay testable without a GUI.
;
; UA_FL_*: layout.    UA_FM_*: motion (fades/slides).
;=======================================================================

UA_FL_MonitorFromWindow(hwnd) {
    if !hwnd
        return 0
    return DllCall("user32\MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
}

UA_FL_MonitorFromPoint(x, y) {
    ; POINT is passed BY VALUE: on x64 one register, low dword = x, high dword = y.
    return DllCall("user32\MonitorFromPoint", "Int64", (y << 32) | (x & 0xFFFFFFFF), "UInt", 2, "Ptr")
}

; Actual work area (taskbar excluded) of one monitor, or 0 on failure.
UA_FL_MonitorRect(hMonitor, work := true) {
    ; MONITORINFO is DWORD-aligned (no pointer members): cbSize@0,
    ; rcMonitor@4, rcWork@20, dwFlags@36. Assuming 8-byte struct
    ; alignment reads shifted garbage and can push windows off-screen.
    info := Buffer(40, 0)
    NumPut("UInt", 40, info)
    if !DllCall("user32\GetMonitorInfoW", "Ptr", hMonitor, "Ptr", info, "Int")
        return 0
    base := work ? 20 : 4
    left := NumGet(info, base, "Int"), top := NumGet(info, base + 4, "Int")
    right := NumGet(info, base + 8, "Int"), bottom := NumGet(info, base + 12, "Int")
    ; A degenerate rect means the parse cannot be trusted; callers fall
    ; back to the virtual desktop instead of clamping content away.
    if right <= left || bottom <= top
        return 0
    return Map("left", left, "top", top, "right", right, "bottom", bottom)
}

; Work area of the monitor containing a window (nearest when off-screen).
UA_FL_WorkAreaFor(hwnd) {
    area := UA_FL_MonitorRect(UA_FL_MonitorFromWindow(hwnd), true)
    if IsObject(area)
        return area
    ; Fallback: combined virtual desktop, same shape as the monitor rect.
    left := SysGet(76), top := SysGet(77)
    return Map("left", left, "top", top,
        "right", left + SysGet(78), "bottom", top + SysGet(79))
}

UA_FL_WindowRect(hwnd) {
    rect := Buffer(16, 0)
    if !hwnd || !DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rect, "Int")
        return 0
    return Map("left", NumGet(rect, 0, "Int"), "top", NumGet(rect, 4, "Int"),
        "right", NumGet(rect, 8, "Int"), "bottom", NumGet(rect, 12, "Int"))
}

; Decide where a popup of popupW x popupH belongs relative to the anchor
; rect (usually the duck), inside the given work area.
;
; Near the right edge the popup expands leftward; near the bottom it
; expands upward. When neither side fits, the popup is kept inside the
; work area and maxW/maxH report the available room so the caller can
; constrain content (internal scrolling) instead of cropping.
UA_FL_RectOverlap(a, b) {
    return a["left"] < b["right"] && b["left"] < a["right"]
        && a["top"] < b["bottom"] && b["top"] < a["bottom"]
}

UA_FL_TravelHitsAnchor(fromRect, toX, toY, anchor, gap := 2) {
    ; The motion controller interpolates in a straight line. The swept
    ; bounding rectangle is a conservative crossing check.
    w := fromRect["right"] - fromRect["left"]
    h := fromRect["bottom"] - fromRect["top"]
    flSweptBounds := Map("left", Min(fromRect["left"], toX),
        "top", Min(fromRect["top"], toY),
        "right", Max(fromRect["right"], toX + w),
        "bottom", Max(fromRect["bottom"], toY + h))
    flProtectedAnchor := Map("left", anchor["left"] - gap,
        "top", anchor["top"] - gap,
        "right", anchor["right"] + gap,
        "bottom", anchor["bottom"] + gap)
    return UA_FL_RectOverlap(flSweptBounds, flProtectedAnchor)
}

UA_FL_Place(anchor, popupW, popupH, work, gap := 10, directions := 0) {
    ; Choose a region OUTSIDE the duck, not merely a window inside the
    ; desktop. A clamp-only fallback could put the popup over the mascot.
    ; All four directions are considered, with a 10px hit-safe gap.
    margin := 4
    insideLeft := work["left"] + margin
    insideTop := work["top"] + margin
    insideRight := work["right"] - margin
    insideBottom := work["bottom"] - margin
    safeW := insideRight - insideLeft
    safeH := insideBottom - insideTop
    if safeW <= 0 || safeH <= 0 || popupW <= 0 || popupH <= 0
        return 0
    flBestPopup := 0, flBestScore := -1
    for direction in (directions is Array ? directions : ["right", "left", "above", "below"]) {
        if direction = "right" || direction = "left" {
            flAvailableSpace := direction = "right"
                ? insideRight - (anchor["right"] + gap)
                : (anchor["left"] - gap) - insideLeft
            width := Min(popupW, Max(0, flAvailableSpace))
            height := Min(popupH, safeH)
            if width < 80 || height < 40
                continue
            x := direction = "right" ? anchor["right"] + gap
                : anchor["left"] - gap - width
            y := Max(insideTop, Min(anchor["top"], insideBottom - height))
            side := direction
            vside := y < anchor["top"] ? "up" : "down"
        } else {
            flAvailableSpace := direction = "above"
                ? (anchor["top"] - gap) - insideTop
                : insideBottom - (anchor["bottom"] + gap)
            width := Min(popupW, safeW)
            height := Min(popupH, Max(0, flAvailableSpace))
            if width < 80 || height < 40
                continue
            x := Max(insideLeft, Min(anchor["left"], insideRight - width))
            y := direction = "above" ? anchor["top"] - gap - height
                : anchor["bottom"] + gap
            side := direction
            vside := direction = "above" ? "up" : "down"
        }
        flPopupCandidate := Map("x", x, "y", y, "maxW", width, "maxH", height,
            "side", side, "vside", vside)
        popup := Map("left", x, "top", y, "right", x + width, "bottom", y + height)
        if UA_FL_RectOverlap(anchor, popup)
            continue
        ; Prefer a complete popup before maximizing the area of a
        ; constrained popup; favor lateral placement on equal scores.
        flFullSize := width >= popupW && height >= popupH
        flPopupScore := (flFullSize ? 1000000000 : 0) + width * height
        if flPopupScore > flBestScore {
            flBestPopup := flPopupCandidate
            flBestScore := flPopupScore
        }
    }
    ; No usable non-overlapping region: the caller should not show a
    ; popup on top of the duck just to force an on-screen rectangle.
    return flBestPopup
}

; GUI sizes use logical units. Placement and monitor bounds use screen pixels.
UA_FL_DashboardLayout(anchor, work, logicalWidth, count, scale) {
    count := Max(1, count)
    availableHeight := Max(1, Floor((work["bottom"] - work["top"] - 8) / scale))
    rowPitch := Max(24, Min(47, (availableHeight - 180) // count))
    contentHeight := 180 + count * rowPitch
    displayHeight := Min(contentHeight, availableHeight)
    width := Round(logicalWidth * scale)
    height := Round(displayHeight * scale)
    place := UA_FL_Place(anchor, width, height, work)
    if !IsObject(place) || place["maxW"] < width || place["maxH"] < height
        place := UA_FL_ClampRect(Map("x", anchor["right"] + 10, "y", anchor["top"]), width, height, work)
    return Map("x", place["x"], "y", place["y"], "height", displayHeight, "rowPitch", rowPitch,
        "scrollMax", contentHeight - displayHeight)
}

UA_FL_ClampRect(pos, w, h, work) {
    margin := 4
    pos["x"] := Max(work["left"] + margin, Min(pos["x"], work["right"] - margin - w))
    pos["y"] := Max(work["top"] + margin, Min(pos["y"], work["bottom"] - margin - h))
    return pos
}

; Recalculate every Floater window position. Called on demand: after the
; duck moves, and on WM_DISPLAYCHANGE / WM_SETTINGCHANGE. No polling loop.
UA_FL_OnLayoutChanged(*) {
    try UA_Floater_Reposition()
    try UA_FS_RepositionAll()
    try UA_HD_Reposition()
    try UA_FB_Reflow(true)
    try UA_WD_RequestFollow()
}

UA_FL_InstallDisplayHooks() {
    static installed := false
    if installed
        return
    installed := true
    OnMessage(0x007E, (*) => UA_FL_OnLayoutChanged())       ; WM_DISPLAYCHANGE
    OnMessage(0x001A, (*) => UA_FL_OnLayoutChanged())       ; WM_SETTINGCHANGE
}

;=======================================================================
; MOTION CONTROLLER
; Small, interruptible transitions driven by one shared timer that runs
; only while an animation is active. Interaction never waits: every
; animation can be cancelled instantly and windows end at exact targets.
;=======================================================================

global UA_FM_Active := Map()
global UA_FM_TimerOn := false

; Windows "Animate controls and elements" accessibility preference.
UA_FM_ReducedMotion() {
    value := 1
    DllCall("user32\SystemParametersInfoW", "UInt", 0x1042, "UInt", 0, "UInt*", &value, "UInt", 0)
    return !value  ; SPI_GETCLIENTAREAANIMATION: 0 means animations off.
}

UA_FM_Level() {
    global UA_Floater_Config
    motion := "balanced"
    try motion := UA_Floater_Config.Get("bubbles", Map()).Get("motion", "balanced")
    if !InStr("|quiet|balanced|expressive|", "|" motion "|")
        motion := "balanced"
    return motion
}

UA_FM_Duration(kind) {
    if UA_FM_ReducedMotion()
        return 0
    level := UA_FM_Level()
    if level = "quiet"
        return 0
    base := Map("fade", 110, "slide", 130, "reflow", 150)
    ms := base.Has(kind) ? base[kind] : 120
    return level = "expressive" ? Round(ms * 1.4) : ms
}

; Cancel whatever is running for hwnd; the next animation replaces it.
UA_FM_Cancel(hwnd) {
    global UA_FM_Active
    ; Map.Delete throws when the key is absent; releases without an
    ; active animation are the common case.
    if UA_FM_Active.Has(hwnd)
        UA_FM_Active.Delete(hwnd)
}

UA_FM_Start(hwnd, fx, fy, fOpacity, tx, ty, tOpacity, ms, tw := 0, th := 0, done := 0) {
    global UA_FM_Active, UA_FM_TimerOn
    DetectHiddenWindows true  ; windows may be animated before first Show
    if ms <= 0 {
        if tx != "" || tw || th {
            ; Unspecified members fall back to the window's current geometry.
            rect := UA_FL_WindowRect(hwnd)
            x := tx != "" ? tx : (IsObject(rect) ? rect["left"] : 0)
            y := ty != "" ? ty : (IsObject(rect) ? rect["top"] : 0)
            w := tw ? tw : (IsObject(rect) ? rect["right"] - rect["left"] : 0)
            h := th ? th : (IsObject(rect) ? rect["bottom"] - rect["top"] : 0)
            DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y,
                "Int", w, "Int", h, "UInt", 0x0004 | 0x0010) ; NOZORDER|NOACTIVATE
        }
        if tOpacity != ""
            WinSetTransparent(tOpacity, "ahk_id " hwnd)
        if UA_FM_Active.Has(hwnd)
            UA_FM_Active.Delete(hwnd)
    } else
        UA_FM_Active[hwnd] := Map("t0", A_TickCount, "ms", ms, "fx", fx, "fy", fy
            , "fo", fOpacity, "tx", tx, "ty", ty, "to", tOpacity
            , "tw", tw, "th", th, "done", done)
    if !UA_FM_TimerOn && UA_FM_Active.Count {
        UA_FM_TimerOn := true
        SetTimer(UA_FM_Tick, 16)
    }
}

UA_FM_CurrentOpacity(hwnd) {
    fromOpacity := 255
    if hwnd
        try {
            currentOpacity := WinGetTransparent("ahk_id " hwnd)
            if IsNumber(currentOpacity)
                fromOpacity := currentOpacity
        }
    return fromOpacity
}

UA_FM_Fade(hwnd, targetOpacity, ms) {
    if !hwnd
        return
    UA_FM_Start(hwnd, "", "", UA_FM_CurrentOpacity(hwnd), "", "", targetOpacity, ms)
}

UA_FM_Move(hwnd, x, y, ms) {
    if !hwnd
        return
    if ms <= 0 {
        UA_FM_Start(hwnd, "", "", "", x, y, "", 0)
        return
    }
    rect := UA_FL_WindowRect(hwnd)
    UA_FM_Start(hwnd, rect["left"], rect["top"], "", x, y, "", ms)
}

UA_FM_Tick() {
    global UA_FM_Active, UA_FM_TimerOn
    DetectHiddenWindows true  ; WinSetTransparent/SetWindowPos on pre-Show windows
    if !UA_FM_Active.Count {
        UA_FM_TimerOn := false
        SetTimer(UA_FM_Tick, 0)
        return
    }
    now := A_TickCount
    for hwnd, anim in UA_FM_Active.Clone() {
        t := (now - anim["t0"]) / anim["ms"]
        if t >= 1 {
            done := anim.Get("done", 0)
            tw := anim["tw"], th := anim["th"]
            try UA_FM_Start(hwnd, "", "", "", anim["tx"], anim["ty"], anim["to"], 0, tw, th)
            if done
                try done(hwnd)
            continue
        }
        e := 1 - (1 - t) * (1 - t)  ; ease-out quad; interruptible at any step
        geo := anim["tx"] != "" || anim["tw"] || anim["th"]
        if geo {
            rect := UA_FL_WindowRect(hwnd)
            if IsObject(rect) {
                x := anim["tx"] != ""
                    ? Round(anim["fx"] + (anim["tx"] - anim["fx"]) * e) : rect["left"]
                y := anim["ty"] != ""
                    ? Round(anim["fy"] + (anim["ty"] - anim["fy"]) * e) : rect["top"]
                w := anim["tw"] ? anim["tw"] : rect["right"] - rect["left"]
                h := anim["th"] ? anim["th"] : rect["bottom"] - rect["top"]
                try DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", y,
                    "Int", w, "Int", h, "UInt", 0x0004 | 0x0010)
            }
        }
        if anim["to"] != ""
            try WinSetTransparent(Round(anim["fo"] + (anim["to"] - anim["fo"]) * e), "ahk_id " hwnd)
    }
}
