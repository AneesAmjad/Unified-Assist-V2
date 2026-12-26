;=======================================================================
; WHEEL VOLUME
; Change sound with the scroll wheel while hovering the tray sound icon.
;=======================================================================

; True when the mouse hovers the taskbar's notification area:
; TrayClockWClass = the clock, TrayNotifyWnd/SystemTray/ToolbarWindow32 = tray icons (incl. speaker).
; Used by the Wheel Volume #HotIf context so scrolling elsewhere never
; activates those hotkeys (each activation counts toward #MaxHotkeysPerInterval).
UA_WheelOverTray() {
    MouseGetPos(&mx, &my, &wnd, &ctrl)
    cls := WinGetClass("ahk_id " wnd)
    if !(cls = "Shell_TrayWnd" || cls = "NotifyIconOverflowWindow")
        return false
    return (ctrl = "TrayClockWClass" || InStr(ctrl, "TrayNotify") || InStr(ctrl, "SystemTray") || InStr(ctrl, "ToolbarWindow32"))
}

; Windows 11 often exposes a glyph/text leaf underneath the cursor rather
; than the accessible button. Walk the raw UIA parents, not siblings or
; arbitrary descendants, and recognize the native Quick Settings control.
; Cache only repeated queries at the same point for competing HotIf variants.
UA_WheelOverSoundIcon() {
    static volumeUia := 0, volumeCache := 0
    volumePoint := Buffer(8, 0)
    if !DllCall("user32\GetCursorPos", "Ptr", volumePoint, "Int")
        return false
    volumePacked := NumGet(volumePoint, 0, "Int64")
    try {
        volumeWnd := DllCall("user32\WindowFromPoint", "Int64", volumePacked, "Ptr")
        if !volumeWnd
            return false
        volumeRoot := DllCall("user32\GetAncestor", "Ptr", volumeWnd, "UInt", 2, "Ptr")
        if !volumeRoot
            return false
        volumeClass := WinGetClass("ahk_id " volumeRoot)
        if volumeClass != "Shell_TrayWnd" && volumeClass != "Shell_SecondaryTrayWnd"
            return false
        if IsObject(volumeCache) && volumeCache["hwnd"] = volumeWnd
            && volumeCache["point"] = volumePacked && A_TickCount - volumeCache["tick"] <= 100
            return volumeCache["match"]
        if !volumeUia
            volumeUia := UA_QAP_CreateUIA()
        if !volumeUia
            return false
        volumeMatch := UA_Volume_HitTest(volumeUia, volumePacked)
        volumeCache := Map("hwnd", volumeWnd, "point", volumePacked, "tick", A_TickCount, "match", volumeMatch)
        return volumeMatch
    } catch {
        return false
    }
}

; Use explicit accessible names/IDs. SystemTrayIcon alone is generic and
; also identifies non-audio icons. ControlCenterButton is the combined
; Windows 11 network/sound/battery button.
UA_Volume_IsSoundElement(volumeName, volumeId, volumeClass := "") {
    return !!RegExMatch(volumeName, "i)\b(volume|speaker(?:s)?|sound|audio|muted|quick settings)\b")
        || !!RegExMatch(volumeId, "i)(volume|speaker|soundicon|audioicon|quicksettings|controlcenter)")
        || !!RegExMatch(volumeClass, "i)(?:^|\.)(?:VolumeIcon|SoundIcon|AudioIcon|ControlCenterButton|QuickSettingsButton)$")
}

UA_Volume_HitTest(volumeUia, volumePacked) {
    volumeElement := 0, volumeWalker := 0
    try {
        volumeAutomationTable := NumGet(volumeUia, "Ptr")
        ; IUIAutomation::ElementFromPoint (7), get_RawViewWalker (17).
        DllCall(NumGet(volumeAutomationTable, 7 * A_PtrSize, "Ptr"),
            "Ptr", volumeUia, "Int64", volumePacked, "Ptr*", &volumeElement, "HRESULT")
        if !volumeElement
            return false
        ; Check the leaf even if retrieving the walker fails.
        try DllCall(NumGet(volumeAutomationTable, 17 * A_PtrSize, "Ptr"),
            "Ptr", volumeUia, "Ptr*", &volumeWalker, "HRESULT")
        Loop 6 {
            if !volumeElement
                break
            volumeVtable := NumGet(volumeElement, "Ptr")
            volumeName := UA_Volume_UIAText(volumeElement, volumeVtable, 23)
            volumeId := UA_Volume_UIAText(volumeElement, volumeVtable, 29)
            volumeClass := UA_Volume_UIAText(volumeElement, volumeVtable, 30)
            ; Do not match a generic taskbar/tray container or climb past it.
            if RegExMatch(volumeId, "i)^(?:SystemTrayFrame|TaskbarFrame|NotificationAreaIcons|NotifyIconStack|RootGrid|TaskbarRoot)$")
                || RegExMatch(volumeClass, "i)(?:^|\.)(?:SystemTrayFrame|TaskbarFrame|Shell_TrayWnd|Shell_SecondaryTrayWnd)$")
                break
            if UA_Volume_IsSoundElement(volumeName, volumeId, volumeClass)
                return true
            ; A named, separate non-audio system icon is not the combined
            ; quick-settings button. Do not turn its ancestor into a match.
            if RegExMatch(volumeName, "i)^(?:clock|date and time|show hidden icons|notification center|show desktop)\b")
                break
            if !volumeWalker
                break
            volumeParent := 0
            DllCall(NumGet(NumGet(volumeWalker, "Ptr"), 3 * A_PtrSize, "Ptr"),
                "Ptr", volumeWalker, "Ptr", volumeElement, "Ptr*", &volumeParent, "HRESULT")
            UA_Volume_UIARelease(volumeElement)
            volumeElement := volumeParent
        }
        return false
    } catch {
        return false
    } finally {
        UA_Volume_UIARelease(volumeElement)
        UA_Volume_UIARelease(volumeWalker)
    }
}

UA_Volume_UIARelease(volumePtr) {
    if volumePtr
        DllCall(NumGet(NumGet(volumePtr, "Ptr"), 2 * A_PtrSize, "Ptr"), "Ptr", volumePtr, "UInt")
}

UA_Volume_UIAText(volumeElement, volumeVtable, volumeSlot) {
    volumeBstr := 0
    try {
        DllCall(NumGet(volumeVtable, volumeSlot * A_PtrSize, "Ptr"),
            "Ptr", volumeElement, "Ptr*", &volumeBstr, "HRESULT")
        return volumeBstr ? StrGet(volumeBstr, "UTF-16") : ""
    } catch {
        return ""
    } finally {
        if volumeBstr
            DllCall("oleaut32\SysFreeString", "Ptr", volumeBstr)
    }
}

UA_Volume_ToggleMute(*) {
    ; The shared Tray sound HotIf already validated the clicked target.
    ; Rechecking UIA after the mouse event can see a different element.
    if !UA_ModuleEnabled("Wheel Volume")
        return
    SoundSetMute(-1)
    MouseGetPos(&volumeX, &volumeY)
    ToolTip(SoundGetMute() ? "Volume: Muted" : "Volume: " Round(SoundGetVolume()) "% (Unmuted)",
        volumeX + 8, volumeY + 8, 19)
    SetTimer(RemoveVolumeTip, -2000)
}

MouseWheelVolume(step) {
    if !UA_WheelOverTray()
        return
    MouseGetPos(&mx, &my)

    SoundSetVolume(step)
    SoundSetMute(0)
    vol := Round(SoundGetVolume())

    ToolTip("Volume: " vol "%", mx + 8, my + 8, 19)
    SetTimer(RemoveVolumeTip, -2000)  ; negative = run once, no need to toggle off manually
}

RemoveVolumeTip(*) {
    ToolTip(,,,19)
}
