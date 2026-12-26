#Requires AutoHotkey v2.0
#Warn All, StdOut
#SingleInstance Off
#Include ..\Modules\pictureInPicture.ahk

global UA_PiP_TestEnabled := true

; Production loads these from Radify/theme; this isolated test never invokes them.
class Json {
    static stringify(*) => ""
    static parse(*) {
        throw Error("Unexpected JSON parse in isolated PiP test")
    }
}
class Theme {
    static Get(*) => ""
    static ApplyWindow(*) => 0
    static ApplyControls(*) => 0
}

UA_ModuleEnabled(*) {
    global UA_PiP_TestEnabled
    return UA_PiP_TestEnabled
}

UA_Diag_Record(*) => 0
UA_GetConfigPath(name) => A_Temp "\UA-PictureInPicture-test-" A_TickCount "\" name
UA_Config_Write(path, value) => 0

UA_PiP_TestAssert(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description "`n", "*")
}

try {
    CheckOptions()
    CheckGeometry()
    CheckHoverAndToggle()
    FileAppend("Picture in Picture checks passed.`n", "*")
    ExitApp(0)
} catch as failure {
    FileAppend(failure.Message " (line " failure.Line ")`n", "**")
    ExitApp(1)
}

CheckOptions() {
    UA_PiP_TestAssert(UA_PiP_IsPiPTitle("Picture in Picture")
        && UA_PiP_IsPiPTitle("Video - Picture-in-Picture")
        && !UA_PiP_IsPiPTitle("Regular video window"),
        "PiP titles match both space and hyphen forms")
    UA_PiP_TestAssert(UA_PiP_ExeInList("Chrome.EXE", "chrome.exe; vivaldi.exe")
        && !UA_PiP_ExeInList("", "chrome.exe") && !UA_PiP_ExeInList("notepad.exe", "chrome.exe"),
        "Process names match configured browsers case-insensitively")
    UA_PiP_TestAssert(UA_PiP_NormalizeExes(" chrome.exe, chrome.exe; msedge.exe ", "Browsers") = "chrome.exe; msedge.exe",
        "Executable lists are deduplicated and normalized")
    rejected := false
    try UA_PiP_NormalizeExes("chrome", "Browsers")
    catch
        rejected := true
    UA_PiP_TestAssert(rejected, "Executable entries must include the .exe suffix")
    cfg := UA_PiP_ValidateConfig(Map("browsers", "chrome.exe; vivaldi.exe",
        "autoResize", "false", "largePercent", "40", "smallPercent", 20,
        "margin", "8", "largeApps", "Code.exe"))
    UA_PiP_TestAssert(cfg["browsers"] = "chrome.exe; vivaldi.exe" && cfg["autoResize"] = false
        && cfg["largePercent"] = 40 && cfg["smallPercent"] = 20
        && cfg["margin"] = 8 && cfg["largeApps"] = "Code.exe",
        "Options accept strings and booleans and emit normalized values")
    rejected := false
    try UA_PiP_ValidateConfig(Map("largePercent", 10, "smallPercent", 30))
    catch
        rejected := true
    UA_PiP_TestAssert(rejected, "Large size must not be smaller than small size")
    rejected := false
    try UA_PiP_ValidateConfig(Map("margin", 500))
    catch
        rejected := true
    UA_PiP_TestAssert(rejected, "Out-of-range margins are rejected")
}

CheckGeometry() {
    small := UA_PiP_ComputeRect(0, 0, 1920, 1080, 18, 16)
    UA_PiP_TestAssert(small["w"] = 346 && small["h"] = 195
        && small["x"] = 1558 && small["y"] = 869,
        "Small 9:16 PiP geometry uses the bottom-right work-area corner")
    large := UA_PiP_ComputeRect(0, 0, 1920, 1080, 36, 16)
    UA_PiP_TestAssert(large["w"] = 691 && large["h"] = 389
        && large["x"] = 1213 && large["y"] = 675,
        "Large 9:16 PiP geometry preserves the configured margin")
    negative := UA_PiP_ComputeRect(-1920, 0, 0, 1080, 18, 16)
    UA_PiP_TestAssert(negative["x"] = -362 && negative["y"] = 869,
        "PiP geometry works on negative-coordinate monitors")
    clamped := UA_PiP_ComputeRect(0, 0, 320, 240, 80, 16)
    UA_PiP_TestAssert(clamped["w"] <= 288 && clamped["h"] <= 208
        && clamped["w"] >= 1 && clamped["h"] >= 1
        && clamped["x"] >= 0 && clamped["y"] >= 0,
        "Oversized PiP requests are clamped inside the work area")
}

