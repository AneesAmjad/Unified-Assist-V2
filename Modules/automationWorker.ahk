#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include %A_ScriptDir%\automationRecordingData.ahk
#Include %A_ScriptDir%\automationNativeTargets.ahk
; Explicit desktop or single-window recording/playback. No idle input hooks.
if A_Args.Length != 10
    ExitApp(2)
global AW_Mode := A_Args[1], AW_Target := Integer(A_Args[2]), AW_ParentPid := Integer(A_Args[3])
global AW_Dir := A_Args[4], AW_Speed := Number(A_Args[5]), AW_Repeat := Integer(A_Args[6])
global AW_Scope := A_Args[8], AW_Toolbar := Integer(A_Args[9]), AW_Adaptive := A_Args[10] = "1"
global AW_Paused := false, AW_PauseAt := 0, AW_AnchorQueue := [], AW_Resolved := Map()
global AW_AppQueue := [], AW_AppCache := Map(), AW_Exclude := Map(), AW_Allowed := UA_AR_AllowedAll()
if !(AW_Scope = "desktop" || AW_Scope = "window")
    ExitApp(2)
if !DirExist(AW_Dir) || !(AW_Mode = "record" || AW_Mode = "play") || AW_Speed < 0.25 || AW_Speed > 5 || AW_Repeat < 0 || AW_Repeat > 100
    ExitApp(2)
global AW_Parent := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", AW_ParentPid, "Ptr")
if !AW_Parent || (AW_Scope = "window" && !WinExist("ahk_id " AW_Target))
    ExitApp(2)
global AW_Pid := Integer(A_Args[7])
if AW_Scope = "window" && WinGetPID("ahk_id " AW_Target) != AW_Pid
    ExitApp(2)
global AW_X := 0, AW_Y := 0, AW_W := 0, AW_H := 0
global AW_KHook := 0, AW_MHook := 0, AW_KCallback := 0, AW_MCallback := 0
global AW_Events := [], AW_Keys := Map(), AW_Buttons := Map(), AW_Last := 0, AW_LastMove := 0
global AW_Started := false, AW_Cancel := false, AW_Result := "Stopped", AW_Begin := A_TickCount
global AW_LastReport := 0, AW_Reported := -1, AW_Sent := 0
global AW_Index := 1, AW_Cycle := 1, AW_Due := 0, AW_Finished := false, AW_DesktopCheck := 0
CoordMode("Mouse", "Screen")
SendMode("Event")
SendLevel(0)
SetKeyDelay(-1, -1)
SetMouseDelay(-1)
OnExit(AW_Exit)
OnError(AW_Error)
try {
    if AW_Scope = "desktop" {
        AW_X := SysGet(76), AW_Y := SysGet(77), AW_W := SysGet(78), AW_H := SysGet(79)
    } else
        WinGetClientPos(&AW_X, &AW_Y, &AW_W, &AW_H, "ahk_id " AW_Target)
    if AW_Mode = "play"
        AW_Events := AW_Load()
    else {
        if FileExist(AW_Dir "\exclude.txt")
            AW_Exclude := UA_AR_ExcludeMap(FileRead(AW_Dir "\exclude.txt", "UTF-8"))
        if FileExist(AW_Dir "\types.txt") {
            rawTypes := Trim(FileRead(AW_Dir "\types.txt", "UTF-8"))
            for kind in AW_Allowed
                AW_Allowed[kind] := !!InStr("|" rawTypes "|", "|" kind "|")
        }
    }
    AW_KCallback := CallbackCreate(AW_Keyboard, "Fast", 3)
    AW_MCallback := CallbackCreate(AW_Mouse, "Fast", 3)
    moduleHandle := DllCall("GetModuleHandleW", "Ptr", 0, "Ptr")
    AW_KHook := DllCall("SetWindowsHookExW", "Int", 13, "Ptr", AW_KCallback, "Ptr", moduleHandle, "UInt", 0, "Ptr")
    AW_MHook := DllCall("SetWindowsHookExW", "Int", 14, "Ptr", AW_MCallback, "Ptr", moduleHandle, "UInt", 0, "Ptr")
    if !AW_KHook || !AW_MHook
        throw Error("Could not install temporary input hooks.")
    SetTimer(AW_Tick, 20)
    Persistent()
} catch as err {
    AW_Result := "Worker could not start: " err.Message
    ExitApp(1)
}

