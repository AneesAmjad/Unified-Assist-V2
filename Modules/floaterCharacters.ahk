; Character packs are declarative JSON plus PNG assets. No character-specific
; code is needed in the renderer, event handlers or Appearance dialog.
UA_FC_Root() {
    SplitPath(A_LineFile, , &moduleDir)
    return moduleDir "\Assets\FloaterCharacters"
}

UA_FC_Registry(refresh := false) {
    static packs := Map()
    if packs.Count && !refresh
        return packs
    packs := Map()
    Loop Files, UA_FC_Root() "\*.json", "F" {
        try {
            pack := Json.parse(FileRead(A_LoopFileFullPath, "UTF-8"), false, true)
            UA_FC_Validate(pack)
            pack["atlasPath"] := UA_FC_Asset(pack["atlas"])
            pack["fallbackPath"] := UA_FC_Asset(pack["fallback"])
            if !FileExist(pack["atlasPath"]) || !FileExist(pack["fallbackPath"])
                throw ValueError("Character artwork is missing: " pack["id"])
            if packs.Has(pack["id"])
                throw ValueError("Duplicate character id: " pack["id"])
            packs[pack["id"]] := pack
        } catch as err
            UA_Diag_Record("Floater characters", "Read " A_LoopFileName, err)
    }
    if !packs.Has("duck")
        throw ValueError("The default Duck character pack is missing or invalid.")
    return packs
}

