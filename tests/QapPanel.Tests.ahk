#Requires AutoHotkey v2.0
#Warn All, StdOut
#SingleInstance Off
#ErrorStdOut
#Include ..\Lib\Radify\Radify.ahk
#Include ..\Modules\actionEngine.ahk
#Include ..\Modules\qapPanel.ahk

; QAP context panel logic is tested in isolation: real context rule matching
; from actionEngine, stubbed QAP/provider/item integrations. GUI rendering,
; dragging and native submenu popups are validated manually on Windows.

global TestBase := A_Temp "\UA-QapPanel-" DllCall("GetCurrentProcessId")
global TestDiag := []
global UA_QAP_PanelCfgFile := TestBase "\QAPPanel.json"

UA_GetConfigPath(name) => TestBase "\" name
UA_Config_Write(path, value) {
    SplitPath(path, , &directory)
    if !DirExist(directory)
        DirCreate(directory)
    temp := path ".tmp"
    try {
        FileAppend(Json.stringify(value), temp, "UTF-8")
        FileMove(temp, path, true)
    } finally {
        if FileExist(temp)
            FileDelete(temp)
    }
}
UA_Diag_Record(module, action, errorInfo, *) {
    global TestDiag
    TestDiag.Push(Map("module", module, "action", action,
        "message", IsObject(errorInfo) ? errorInfo.Message : String(errorInfo)))
}
UA_ModuleEnabled(name) => true
UA_Item_Reason(item, context) => item.Get("reason", "")
UA_QAP_GetProviderItems(item, context) {
    result := item.Get("entries", [])
    if item.Get("label", "") != "" && result.Length
        return [Map("type", "submenu", "label", item["label"], "items", result)]
    return result
}
UA_QAP_MenuById(config, id) {
    if id = ""
        return Map("id", "", "label", "Default", "items", config.Get("items", []))
    for named in config.Get("menus", [])
        if named["id"] = id
            return named
    return 0
}

TestAssert(condition, description) {
    if !condition
        throw Error(description)
    FileAppend("PASS " description Chr(10), "*")
}

ExpectInvalid(cfg, description) {
    rejected := false
    try UA_QAP_PanelValidateCfg(cfg)
    catch
        rejected := true
    TestAssert(rejected, description)
}

Leaf(label, extra := 0) {
    item := Map("type", "ua_action", "label", label, "action", "act_" StrLower(StrReplace(label, " ", "_")))
    if IsObject(extra)
        for key, value in extra
            item[key] := value
    return item
}

CleanupTest() {
    if DirExist(TestBase)
        DirDelete(TestBase, true)
}

