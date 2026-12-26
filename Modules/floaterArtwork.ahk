; Transparent, cached character rendering. GDI+ honors the PNG's alpha;
; magenta color-keying (WinSetTransColor) cannot preserve soft edges.
global UA_FA_Token := 0
global UA_FA_Image := 0
global UA_FA_DC := 0
global UA_FA_Bitmap := 0
global UA_FA_OldBitmap := 0
global UA_FA_Width := 0
global UA_FA_Height := 0
global UA_FA_State := "idle"
global UA_FA_BitmapState := ""
global UA_FA_Atlas := false
global UA_FA_ReactionFrames := []
global UA_FA_ReactionIndex := 0
global UA_FA_HoldState := ""
global UA_FA_IdleCycle := 0

UA_FA_Init() {
    global UA_FA_Token, UA_FA_Image, UA_FA_Atlas
    static gdipModule := 0, exitRegistered := false
    if UA_FA_Image
        return true
    if !UA_FA_Token {
        ; Keep our own DLL reference: other modules may unload their GDI+
        ; reference before this renderer's OnExit handler runs.
        if !gdipModule
            gdipModule := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
        if !gdipModule
            return false
        init := Buffer(24, 0)
        NumPut("UInt", 1, init)
        token := 0
        if DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", init, "Ptr", 0, "UInt")
            return false
        UA_FA_Token := token
    }
    artwork := 0
    pack := UA_FC_Current()
    spritePath := pack["atlasPath"]
    UA_FA_Atlas := FileExist(spritePath) != ""
    if DllCall("gdiplus\GdipCreateBitmapFromFile",
        "WStr", UA_FA_Atlas ? spritePath : UA_Floater_AssetPath(),
        "Ptr*", &artwork, "UInt")
        return false
    UA_FA_Image := artwork
    atlasWidth := 0, atlasHeight := 0
    DllCall("gdiplus\GdipGetImageWidth", "Ptr", artwork, "UInt*", &atlasWidth)
    DllCall("gdiplus\GdipGetImageHeight", "Ptr", artwork, "UInt*", &atlasHeight)
    if atlasWidth != pack["columns"] * pack["cellWidth"]
        || atlasHeight != pack["rows"] * pack["cellHeight"] {
        DllCall("gdiplus\GdipDisposeImage", "Ptr", artwork)
        UA_FA_Image := 0
        return false
    }
    UA_FC_Play(UA_FA_State)
    if !exitRegistered {
        OnExit(UA_FA_Shutdown)
        exitRegistered := true
    }
    return true
}

UA_FA_Cache() {
    static frames := Map()
    return frames
}

UA_FA_ReleaseBitmap() {
    global UA_FA_DC, UA_FA_Bitmap, UA_FA_OldBitmap, UA_FA_Width, UA_FA_Height, UA_FA_BitmapState
    for key, frame in UA_FA_Cache() {
        DllCall("gdi32\SelectObject", "Ptr", frame[1], "Ptr", frame[3], "Ptr")
        DllCall("gdi32\DeleteObject", "Ptr", frame[2], "Int")
        DllCall("gdi32\DeleteDC", "Ptr", frame[1], "Int")
    }
    UA_FA_Cache().Clear()
    UA_FA_DC := 0, UA_FA_Bitmap := 0, UA_FA_OldBitmap := 0
    UA_FA_Width := 0, UA_FA_Height := 0, UA_FA_BitmapState := ""
}