AW_AnyDown() {
    loop 254 {
        if DllCall("GetAsyncKeyState", "Int", A_Index, "Short") & 0x8000
            return true
    }
    return false
}

AW_DesktopReady() {
    desktop := DllCall("OpenInputDesktop", "UInt", 0, "Int", false, "UInt", 1, "Ptr")
    if !desktop
        return false
    try {
        buf := Buffer(256, 0), needed := 0
        return DllCall("GetUserObjectInformationW", "Ptr", desktop, "Int", 2, "Ptr", buf,
            "UInt", buf.Size, "UInt*", &needed) && StrLower(StrGet(buf, "UTF-16")) = "default"
    } finally DllCall("CloseDesktop", "Ptr", desktop)
}

AW_ValidTarget() {
    global AW_Target, AW_Pid, AW_X, AW_Y, AW_W, AW_H, AW_Scope
    if AW_Scope = "desktop"
        return SysGet(76) = AW_X && SysGet(77) = AW_Y && SysGet(78) = AW_W && SysGet(79) = AW_H
    try {
        if !WinActive("ahk_id " AW_Target) || WinGetPID("ahk_id " AW_Target) != AW_Pid
            return false
        WinGetClientPos(&x, &y, &w, &h, "ahk_id " AW_Target)
        return x = AW_X && y = AW_Y && w = AW_W && h = AW_H
    } catch {
        return false
    }
}

AW_Add(kind, a, b, c := 0, d := 0, hwnd := 0) {
    global AW_Events, AW_Last, AW_Cancel, AW_Result, AW_AppQueue
    if AW_Events.Length >= 20000 {
        AW_Cancel := true, AW_Result := "Recording limit reached."
        return
    }
    tick := A_TickCount
    event := [AW_Events.Length ? Max(0, tick - AW_Last) : 0, kind, a, b, c, d, "", "?"]
    AW_Events.Push(event)
    pid := 0
    if hwnd && DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid) && pid
        AW_AppQueue.Push([event, pid])
    AW_Last := tick
    return event
}

AW_IsControllerWindow(hwnd) {
    global AW_ParentPid
    pid := 0
    return hwnd && DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid) && pid = AW_ParentPid
}

AW_Keyboard(code, message, data) {
    global AW_Started, AW_Mode, AW_Cancel, AW_Result, AW_Keys, AW_Target, AW_Scope, AW_Paused
    if code = 0 && AW_Started && !AW_Cancel && !AW_Paused && !(NumGet(data, 8, "UInt") & 0x10) {
        if AW_Mode = "play"
            AW_Cancel := true, AW_Result := "Playback interrupted by keyboard."
        else if AW_Scope = "desktop" && AW_IsControllerWindow(DllCall("GetForegroundWindow", "Ptr")) {
            ; Do not record our own GUI interactions or input used to stop a recording.
        } else if AW_Scope = "window" && DllCall("GetForegroundWindow", "Ptr") != AW_Target
            AW_Cancel := true, AW_Result := "Target window changed."
        else {
            vk := NumGet(data, 0, "UInt"), sc := NumGet(data, 4, "UInt")
            if NumGet(data, 8, "UInt") & 1
                sc |= 0x100
            down := message = 0x100 || message = 0x104
            ; Reserved emergency gesture. Do not record its final key.
            if down && vk = 0x7B && (DllCall("GetAsyncKeyState", "Int", 0x11, "Short") & 0x8000)
                && (DllCall("GetAsyncKeyState", "Int", 0x12, "Short") & 0x8000)
                && (DllCall("GetAsyncKeyState", "Int", 0x10, "Short") & 0x8000)
                AW_Cancel := true, AW_Result := "Recording stopped."
            else {
                keyId := vk ":" sc
                if down {
                    AW_Keys[keyId] := [vk, sc]
                    AW_Add("k", vk, sc, 1, 0, DllCall("GetForegroundWindow", "Ptr"))
                } else if AW_Keys.Has(keyId) {
                    AW_Add("k", vk, sc, 0, 0, DllCall("GetForegroundWindow", "Ptr"))
                    AW_Keys.Delete(keyId)
                }
            }
        }
    }
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", code, "Ptr", message, "Ptr", data, "Ptr")
}

