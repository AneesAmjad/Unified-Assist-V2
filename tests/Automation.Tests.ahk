#Requires AutoHotkey v2.0
#SingleInstance Off
; Pure validation tests; no input hooks, task registration or live startup.
AutomationTests_Run()

AutomationTests_Run() {
    target := Map("exe", "C:\Example\app.exe", "class", "Example", "title", "Document", "width", 640, "height", 480)
    same := target.Clone()
    AutomationCheck(UA_Auto_Matches(target, same), "identical target accepted")
    same["title"] := "Other"
    AutomationCheck(!UA_Auto_Matches(target, same), "strict title mismatch rejected")
    AutomationCheck(UA_Auto_Matches(target, same, false), "title-only difference can be explicitly confirmed")
    same["width"] := 800
    AutomationCheck(!UA_Auto_Matches(target, same, false), "geometry mismatch rejected")
    AutomationCheck(UA_Auto_RecordingScope(Map("target", target)) = "window", "legacy recording stays single-window")
    desktop := Map("scope", "desktop", "x", -1920, "y", 0, "width", 3840, "height", 1080)
    AutomationCheck(UA_Auto_RecordingScope(Map("target", desktop)) = "desktop", "desktop recording recognized")
    changed := desktop.Clone()
    AutomationCheck(UA_Auto_DesktopMatches(desktop, changed), "identical desktop geometry accepted")
    changed["x"] := 0
    AutomationCheck(!UA_Auto_DesktopMatches(desktop, changed), "changed desktop origin rejected")
    shellPath := A_WinDir "\System32\cmd.exe"
    if FileExist(shellPath) {
        step := UA_Auto_CommandStep(shellPath, "/c exit 0", A_WinDir)
        AutomationCheck(step["type"] = "command" && step["target"] = shellPath, "shared command shape")
    }
    moduleStep := UA_Auto_ModuleStep("archive_create", "C:\Example\Source", "C:\Example\Output.rar")
    AutomationCheck(moduleStep["type"] = "module", "native step schema")
    for pair in [["C:\Example\Source", "C:\Example\Source\out.rar"], ["C:\Example\*", "C:\Example\out.rar"], ["C:\", "C:\Example\out.rar"]] {
        rejected := false
        try UA_Auto_ModuleStep("archive_create", pair[1], pair[2])
        catch
            rejected := true
        AutomationCheck(rejected, "unsafe archive path rejected")
    }
    rule := UA_Auto_EventRule("launch", "Notepad.EXE", 30)
    AutomationCheck(rule["target"] = "notepad.exe", "application trigger normalized")
    state := Map("ready", false, "known", Map(), "pending", Map())
    old := Map("a", Map("signature", "1"))
    fresh := Map("a", Map("signature", "2"))
    AutomationCheck(!UA_Auto_EventStable(state, old.Clone()), "initial baseline silent")
    AutomationCheck(!UA_Auto_EventStable(state, fresh.Clone()), "first changed observation silent")
    AutomationCheck(UA_Auto_EventStable(state, fresh.Clone()), "stable second observation triggers")
    AutomationCheck(!UA_Auto_EventStable(state, fresh.Clone()), "same change not repeated")
    AutomationCheck(!UA_Auto_EventStable(state, Map()), "delete does not trigger")
    ; Shared codec preserves old six-field recordings and complete chords.
    data := [[15,"k",17,29,1,0],[10,"k",67,46,1,0],[2,"k",67,46,0,0],[4,"k",17,29,0,0],
        [30,"b",10,20,1,1],[5,"m",40,50,0,0],[7,"b",40,50,1,0],[10,"k",65,30,1,0]]
    balanced := UA_AR_Balance(data)
    AutomationCheck(balanced.Length = 7, "unmatched trailing press removed")
    parsed := UA_AR_Parse(UA_AR_Serialize(balanced),640,480)
    groups := UA_AR_Groups(parsed)
    AutomationCheck(groups.Length = 2 && groups[1].Length = 4 && groups[2].Length = 3, "chord and drag boundaries")
    groups.RemoveAt(1)
    flattened := UA_AR_Flatten(groups)
    AutomationCheck(flattened.Length = 3 && flattened[1][1] = 0, "remove group preserves drag")
    anchorText := "notepad.exe|Root|Button|123|5000|5000"
    encoded := UA_ANT_Encode(anchorText)
    AutomationCheck(UA_ANT_Decode(encoded) = anchorText, "native anchor round-trip")
    anchored := [[0,"b",10,20,1,1,encoded],[5,"b",10,20,1,0]]
    AutomationCheck(UA_AR_Parse(UA_AR_Serialize(anchored),640,480)[1][7] = encoded, "optional anchor survives codec")
    AutomationCheck(!UA_AT_Overlap([0,0,10,10],[10,0,20,10]), "adjacent rectangles do not overlap")
    AutomationCheck(UA_AT_Overlap([0,0,10,10],[9,9,20,20]), "overlapping rectangles detected")
    tagged := [[0,"k",65,30,1,0,"","notepad.exe"],[10,"k",65,30,0,0,"","notepad.exe"],
        [20,"b",10,20,1,1,"","explorer.exe"],[10,"b",10,20,1,0,"","explorer.exe"]]
    taggedParsed := UA_AR_Parse(UA_AR_Serialize(tagged),640,480)
    AutomationCheck(taggedParsed[1][7] = "" && taggedParsed[1][8] = "notepad.exe", "empty anchor and app tag round-trip")
    taggedGroups := UA_AR_Groups(taggedParsed)
    filtered := UA_AR_FilterGroups(taggedGroups,UA_AR_ExcludeMap("Notepad.EXE"),UA_AR_AllowedAll())
    AutomationCheck(filtered.Length = 1 && filtered[1][1][2] = "b", "app exclusion removes complete key gesture")
    allowed := UA_AR_AllowedAll(), allowed["click"] := false
    AutomationCheck(UA_AR_FilterGroups(taggedGroups,Map(),allowed).Length = 1, "interaction filter removes complete click")
    AutomationCheck(UA_AR_App(parsed[1]) = "?", "legacy event application unknown")
    timingGroups := UA_AR_Groups([[0,"b",10,20,1,1,"","notepad.exe"],[50,"b",10,20,1,0,"","notepad.exe"],
        [5000,"b",300,200,1,1,"","notepad.exe"],[70,"b",300,200,1,0,"","notepad.exe"],
        [4000,"b",300,200,1,1,"","notepad.exe"],[40,"b",300,200,1,0,"","notepad.exe"],
        [6000,"b",400,200,1,1,"","explorer.exe"],[50,"b",400,200,1,0,"","explorer.exe"]])
    smartResult := UA_AR_Optimize(timingGroups,"smart")
    fastResult := UA_AR_Optimize(timingGroups,"fast")
    AutomationCheck(smartResult["groups"][2][1][1] = 750 && fastResult["groups"][2][1][1] = 300, "pointer travel compressed")
    AutomationCheck(smartResult["changed"] = 1 && smartResult["originalMs"] - smartResult["optimizedMs"] = 4250, "timing summary correct")
    AutomationCheck(timingGroups[2][1][1] = 5000, "original timing untouched")
    AutomationCheck(fastResult["groups"][2][2][1] = 70, "click hold preserved")
    AutomationCheck(fastResult["groups"][3][1][1] = 4000, "nearby click interval preserved")
    AutomationCheck(fastResult["groups"][4][1][1] = 6000, "application transition preserved")
    legacyGroups := UA_AR_Groups([[0,"b",10,20,1,1],[50,"b",10,20,1,0],[5000,"b",300,200,1,1],[50,"b",300,200,1,0]])
    AutomationCheck(UA_AR_Optimize(legacyGroups,"smart")["changed"] = 0, "smart preserves unknown application timing")
    AutomationCheck(UA_AR_Optimize(legacyGroups,"fast")["changed"] = 1, "fast supports legacy separated clicks")
    AutomationCheck(UA_AR_Optimize(timingGroups,"original")["changed"] = 0, "original mode leaves timing unchanged")
    AutomationCheck(UA_AR_Optimize(UA_AR_Groups(parsed),"fast")["changed"] = 0, "chord and drag timing preserved")
    for name in ["..\escape", "CON", "NUL", "a/b", "a:b", " name"] {
        rejected := false
        try UA_Auto_NamePath(name)
        catch
            rejected := true
        AutomationCheck(rejected, "invalid saved name rejected: " name)
    }
    ExitApp(0)
}
AutomationCheck(value, message) {
    if !value
        throw Error(message)
}
#Include ..\Unified-Assist-v2.ahk