try {
    DirCreate(TestBase)
    ctx := Map("uaContext", "global", "exe", "code.exe", "class", "", "title", "",
        "invocation", "panel", "selectionCount", 0, "folder", "")

    ; -------------------------------------------------------------------
    ; Configuration defaults and validation
    defaults := UA_QAP_PanelDefaultCfg()
    TestAssert(defaults["version"] = 1 && defaults["visible"] = false && defaults["mode"] = "buttons"
        && defaults["menuId"] = "" && defaults["maxRows"] = 12 && defaults["x"] = -1,
        "Panel defaults are invisible, grid mode, Default menu")
    UA_QAP_PanelValidateCfg(defaults)
    TestAssert(true, "Default configuration validates")
    badMode := UA_QAP_PanelDefaultCfg(), badMode["mode"] := "tiles"
    ExpectInvalid(badMode, "Unknown layout mode is rejected")
    badMenu := UA_QAP_PanelDefaultCfg(), badMenu["menuId"] := "Not A Menu Id"
    ExpectInvalid(badMenu, "menuId must match the named-menu id pattern")
    badRows := UA_QAP_PanelDefaultCfg(), badRows["maxRows"] := 2
    ExpectInvalid(badRows, "maxRows below 3 is rejected")
    badRows2 := UA_QAP_PanelDefaultCfg(), badRows2["maxRows"] := 41
    ExpectInvalid(badRows2, "maxRows above 40 is rejected")
    badPos := UA_QAP_PanelDefaultCfg(), badPos["x"] := "left"
    ExpectInvalid(badPos, "Non-integer position is rejected")
    badVersion := UA_QAP_PanelDefaultCfg(), badVersion["version"] := 2
    ExpectInvalid(badVersion, "Unsupported configuration version is rejected")

    ; -------------------------------------------------------------------
    ; Configuration load: missing, partial, corrupt
    UA_QAP_PanelLoadCfg()
    TestAssert(UA_QAP_PanelCfg["mode"] = "buttons" && UA_QAP_PanelCfg["maxRows"] = 12,
        "Missing settings file falls back to defaults")
    UA_Config_Write(UA_QAP_PanelCfgFile, Map("version", 1, "mode", "list", "menuId", "panel-menu"))
    UA_QAP_PanelLoadCfg()
    TestAssert(UA_QAP_PanelCfg["mode"] = "list" && UA_QAP_PanelCfg["menuId"] = "panel-menu"
        && UA_QAP_PanelCfg["maxRows"] = 12,
        "Partial settings merge over defaults")
    FileDelete(UA_QAP_PanelCfgFile)
    FileAppend("{not valid json", UA_QAP_PanelCfgFile, "UTF-8")
    diagBefore := TestDiag.Length
    UA_QAP_PanelLoadCfg()
    TestAssert(UA_QAP_PanelCfg["mode"] = "buttons" && TestDiag.Length > diagBefore,
        "Corrupt settings fall back to defaults with a diagnostics entry")
    FileDelete(UA_QAP_PanelCfgFile)

    ; -------------------------------------------------------------------
    ; Menu resolution with deleted-menu fallback
    config := Map("items", [Leaf("Root")],
        "menus", [Map("id", "panel-menu", "label", "Panel", "items", [Leaf("Named")])])
    TestAssert(UA_QAP_PanelResolveMenu(config, "")["label"] = "Default"
        && UA_QAP_PanelResolveMenu(config, "panel-menu")["label"] = "Panel"
        && UA_QAP_PanelResolveMenu(config, "deleted-menu")["label"] = "Default",
        "Menu resolution falls back to Default for missing named menus")

    ; -------------------------------------------------------------------
    ; Collection: leaves, rules, disabled entries
    items := [Leaf("Visible"), Leaf("Hidden", Map("enabled", false)), Map("type", "separator"),
        Leaf("Code Only", Map("when", Map("exe", "code.exe"))),
        Leaf("Firefox Only", Map("when", Map("exe", "firefox.exe"))),
        Leaf("Explorer Only", Map("when", Map("context", "explorer")))]
    rows := UA_QAP_PanelCollect(items, ctx)
    TestAssert(rows.Length = 2 && rows[1]["label"] = "Visible" && rows[2]["label"] = "Code Only",
        "Collection keeps matching items and drops disabled, separator and context-mismatched entries")
    TestAssert(rows[1]["kind"] = "item" && rows[1]["reason"] = "",
        "Executable rows carry the item and its availability reason")
    blocked := UA_QAP_PanelCollect([Leaf("Blocked", Map("reason", "Module is disabled."))], ctx)
    TestAssert(blocked[1]["reason"] = "Module is disabled.",
        "Availability reasons pass through to rows")

    ; -------------------------------------------------------------------
    ; Hybrid submenu rule
    small := Map("type", "submenu", "label", "Small", "items", [Leaf("A"), Leaf("B"), Leaf("C")])
    rows := UA_QAP_PanelCollect([small], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "group" && rows[1]["rows"].Length = 3,
        "Small flat submenus inline as groups")
    bigItems := []
    loop 7
        bigItems.Push(Leaf("Item " A_Index))
    rows := UA_QAP_PanelCollect([Map("type", "submenu", "label", "Big", "items", bigItems)], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "submenu",
        "Flat submenus beyond six items stay a single submenu button")
    nested := Map("type", "submenu", "label", "Nested",
        "items", [Leaf("A"), Map("type", "submenu", "label", "Inner", "items", [Leaf("B")])])
    rows := UA_QAP_PanelCollect([nested], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "submenu",
        "Nested submenus stay a single submenu button")
    withProvider := Map("type", "submenu", "label", "HasProvider",
        "items", [Leaf("A"), Map("type", "provider", "provider", "recent_files")])
    rows := UA_QAP_PanelCollect([withProvider], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "submenu",
        "Submenus containing providers stay a single submenu button")
    rows := UA_QAP_PanelCollect([Map("type", "submenu", "label", "Empty", "items", [])], ctx)
    TestAssert(rows.Length = 0, "Empty submenus are omitted")
    filteredChildren := Map("type", "submenu", "label", "Filtered",
        "items", [Leaf("A", Map("when", Map("exe", "firefox.exe"))), Leaf("B", Map("enabled", false))])
    rows := UA_QAP_PanelCollect([filteredChildren], ctx)
    TestAssert(rows.Length = 0, "Submenus whose children are all unavailable are omitted")
    partial := Map("type", "submenu", "label", "Partial",
        "items", [Leaf("A"), Leaf("B", Map("when", Map("exe", "firefox.exe"))), Leaf("C")])
    rows := UA_QAP_PanelCollect([partial], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "group" && rows[1]["rows"].Length = 2,
        "Group children honor context rules individually")

    ; -------------------------------------------------------------------
    ; Providers expand through the QAP provider path
    unlabeled := Map("type", "provider", "provider", "recent_files", "entries", [Leaf("File 1"), Leaf("File 2")])
    rows := UA_QAP_PanelCollect([unlabeled], ctx)
    TestAssert(rows.Length = 2 && rows[1]["label"] = "File 1" && rows[2]["label"] = "File 2",
        "Unlabeled providers splice results into the panel")
    labeled := Map("type", "provider", "label", "Places", "provider", "favorite_folders",
        "entries", [Leaf("Desktop"), Leaf("Documents")])
    rows := UA_QAP_PanelCollect([labeled], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "group" && rows[1]["label"] = "Places",
        "Small labeled providers become groups")
    manyEntries := []
    loop 8
        manyEntries.Push(Leaf("Entry " A_Index))
    bigProvider := Map("type", "provider", "label", "Many", "provider", "recent_files", "entries", manyEntries)
    rows := UA_QAP_PanelCollect([bigProvider], ctx)
    TestAssert(rows.Length = 1 && rows[1]["kind"] = "submenu",
        "Large labeled providers stay a single submenu button")
    gatedProvider := Map("type", "provider", "provider", "recent_files",
        "when", Map("exe", "firefox.exe"), "entries", [Leaf("File 1")])
    rows := UA_QAP_PanelCollect([gatedProvider], ctx)
    TestAssert(rows.Length = 0, "Providers honor their own when rules")

    ; -------------------------------------------------------------------
    ; Row cap and overflow
    five := [Leaf("1"), Leaf("2"), Leaf("3"), Leaf("4"), Leaf("5")]
    rows := UA_QAP_PanelCollect(five, ctx, 3)
    TestAssert(rows.Length = 4 && rows[4]["kind"] = "more" && rows[3]["label"] = "3",
        "Row cap truncates whole rows and appends a More entry")
    groupAndLeaf := [small, Leaf("After")]
    rows := UA_QAP_PanelCollect(groupAndLeaf, ctx, 4)
    TestAssert(rows.Length = 2 && rows[1]["kind"] = "group" && rows[2]["kind"] = "more",
        "Groups count as header plus children against the row cap")
    rows := UA_QAP_PanelCollect(five, ctx, 12)
    TestAssert(rows.Length = 5, "No More entry when everything fits")

    ; -------------------------------------------------------------------
    ; Label helpers and position clamping
    TestAssert(UA_QAP_PanelEllipsis("Short", 10) = "Short"
        && UA_QAP_PanelEllipsis("A very long label indeed", 10) = "A very lo…",
        "Ellipsis keeps short labels and truncates long ones")
    MonitorGetWorkArea(, &workLeft, &workTop, &workRight, &workBottom)
    clamped := UA_QAP_PanelClamp(workRight + 500, workBottom + 500, 272, 200)
    TestAssert(clamped[1] >= workLeft && clamped[1] <= workRight - 272
        && clamped[2] >= workTop && clamped[2] <= workBottom - 200,
        "Off-screen positions clamp into the monitor work area")
    inside := UA_QAP_PanelClamp(workLeft + 40, workTop + 40, 272, 200)
    TestAssert(inside[1] = workLeft + 40 && inside[2] = workTop + 40,
        "On-screen positions are preserved")

    CleanupTest()
    FileAppend("ALL QAP PANEL TESTS PASSED" Chr(10), "*")
    ExitApp(0)
} catch as testErr {
    CleanupTest()
    FileAppend("FAIL " testErr.Message " (" testErr.File ":" testErr.Line ")" Chr(10), "**")
    ExitApp(1)
}