AW_Mouse(code, message, data) {
    global AW_Started, AW_Mode, AW_Cancel, AW_Result, AW_Buttons, AW_LastMove, AW_Target, AW_X, AW_Y, AW_W, AW_H, AW_Scope
    global AW_Paused, AW_Toolbar, AW_Adaptive, AW_AnchorQueue
    if code = 0 && AW_Started && !AW_Cancel && !(NumGet(data, 12, "UInt") & 1) {
        ; Ordinary pointer motion is irrelevant. Avoid extra native calls on that hot path.
        if message = 0x200 && (AW_Paused || AW_Mode = "play" || !AW_Buttons.Count)
            return DllCall("CallNextHookEx", "Ptr", 0, "Int", code, "Ptr", message, "Ptr", data, "Ptr")
        sx := NumGet(data, 0, "Int"), sy := NumGet(data, 4, "Int")
        x := sx - AW_X, y := sy - AW_Y
        point := (sy << 32) | (sx & 0xFFFFFFFF)
        under := DllCall("WindowFromPoint", "Int64", point, "Ptr")
        top := DllCall("GetAncestor", "Ptr", under, "UInt", 2, "Ptr")
        if AW_Paused || (AW_Toolbar && top = AW_Toolbar) {
            ; Toolbar input must neither be captured nor cancel playback.
        } else if AW_Mode = "play" {
            ; Pointer jitter and programmatic cursor movement must not cancel a replay.
            ; Physical clicks and wheel input still cancel immediately.
            if message != 0x200
                AW_Cancel := true, AW_Result := "Playback interrupted by mouse input."
        } else if message = 0x200 {
            if AW_Buttons.Count && A_TickCount - AW_LastMove >= 20 {
                if x < 0 || y < 0 || x >= AW_W || y >= AW_H
                    AW_Cancel := true, AW_Result := "Drag left the target window."
                else
                    AW_Add("m", x, y, 0, 0, top), AW_LastMove := A_TickCount
            }
        } else {
            if AW_IsControllerWindow(top) {
                ; Ignore Floater/menu clicks belonging to the recorder controller.
            } else if (AW_Scope = "window" && top != AW_Target) || x < 0 || y < 0 || x >= AW_W || y >= AW_H
                AW_Cancel := true, AW_Result := "Mouse left the target window."
            else if message = 0x20A || message = 0x20E {
                delta := NumGet(data, 10, "Short")
                if delta
                    AW_Add("w", x, y, message = 0x20A ? 0 : 1, delta, top)
            } else {
                buttonId := message = 0x201 || message = 0x202 ? 1
                    : message = 0x204 || message = 0x205 ? 2
                    : message = 0x207 || message = 0x208 ? 3
                    : message = 0x20B || message = 0x20C ? 3 + NumGet(data, 10, "UShort") : 0
                if buttonId >= 1 && buttonId <= 5 {
                    down := message = 0x201 || message = 0x204 || message = 0x207 || message = 0x20B
                    if down {
                        AW_Buttons[buttonId] := true
                        event := AW_Add("b", x, y, buttonId, 1, top)
                        if AW_Adaptive && AW_Scope = "desktop" && IsObject(event) && under && under != top
                            AW_AnchorQueue.Push([event, under, top, sx, sy])
                    } else if AW_Buttons.Has(buttonId) {
                        AW_Add("b", x, y, buttonId, 0, top)
                        AW_Buttons.Delete(buttonId)
                    }
                }
            }
        }
    }
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", code, "Ptr", message, "Ptr", data, "Ptr")
}

AW_Load() {
    global AW_Dir, AW_W, AW_H
    path := AW_Dir "\events.txt"
    if !FileExist(path) || FileGetSize(path) > 2000000
        throw Error("Invalid recording file.")
    events := UA_AR_Parse(FileRead(path, "UTF-8"), AW_W, AW_H)
    UA_AR_Groups(events)
    return events
}