UA_FC_Asset(relativePath) {
    if Type(relativePath) != "String" || relativePath = ""
        throw ValueError("Character artwork must have a relative path.")
    full := Buffer(65536, 0)
    if !DllCall("GetFullPathNameW", "WStr", UA_FC_Root() "\" relativePath,
        "UInt", 32768, "Ptr", full, "Ptr", 0, "UInt")
        throw ValueError("Invalid character artwork path.")
    path := StrGet(full, "UTF-16")
    SplitPath(UA_FC_Root(), , &assetsRoot)
    if SubStr(StrLower(path), 1, StrLen(assetsRoot) + 1) != StrLower(assetsRoot "\")
        throw ValueError("Character artwork must stay inside the Assets folder.")
    return path
}

UA_FC_Validate(pack) {
    if !(pack is Map) || pack.Get("version", 0) != 1
        throw ValueError("Unsupported character pack version.")
    for key in ["id", "name", "atlas", "fallback"]
        if Type(pack.Get(key, 0)) != "String" || pack[key] = ""
            throw ValueError("Missing character " key)
    if !RegExMatch(pack["id"], "^[a-z][a-z0-9-]*$")
        throw ValueError("Character id must use lowercase letters, numbers and hyphens.")
    for key in ["cellWidth", "cellHeight", "columns", "rows", "windowWidth", "windowHeight"]
        if !IsInteger(pack.Get(key, 0)) || pack[key] < 1 || pack[key] > 4096
            throw ValueError("Invalid character " key)
    if pack["columns"] * pack["rows"] > 4096
        throw ValueError("Character atlases are limited to 4096 cells.")
    if !(pack.Get("animated", false) == true || pack.Get("animated", false) == false)
        throw ValueError("Invalid animated flag.")
    states := pack.Get("states", 0)
    if !(states is Map) || !states.Has("idle") || !states.Has("rest")
        throw ValueError("Characters require idle and rest states.")
    for state, sequence in states {
        if !(sequence is Map) || !(sequence.Get("frames", 0) is Array) || !sequence["frames"].Length
            throw ValueError("Invalid frame sequence: " state)
        for frame in sequence["frames"]
            if !IsInteger(frame) || frame < 0 || frame >= pack["columns"] * pack["rows"]
                throw ValueError("Frame outside atlas: " state)
        fps := sequence.Get("fps", 0)
        if !IsInteger(fps) || fps < 0 || fps > 30
            throw ValueError("Character frame rate must be 0–30.")
        if !(sequence.Get("loop", false) == true || sequence.Get("loop", false) == false)
            throw ValueError("Invalid loop flag: " state)
    }
}

UA_FC_Current() {
    global UA_Floater_Config
    packs := UA_FC_Registry()
    return packs.Get(UA_Floater_Config.Get("character", "duck"), packs["duck"])
}

UA_FC_Animated() => UA_FC_Current().Get("animated", false)

UA_FC_Sequence(state) {
    states := UA_FC_Current()["states"]
    return states.Get(state, states["idle"])
}

; Runtime state is separate from pack definitions and from GDI resources.
class UA_FC_Playback {
    static Frame := 0
    static Index := 1
    static Sequence := 0
    static TimerOn := false
}

UA_FC_Stop() {
    SetTimer(UA_FC_Tick, 0)
    UA_FC_Playback.TimerOn := false
}

UA_FC_CanAnimate(state) {
    global UA_Floater_Config
    if UA_FM_ReducedMotion() || UA_FM_Level() = "quiet"
        return false
    return !InStr("|idle|rest|tilt-left|tilt-right|look|", "|" state "|")
        || UA_Floater_Config.Get("idleMotion", true)
}

UA_FC_Play(state) {
    UA_FC_Stop()
    sequence := UA_FC_Sequence(state)
    UA_FC_Playback.Sequence := sequence
    UA_FC_Playback.Index := 1
    UA_FC_Playback.Frame := sequence["frames"][1]
    if sequence["frames"].Length > 1 && sequence.Get("fps", 0) > 0 && UA_FC_CanAnimate(state) {
        UA_FC_Playback.TimerOn := true
        SetTimer(UA_FC_Tick, -UA_FC_FrameDelay(sequence, state, 1))
    }
}

UA_FC_Tick() {
    global UA_FA_State, UA_FA_ReactionFrames, UA_FA_ReactionIndex, UA_Floater_Hovered
    global UA_Floater_Gui, UA_FA_HoldState
    Critical
    UA_FC_Playback.TimerOn := false
    if !UA_ModuleEnabled("Floater") || !IsObject(UA_Floater_Gui)
        || !DllCall("IsWindowVisible", "Ptr", UA_Floater_Gui.Hwnd) || !UA_FC_CanAnimate(UA_FA_State)
        return
    sequence := UA_FC_Playback.Sequence
    next := UA_FC_Playback.Index + 1
    if next > sequence["frames"].Length {
        if sequence.Get("loop", false)
            next := 1
        else {
            ; A held pose (drag over the duck, fresh notification) must
            ; not snap back to idle at sequence end; freeze on it until
            ; the hold ends.
            if UA_FA_HoldState != ""
                return
            UA_FA_ReactionFrames := []
            UA_FA_ReactionIndex := 0
            UA_FA_SetState("idle", true)
            if !UA_Floater_Hovered
                UA_FA_ScheduleRest()
            return
        }
    }
    UA_FC_Playback.Index := next
    UA_FC_Playback.Frame := sequence["frames"][next]
    UA_Floater_SetOpacity(UA_Floater_Hovered)
    UA_FC_Playback.TimerOn := true
    SetTimer(UA_FC_Tick, -UA_FC_FrameDelay(sequence, UA_FA_State, next))
}

UA_FC_FrameDelay(sequence, state, index) {
    ; Hold the neutral first frame between idle loops; keep each burst fluid.
    delay := Round(1000 / sequence["fps"])
    if state = "idle" && index = 1 && sequence.Get("loop", false)
        delay += UA_FA_IdleDelay("loop")
    return delay
}

; Gaze frames are ordered clockwise from up. No mouse polling loop is
; required: idle micro-reactions sample the pointer only when they run.
UA_FC_DirectionIndex(dx, dy, count := 16) {
    if dx = 0 && dy = 0
        return 0
    angle := DllCall("msvcrt\atan2", "Double", dx, "Double", -dy, "CDecl Double")
    return Mod(Round(angle * count / (2 * 3.141592653589793)) + count, count)
}

UA_FC_LookAtPointer() {
    global UA_Floater_Gui, UA_Floater_Hovered
    sequence := UA_FC_Sequence("look")
    rect := UA_FL_WindowRect(UA_Floater_Gui.Hwnd)
    MouseGetPos(&mx, &my)
    UA_FA_SetState("look", true)
    index := UA_FC_DirectionIndex(mx - (rect["left"] + rect["right"]) / 2,
        my - (rect["top"] + rect["bottom"]) / 2, sequence["frames"].Length)
    UA_FC_Playback.Frame := sequence["frames"][index + 1]
    UA_Floater_SetOpacity(UA_Floater_Hovered)
}