UA_FA_EnsureBitmap(width, height) {
    global UA_FA_DC, UA_FA_Bitmap, UA_FA_OldBitmap, UA_FA_Width, UA_FA_Height
    global UA_FA_Image, UA_FA_Atlas, UA_FA_State, UA_FA_BitmapState
    if !UA_FA_Init()
        return false
    if UA_FA_Width != width || UA_FA_Height != height
        UA_FA_ReleaseBitmap()
    pack := UA_FC_Current()
    frameIndex := UA_FC_Playback.Frame
    cacheKey := pack["id"] "|" frameIndex
    if UA_FA_Cache().Has(cacheKey) {
        cached := UA_FA_Cache()[cacheKey]
        UA_FA_DC := cached[1], UA_FA_Bitmap := cached[2], UA_FA_OldBitmap := cached[3]
        UA_FA_BitmapState := cacheKey
        return true
    }
    screen := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
    if !screen
        return false
    try {
        memory := DllCall("gdi32\CreateCompatibleDC", "Ptr", screen, "Ptr")
        if !memory
            return false
        bitmapInfo := Buffer(44, 0)
        NumPut("UInt", 40, bitmapInfo, 0)
        NumPut("Int", width, bitmapInfo, 4)
        NumPut("Int", -height, bitmapInfo, 8) ; top-down BGRA
        NumPut("UShort", 1, bitmapInfo, 12)
        NumPut("UShort", 32, bitmapInfo, 14)
        bits := 0
        bitmap := DllCall("gdi32\CreateDIBSection", "Ptr", screen, "Ptr", bitmapInfo,
            "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        if !bitmap {
            DllCall("gdi32\DeleteDC", "Ptr", memory)
            return false
        }
        old := DllCall("gdi32\SelectObject", "Ptr", memory, "Ptr", bitmap, "Ptr")
        DllCall("msvcrt\memset", "Ptr", bits, "Int", 0, "UPtr", width * height * 4, "Ptr")
        graphics := 0
        status := DllCall("gdiplus\GdipCreateFromHDC", "Ptr", memory,
            "Ptr*", &graphics, "UInt")
        if !status {
            try {
                DllCall("gdiplus\GdipSetInterpolationMode", "Ptr", graphics, "Int", 7) ; bicubic
                DllCall("gdiplus\GdipSetPixelOffsetMode", "Ptr", graphics, "Int", 4)
                if UA_FA_Atlas {
                    srcX := Mod(frameIndex, pack["columns"]) * pack["cellWidth"]
                    srcY := Floor(frameIndex / pack["columns"]) * pack["cellHeight"]
                    scale := Min(width / pack["cellWidth"], height / pack["cellHeight"])
                    drawWidth := Round(pack["cellWidth"] * scale)
                    drawHeight := Round(pack["cellHeight"] * scale)
                    status := DllCall("gdiplus\GdipDrawImageRectRectI", "Ptr", graphics,
                        "Ptr", UA_FA_Image, "Int", Floor((width - drawWidth) / 2),
                        "Int", Floor((height - drawHeight) / 2), "Int", drawWidth, "Int", drawHeight,
                        "Int", srcX, "Int", srcY,
                        "Int", pack["cellWidth"], "Int", pack["cellHeight"],
                        "Int", 2, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt")
                } else
                    status := DllCall("gdiplus\GdipDrawImageRectI", "Ptr", graphics,
                        "Ptr", UA_FA_Image, "Int", 0, "Int", 0,
                        "Int", width, "Int", height, "UInt")
            } finally DllCall("gdiplus\GdipDeleteGraphics", "Ptr", graphics)
        }
        if status {
            DllCall("gdi32\SelectObject", "Ptr", memory, "Ptr", old, "Ptr")
            DllCall("gdi32\DeleteObject", "Ptr", bitmap, "Int")
            DllCall("gdi32\DeleteDC", "Ptr", memory, "Int")
            return false
        }
        UA_FA_DC := memory, UA_FA_Bitmap := bitmap, UA_FA_OldBitmap := old
        UA_FA_Width := width, UA_FA_Height := height
        UA_FA_BitmapState := cacheKey
        UA_FA_Cache()[cacheKey] := [memory, bitmap, old]
        return true
    } finally DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", screen, "Int")
}

UA_FA_Paint(hwnd, width, height, opacity) {
    global UA_FA_DC
    if !hwnd || !UA_FA_EnsureBitmap(width, height)
        return false
    rect := UA_FL_WindowRect(hwnd)
    if !IsObject(rect)
        return false
    pos := Buffer(8, 0), size := Buffer(8, 0), source := Buffer(8, 0)
    blend := Buffer(4, 0)
    NumPut("Int", rect["left"], pos, 0)
    NumPut("Int", rect["top"], pos, 4)
    NumPut("Int", width, size, 0)
    NumPut("Int", height, size, 4)
    NumPut("UChar", Max(0, Min(255, opacity)), blend, 2)
    NumPut("UChar", 1, blend, 3) ; AC_SRC_ALPHA
    return !!DllCall("user32\UpdateLayeredWindow", "Ptr", hwnd, "Ptr", 0,
        "Ptr", pos, "Ptr", size, "Ptr", UA_FA_DC, "Ptr", source,
        "UInt", 0, "Ptr", blend, "UInt", 2, "Int")
}


; Shared event states select pack-specific poses or animation sequences.
UA_FA_SetState(state, restart := false) {
    global UA_FA_State, UA_Floater_Gui, UA_Floater_ArtFallback
    global UA_FA_ReactionFrames, UA_FA_ReactionIndex
    global UA_Floater_DuckWidth, UA_Floater_DuckHeight, UA_Floater_Hovered
    if UA_FA_State = state && !restart
        return
    UA_FA_State := state
    if UA_FC_Animated() && (state = "idle" || state = "rest") {
        UA_FA_ReactionFrames := []
        UA_FA_ReactionIndex := 0
    }
    UA_FC_Play(state)
    if IsObject(UA_Floater_Gui) && !UA_Floater_ArtFallback
        UA_Floater_SetOpacity(UA_Floater_Hovered)
}

UA_FA_React(kind) {
    global UA_FA_ReactionFrames, UA_FA_ReactionIndex, UA_FA_HoldState
    SetTimer(UA_FA_GoRest, 0)
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    ; A new reaction supersedes any held pose (drag over the duck, a
    ; freshly published notification); release it before proceeding.
    SetTimer(UA_FA_HoldEnd, 0)
    UA_FA_HoldState := ""
    if UA_FM_ReducedMotion() || UA_FM_Level() = "quiet" {
        ; Quiet/reduced-motion mode should not leave the duck frozen in
        ; a receiving/attention pose after the event completes.
        UA_FA_ReactionFrames := []
        UA_FA_ReactionIndex := 0
        UA_FA_SetState("idle", true)
        return
    }
    SetTimer(UA_FA_NextReaction, 0)
    if UA_FC_Animated() {
        if !UA_FC_Current()["states"].Has(kind) {
            UA_FA_ReactionFrames := []
            UA_FA_SetState("idle", true)
            UA_FA_ScheduleRest()
            return
        }
        UA_FA_ReactionFrames := [kind]
        UA_FA_ReactionIndex := 0
        UA_FA_SetState(kind, true)
        ; A custom pack may map a reaction to a still pose. Hold it briefly
        ; and use the same completion path instead of blocking idle forever.
        if !UA_FC_Playback.TimerOn && UA_FC_Sequence(kind)["frames"].Length = 1
            && !UA_FC_Sequence(kind).Get("loop", false) {
            UA_FC_Playback.TimerOn := true
            SetTimer(UA_FC_Tick, -700)
        }
        return
    }
    switch kind {
        case "hover": UA_FA_ReactionFrames := ["tilt-left", "hover", "idle"]
        case "actions": UA_FA_ReactionFrames := ["tilt-right", "actions", "idle"]
        case "receiving": UA_FA_ReactionFrames := ["actions", "receiving", "idle"]
        case "success": UA_FA_ReactionFrames := ["hover", "success", "idle"]
        case "attention": UA_FA_ReactionFrames := ["tilt-left", "attention", "idle"]
        default: UA_FA_ReactionFrames := [kind, "idle"]
    }
    UA_FA_ReactionIndex := 0
    UA_FA_NextReaction()
}

UA_FA_NextReaction() {
    global UA_FA_ReactionFrames, UA_FA_ReactionIndex
    UA_FA_ReactionIndex++
    if UA_FA_ReactionIndex > UA_FA_ReactionFrames.Length {
        UA_FA_ReactionFrames := []
        return
    }
    state := UA_FA_ReactionFrames[UA_FA_ReactionIndex]
    UA_FA_SetState(state)
    if UA_FA_ReactionIndex < UA_FA_ReactionFrames.Length
        SetTimer(UA_FA_NextReaction, -115)
    else {
        ; The final frame must release the in-flight marker; otherwise
        ; idle micro-reactions stay suppressed indefinitely.
        UA_FA_ReactionFrames := []
        UA_FA_ReactionIndex := 0
        if !UA_Floater_Hovered
            UA_FA_ScheduleRest()
    }
}

; Show one pose and keep it while its event is still in progress. A file
; or text drag held over the duck must stay in the receiving pose until
; the drop or the drag leaves; a fresh notification keeps the pose
; briefly instead of blipping through the whole reaction in ~460 ms.
UA_FA_Hold(kind, holdMs := 0) {
    global UA_FA_HoldState
    SetTimer(UA_FA_NextReaction, 0)
    SetTimer(UA_FA_HoldEnd, 0)
    SetTimer(UA_FA_GoRest, 0)
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    UA_FA_HoldState := kind
    UA_FA_SetState(kind, true)
    if holdMs > 0
        SetTimer(UA_FA_HoldEnd, -holdMs)
}

; A hold ends only when its event completes: drop, drag leave, hold
; timeout, or a superseding reaction. The duck then returns to whatever
; pose matches the pointer position.
UA_FA_EndHold(next := "") {
    global UA_FA_HoldState
    SetTimer(UA_FA_HoldEnd, 0)
    held := UA_FA_HoldState
    UA_FA_HoldState := ""
    if held = ""
        return
    if next != "" {
        UA_FA_React(next)
        return
    }
    if !UA_ModuleEnabled("Floater")
        return
    if UA_Floater_IsMouseOverDuck()
        UA_FA_SetState("hover", true)
    else {
        UA_FA_SetState("idle", true)
        UA_FA_ScheduleRest()
    }
}

UA_FA_HoldEnd() {
    UA_FA_EndHold()
}

; Short left/right idle cycles stop at the separate two-minute rest pose.
UA_FA_ScheduleRest() {
    UA_FA_ScheduleIdle()
    SetTimer(UA_FA_GoRest, -120000)
}

UA_FA_ScheduleIdle() {
    global UA_Floater_Config, UA_FA_State, UA_FA_IdleCycle
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    if UA_FM_ReducedMotion() || UA_FM_Level() = "quiet"
        || !UA_Floater_Config.Get("idleMotion", true) || UA_FA_State = "rest"
        return
    UA_FA_IdleCycle := 0
    if UA_FC_Animated() && UA_FA_State = "idle"
        UA_FC_Play("idle")
    SetTimer(UA_FA_IdleLook, -UA_FA_IdleDelay())
}

UA_FA_IdleDelay(kind := "cycle") {
    expressive := UA_FM_Level() = "expressive"
    switch kind {
        case "loop": return expressive ? 4000 : 8000
        case "between": return expressive ? 2000 : 4000
        default: return expressive ? 10000 : 16000
    }
}

UA_FA_IdleLook() {
    global UA_FA_IdleCycle, UA_FA_State
    global UA_Floater_Config, UA_FA_ReactionFrames, UA_FA_HoldState
    if !UA_ModuleEnabled("Floater") || UA_FM_ReducedMotion() || UA_FM_Level() = "quiet"
        || !UA_Floater_Config.Get("idleMotion", true) || UA_FA_State = "rest"
        || UA_FA_HoldState != ""
        return
    if UA_Floater_IsMouseOverDuck()
        || IsObject(UA_Floater_Drag) || UA_DT_Hovering || UA_FS_AnyVisible()
        || UA_FA_ReactionFrames.Length {
        ; A temporary interaction must not permanently stop the cycle.
        SetTimer(UA_FA_IdleLook, -1000)
        return
    }
    UA_FA_IdleCycle := Mod(UA_FA_IdleCycle, 2) + 1
    if UA_FC_Current()["states"].Has("look")
        UA_FC_LookAtPointer()
    else
        UA_FA_SetState(UA_FA_IdleCycle = 1 ? "tilt-left" : "tilt-right")
    SetTimer(UA_FA_IdleReturn, -700)
}

UA_FA_IdleReturn() {
    global UA_FA_State, UA_FA_IdleCycle
    ; Do not accidentally wake or overwrite the dedicated rest state.
    if UA_FA_State != "tilt-left" && UA_FA_State != "tilt-right" && UA_FA_State != "look"
        return
    UA_FA_SetState("idle")
    ; Space the two glances apart, with a longer pause between cycles.
    SetTimer(UA_FA_IdleLook, -UA_FA_IdleDelay(UA_FA_IdleCycle = 1 ? "between" : "cycle"))
}

UA_FA_GoRest() {
    global UA_FA_HoldState
    if !UA_ModuleEnabled("Floater") || UA_Floater_IsMouseOverDuck()
        || IsObject(UA_Floater_Drag) || UA_DT_Hovering
        || UA_FS_AnyVisible() || UA_FA_HoldState != ""
        return
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    UA_FA_SetState("rest")
}

UA_FA_StopReaction() {
    global UA_FA_ReactionFrames, UA_FA_ReactionIndex, UA_FA_HoldState
    SetTimer(UA_FA_GoRest, 0)
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    SetTimer(UA_FA_NextReaction, 0)
    SetTimer(UA_FA_HoldEnd, 0)
    UA_FA_HoldState := ""
    UA_FC_Stop()
    UA_FA_ReactionFrames := []
    UA_FA_ReactionIndex := 0
    UA_FA_SetState("idle")
    UA_FC_Stop()
}

; Switch artwork without restarting the app or touching provider/bubble data.
UA_FA_ReloadCharacter() {
    global UA_FA_Image, UA_FA_State, UA_Floater_ArtFallback, UA_Floater_Gui
    global UA_Floater_Config
    Critical
    UA_FA_StopReaction()
    UA_FC_Stop()
    UA_FA_ReleaseBitmap()
    if UA_FA_Image
        DllCall("gdiplus\GdipDisposeImage", "Ptr", UA_FA_Image, "UInt")
    UA_FA_Image := 0
    UA_FA_State := "idle"
    UA_Floater_ArtFallback := !UA_FA_Init()
    if IsObject(UA_Floater_Gui) {
        try UA_Floater_Gui["DuckArt"].Visible := UA_Floater_ArtFallback
        if UA_Floater_ArtFallback {
            UA_Floater_Gui.BackColor := "FF00FF"
            try UA_Floater_Gui["DuckArt"].Value := UA_Floater_AssetPath()
            catch
                UA_Floater_Gui.AddPicture("vDuckArt x0 y0", UA_Floater_AssetPath())
        } else {
            ; Clear any previous color-key layering before per-pixel alpha.
            UA_Floater_Gui.Opt("-E0x80000")
            UA_Floater_Gui.Opt("+E0x80000")
        }
    }
    UA_Floater_ApplySize(UA_Floater_Config.Get("duckWidth", 76))
    UA_FA_ScheduleRest()
}

UA_FA_Shutdown(*) {
    global UA_FA_Token, UA_FA_Image, UA_FA_HoldState
    Critical
    SetTimer(UA_FA_NextReaction, 0)
    SetTimer(UA_FA_GoRest, 0)
    SetTimer(UA_FA_IdleLook, 0)
    SetTimer(UA_FA_IdleReturn, 0)
    SetTimer(UA_FA_HoldEnd, 0)
    UA_FA_HoldState := ""
    UA_FC_Stop()
    UA_FA_ReleaseBitmap()
    if UA_FA_Image
        DllCall("gdiplus\GdipDisposeImage", "Ptr", UA_FA_Image, "UInt")
    UA_FA_Image := 0
    if UA_FA_Token
        DllCall("gdiplus\GdiplusShutdown", "Ptr", UA_FA_Token)
    UA_FA_Token := 0
}