AW_DrainAnchors() {
    global AW_AnchorQueue, AW_AppQueue, AW_AppCache
    apps := AW_AppQueue, AW_AppQueue := []
    for item in apps {
        pid := item[2]
        if !AW_AppCache.Has(pid) {
            name := "?"
            try name := StrLower(ProcessGetName(pid))
            AW_AppCache[pid] := UA_AR_ValidApp(name) ? name : "?"
        }
        item[1][8] := AW_AppCache[pid]
    }
    queue := AW_AnchorQueue, AW_AnchorQueue := []
    for item in queue {
        try {
            anchor := UA_ANT_Capture(item[2], item[3], item[4], item[5])
            if anchor != ""
                item[1][7] := anchor
        }
    }
}

; Pause only at an input boundary. Recording discards unfinished gestures;
; playback waits until the current chord/drag completes, never releases it early.
AW_HandlePause(tick) {
    global AW_Dir, AW_Mode, AW_Paused, AW_PauseAt, AW_Keys, AW_Buttons, AW_Last, AW_Due, AW_Events
    wanted := !!FileExist(AW_Dir "\pause")
    if wanted && !AW_Paused {
        if AW_Mode = "play" && (AW_Keys.Count || AW_Buttons.Count)
            return false
        ; Freeze capture before normalizing partial input so hook callbacks
        ; cannot append a new gesture during the pause transition.
        AW_Paused := true, AW_PauseAt := tick
        if AW_Mode = "record" {
            AW_DrainAnchors()
            AW_Events := UA_AR_Balance(AW_Events)
            AW_Keys.Clear(), AW_Buttons.Clear()
        }
        try FileAppend("paused", AW_Dir "\paused", "UTF-8")
    }
    if AW_Paused && !wanted && !AW_AnyDown() {
        if AW_Mode = "play"
            AW_Due += tick - AW_PauseAt
        else
            AW_Last := tick
        AW_Paused := false
        try FileDelete(AW_Dir "\paused")
    }
    return AW_Paused
}

AW_SendPacket(packet) {
    if DllCall("SendInput", "UInt", 1, "Ptr", packet.Ptr, "Int", packet.Size, "UInt") != 1
        throw Error("Windows rejected simulated input. Check whether the target runs elevated.")
}

AW_Key(vk, sc, down) {
    ; Same SendLevel(0) marker used by the existing native text-snippet sender.
    ; Explicit Win32 INPUT returns a count instead of silently failing.
    packet := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
    offset := A_PtrSize = 8 ? 8 : 4
    NumPut("UInt", 1, packet, 0)
    NumPut("UShort", sc ? 0 : vk, packet, offset)
    NumPut("UShort", sc & 0xFF, packet, offset + 2)
    flags := (sc ? 8 : 0) | (sc & 0x100 ? 1 : 0) | (down ? 0 : 2)
    NumPut("UInt", flags, packet, offset + 4)
    NumPut("UPtr", 0xFFC3D44D, packet, A_PtrSize = 8 ? 24 : 16)
    AW_SendPacket(packet)
}

AW_MousePacket(flags, dx := 0, dy := 0, payload := 0) {
    packet := Buffer(A_PtrSize = 8 ? 40 : 28, 0)
    offset := A_PtrSize = 8 ? 8 : 4
    NumPut("Int", dx, "Int", dy, "UInt", payload & 0xFFFFFFFF, "UInt", flags, packet, offset)
    NumPut("UPtr", 0xFFC3D44D, packet, A_PtrSize = 8 ? 32 : 24)
    AW_SendPacket(packet)
}

AW_Move(x, y) {
    left := SysGet(76), top := SysGet(77), width := SysGet(78), height := SysGet(79)
    if width < 2 || height < 2 || x < left || y < top || x >= left + width || y >= top + height
        throw Error("Mouse target is outside the virtual desktop.")
    ; Use the center of the destination pixel for absolute virtual-desktop input.
    nx := Min(65535, Floor((x - left + 0.5) * 65536 / width))
    ny := Min(65535, Floor((y - top + 0.5) * 65536 / height))
    AW_MousePacket(0xC001, nx, ny)
}

AW_Button(id, down) {
    static downFlags := [2, 8, 32, 128, 128], upFlags := [4, 16, 64, 256, 256]
    AW_MousePacket(down ? downFlags[id] : upFlags[id], 0, 0, id >= 4 ? id - 3 : 0)
}

AW_Release() {
    global AW_Keys, AW_Buttons
    for _, pair in AW_Keys
        try AW_Key(pair[1], pair[2], false)
    for buttonId in AW_Buttons
        try AW_Button(buttonId, false)
    AW_Keys.Clear(), AW_Buttons.Clear()
}