CheckHoverAndToggle() {
    global UA_PiP_TestEnabled
    SplitPath(A_AhkPath, &ahkExe)
    UA_PiP_State.Loaded := true
    UA_PiP_State.Config := UA_PiP_ValidateConfig(Map(
        "browsers", ahkExe,
        "largeApps", "",
        "autoResize", true,
        "largePercent", 36,
        "smallPercent", 18,
        "margin", 16
    ))
    fixture := Gui(, "Picture in Picture")
    other := Gui(, "Regular application window")
    mouseX := 0, mouseY := 0
    previousCoordMode := A_CoordModeMouse
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    try {
        fixture.Show("w320 h240 x140 y140")
        other.Show("w240 h180 x520 y160")
        Sleep(120)
        WinGetPos(&origX, &origY, &origW, &origH, "ahk_id " fixture.Hwnd)
        otherHwnd := other.Hwnd
        fixtureHwnd := fixture.Hwnd
        UA_PiP_TestAssert(UA_PiP_IsPiP(fixtureHwnd), "Title and process matching recognizes a PiP window")
        UA_PiP_TestAssert(!UA_PiP_IsPiP(otherHwnd), "Regular windows are not treated as PiP")
        MouseMove(origX + origW // 2, origY + origH // 2, 0)
        Sleep(80)
        UA_PiP_TestAssert(UA_PiP_TargetAtCursor() = fixtureHwnd && UA_PiP_ScopeActive(),
            "The PiP shortcut scope activates only while hovering a PiP window")
        work := UA_PiP_WorkAreaAt(origX + origW // 2, origY + origH // 2)
        UA_PiP_TestAssert(UA_PiP_ToggleFromHover(), "Hover toggle expands the PiP window")
        WinGetPos(&fullX, &fullY, &fullW, &fullH, "ahk_id " fixtureHwnd)
        UA_PiP_TestAssert(fullX = work["left"] && fullY = work["top"]
            && fullW = work["right"] - work["left"] && fullH = work["bottom"] - work["top"]
            && (WinGetExStyle("ahk_id " fixtureHwnd) & 0x8),
            "Expanded PiP fills the work area and is always on top")
        UA_PiP_Sync()
        WinGetPos(&syncX, &syncY, &syncW, &syncH, "ahk_id " fixtureHwnd)
        UA_PiP_TestAssert(syncX = fullX && syncY = fullY && syncW = fullW && syncH = fullH,
            "The resize timer leaves an expanded PiP untouched")
        UA_PiP_TestAssert(UA_PiP_ToggleFromHover(), "A second hover toggle restores the PiP window")
        WinGetPos(&restoredX, &restoredY, &restoredW, &restoredH, "ahk_id " fixtureHwnd)
        UA_PiP_TestAssert(restoredX = origX && restoredY = origY
            && restoredW = origW && restoredH = origH
            && !(WinGetExStyle("ahk_id " fixtureHwnd) & 0x8),
            "Restored PiP returns to its saved rectangle and window state")
        UA_PiP_TestAssert(UA_PiP_ToggleWindow(fixtureHwnd), "Direct toggle expands the PiP window")
        UA_PiP_Disable()
        WinGetPos(&disabledX, &disabledY, &disabledW, &disabledH, "ahk_id " fixtureHwnd)
        UA_PiP_TestAssert(disabledX = origX && disabledY = origY
            && disabledW = origW && disabledH = origH,
            "Disabling the module restores expanded PiP windows")
        UA_PiP_TestEnabled := false
        UA_PiP_TestAssert(!UA_PiP_ScopeActive() && !UA_PiP_ToggleWindow(fixtureHwnd),
            "A disabled module never activates or toggles PiP windows")
        UA_PiP_TestEnabled := true
        MouseMove(10, 10, 0)
        Sleep(60)
        UA_PiP_TestAssert(!UA_PiP_ScopeActive() && !UA_PiP_ToggleFromHover(),
            "Moving off the PiP window leaves the scope inactive")
    } finally {
        MouseMove(mouseX, mouseY, 0)
        CoordMode("Mouse", previousCoordMode)
        UA_PiP_State.Saved.Clear()
        try fixture.Destroy()
        try other.Destroy()
        UA_PiP_State.Loaded := false
        UA_PiP_State.Config := Map()
    }
}