AW_PlayEvent(p) {
    global AW_X, AW_Y, AW_Keys, AW_Buttons, AW_Target, AW_Scope, AW_Adaptive, AW_Resolved, AW_Events, AW_Index
    kind := p[2]
    if kind = "k" {
        if AW_Scope = "desktop" && AW_IsControllerWindow(DllCall("GetForegroundWindow", "Ptr"))
            throw Error("Playback stopped rather than typing into Unified Assist controls.")
        keyId := p[3] ":" p[4]
        if p[5]
            AW_Keys[keyId] := [p[3], p[4]]
        AW_Key(p[3], p[4], p[5])
        if !p[5] && AW_Keys.Has(keyId)
            AW_Keys.Delete(keyId)
        return
    }
    sx := AW_X + p[3], sy := AW_Y + p[4]
    ; Adapt simple clicks only. A drag or intervening action retains original coordinates.
    if AW_Adaptive && AW_Scope = "desktop" && kind = "b" {
        if p[6] && p.Length >= 7 && p[7] != "" && AW_Index < AW_Events.Length {
            next := AW_Events[AW_Index + 1]
            if next[2] = "b" && next[5] = p[5] && !next[6] && Abs(next[3]-p[3]) <= 3 && Abs(next[4]-p[4]) <= 3 {
                point := UA_ANT_Resolve(p[7], sx, sy)
                sx := point[1], sy := point[2], AW_Resolved[p[5]] := point
            }
        } else if !p[6] && AW_Resolved.Has(p[5]) {
            point := AW_Resolved[p[5]], sx := point[1], sy := point[2]
            AW_Resolved.Delete(p[5])
        }
    }
    under := DllCall("WindowFromPoint", "Int64", (sy << 32) | (sx & 0xFFFFFFFF), "Ptr")
    top := DllCall("GetAncestor", "Ptr", under, "UInt", 2, "Ptr")
    if AW_Scope = "window" && top != AW_Target
        throw Error("Mouse target is obstructed.")
    if AW_Scope = "desktop" && (kind = "w" || (kind = "b" && p[6])) && AW_IsControllerWindow(top)
        throw Error("Playback stopped rather than clicking Unified Assist controls.")
    AW_Move(sx, sy)
    if kind = "b" {
        if p[6]
            AW_Buttons[p[5]] := true
        AW_Button(p[5], p[6])
        if !p[6] && AW_Buttons.Has(p[5])
            AW_Buttons.Delete(p[5])
    } else if kind = "w" {
        ; Preserve wheel delta, including high-resolution trackpad events.
        AW_MousePacket(p[5] ? 0x1000 : 0x800, 0, 0, p[6])
    }
}

AW_Tick() {
    global AW_Parent, AW_Dir, AW_Mode, AW_Started, AW_Begin, AW_Last, AW_Cancel, AW_Result, AW_Finished
    global AW_Events, AW_Index, AW_Cycle, AW_Repeat, AW_Speed, AW_Due, AW_DesktopCheck, AW_Sent
    if !DirExist(AW_Dir) || DllCall("WaitForSingleObject", "Ptr", AW_Parent, "UInt", 0, "UInt") != 0x102
        ExitApp(2)
    if FileExist(AW_Dir "\stop") || AW_Cancel {
        if !AW_Cancel
            AW_Result := AW_Mode = "record" ? "Recording stopped." : "Playback stopped."
        AW_Finished := true
        ExitApp()
    }
    tick := A_TickCount
    checkDesktop := !AW_Started || AW_Mode = "play" || tick - AW_DesktopCheck >= 250
    if checkDesktop
        AW_DesktopCheck := tick
    if !AW_ValidTarget() || (checkDesktop && !AW_DesktopReady()) {
        AW_Result := "Target geometry changed or the desktop is unavailable."
        AW_Finished := AW_Started
        ExitApp(1)
    }
    if !AW_Started {
        if tick - AW_Begin > 5000 {
            AW_Result := "Release held input and try again."
            ExitApp(1)
        }
        if tick - AW_Begin < 300 || AW_AnyDown()
            return
        AW_Started := true, AW_Last := tick, AW_Begin := tick
        FileAppend("ready", AW_Dir "\ready", "UTF-8")
        if AW_Mode = "play"
            AW_Due := tick + Round(AW_Events[1][1] / AW_Speed)
        return
    }
    if tick - AW_Begin > 600000 {
        AW_Result := "Ten-minute session limit reached."
        AW_Finished := true
        ExitApp()
    }
    if AW_Mode = "record"
        AW_DrainAnchors()
    if AW_HandlePause(tick) {
        AW_ReportProgress(tick)
        return
    }
    AW_ReportProgress(tick)
    if AW_Mode = "record" || tick < AW_Due
        return
    try {
        ; Bounded batch allows zero-delay events without a busy loop.
        loop 32 {
            if AW_Cancel || A_TickCount < AW_Due || AW_HandlePause(A_TickCount)
                return
            if !AW_ValidTarget()
                throw Error("Playback target changed.")
            AW_PlayEvent(AW_Events[AW_Index])
            AW_Sent++, AW_Index++
            if AW_Index > AW_Events.Length {
                AW_Release()
                if AW_Repeat && AW_Cycle >= AW_Repeat {
                    AW_Result := "Playback completed.", AW_Finished := true
                    ExitApp()
                }
                AW_Cycle++, AW_Index := 1, AW_Due := A_TickCount + 250
            }
            AW_Due += Round(AW_Events[AW_Index][1] / AW_Speed)
        }
    } catch as err {
        AW_Result := err.Message
        ExitApp(1)
    }
}

AW_ReportProgress(tick) {
    global AW_Mode, AW_Events, AW_Dir, AW_LastReport, AW_Reported, AW_Sent
    count := AW_Mode = "record" ? AW_Events.Length : AW_Sent
    if tick - AW_LastReport < 250 || count = AW_Reported
        return
    AW_LastReport := tick, AW_Reported := count
    try {
        FileAppend(String(count), AW_Dir "\progress.tmp", "UTF-8")
        FileMove(AW_Dir "\progress.tmp", AW_Dir "\progress.txt", true)
    } catch {
        try FileDelete(AW_Dir "\progress.tmp")
    }
}

AW_Error(err, mode) {
    global AW_Result
    static handling := false
    if handling
        return true
    handling := true
    AW_Result := "Worker error: " err.Message
    ExitApp(1)
}

AW_Exit(reason, exitCode) {
    global AW_KHook, AW_MHook, AW_KCallback, AW_MCallback, AW_Parent, AW_Mode, AW_Started, AW_Events, AW_Dir, AW_Result, AW_Finished, AW_Sent
    global AW_Exclude, AW_Allowed
    SetTimer(AW_Tick, 0)
    if AW_KHook
        DllCall("UnhookWindowsHookEx", "Ptr", AW_KHook)
    if AW_MHook
        DllCall("UnhookWindowsHookEx", "Ptr", AW_MHook)
    if AW_KCallback
        CallbackFree(AW_KCallback)
    if AW_MCallback
        CallbackFree(AW_MCallback)
    if AW_Mode = "play"
        AW_Release()
    ; Never save a recording after the owning process has gone away.
    alive := AW_Parent && DllCall("WaitForSingleObject", "Ptr", AW_Parent, "UInt", 0, "UInt") = 0x102
    if AW_Parent
        DllCall("CloseHandle", "Ptr", AW_Parent)
    if alive && DirExist(AW_Dir) {
        if AW_Mode = "record" && AW_Started && AW_Finished {
            AW_DrainAnchors()
            balanced := UA_AR_Balance(AW_Events)
            before := balanced.Length
            if before
                balanced := UA_AR_Flatten(UA_AR_FilterGroups(UA_AR_Groups(balanced), AW_Exclude, AW_Allowed))
            if before > balanced.Length
                AW_Result .= " " (before - balanced.Length) " filtered events."
            if balanced.Length {
                try FileAppend(UA_AR_Serialize(balanced), AW_Dir "\events.txt", "UTF-8")
                AW_Result .= " " balanced.Length " events captured."
            } else
                AW_Result .= " No complete input events captured."
        } else if AW_Mode = "record" && !AW_Started
            AW_Result .= " Recording never started."
        if AW_Mode = "play"
            AW_Result .= " " AW_Sent " events sent."
        try FileAppend(AW_Result, AW_Dir "\result.txt", "UTF-8")
    }
    return 0
}
