#Requires AutoHotkey v2.0
#SingleInstance Off
#ErrorStdOut
#Include ..\Lib\Radify\Radify.ahk
#Include ..\Modules\fileUndo.ahk

; File Undo is tested in isolation with temp storage and stubbed module,
; diagnostics and rename-move integrations. The identity helper mirrors
; sharedUtils.ahk so the journal is exercised against real file identities.

global TestBase := A_Temp "\UA-FileUndo-" DllCall("GetCurrentProcessId")
global TestConfigPath := TestBase "\FileUndo.json"
global TestDiag := []
global TestModuleEnabled := true

UA_GetConfigPath(name) => TestConfigPath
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
    TestDiag.Push(Map("module", module, "action", action,
        "message", IsObject(errorInfo) ? errorInfo.Message : String(errorInfo)))
}
UA_ModuleEnabled(name) => TestModuleEnabled
class Theme {
    static ApplyWindow(gui) => 0
    static ApplyControls(gui) => 0
    static Get(key) => "FFFFFF"
}
UA_FileIdentity(path) {
    handle := DllCall("CreateFileW", "WStr", path, "UInt", 0x80, "UInt", 7, "Ptr", 0,
        "UInt", 3, "UInt", 0x02200000, "Ptr", 0, "Ptr")
    if handle = -1
        return ""
    try {
        info := Buffer(52, 0)
        if !DllCall("GetFileInformationByHandle", "Ptr", handle, "Ptr", info)
            return ""
        if !NumGet(info, 44, "UInt") && !NumGet(info, 48, "UInt")
            return ""
        return Format("{:08X}:{:08X}{:08X}:{:08X}{:08X}", NumGet(info, 28, "UInt"), NumGet(info, 44, "UInt"),
            NumGet(info, 48, "UInt"), NumGet(info, 8, "UInt"), NumGet(info, 4, "UInt"))
    } finally DllCall("CloseHandle", "Ptr", handle)
}
; Mirrors smartRename.ahk UA_SR_Move: never overwrites, case-only via temp.
UA_SR_Move(source, destination) {
    if !FileExist(source)
        throw Error("Source missing: " source)
    if source == destination
        return
    if StrLower(source) = StrLower(destination) {
        SplitPath(source, , &parentPath)
        tempPath := parentPath "\.UA-Test-Rename-" A_TickCount
        if InStr(FileExist(source), "D")
            DirMove(source, tempPath)
        else
            FileMove(source, tempPath)
        if InStr(FileExist(tempPath), "D")
            DirMove(tempPath, destination)
        else
            FileMove(tempPath, destination)
        return
    }
    if FileExist(destination)
        throw Error("Target already exists: " destination)
    if InStr(FileExist(source), "D")
        DirMove(source, destination)
    else
        FileMove(source, destination)
}

AssertUndo(condition, description) {
    if !condition
        throw Error("Assertion failed: " description)
}

Progress(label) {
    FileAppend(label Chr(10), A_Temp "\ua-fileundo-progress.log")
}

MakeFile(path, content := "data") {
    SplitPath(path, , &dir)
    if !DirExist(dir)
        DirCreate(dir)
    if FileExist(path)
        FileDelete(path)
    FileAppend(content, path, "UTF-8")
}

ResetJournal() {
    global UA_FileUndo_Batches, UA_FileUndo_LoadError
    UA_FileUndo_Batches := [], UA_FileUndo_LoadError := ""
    if FileExist(TestConfigPath)
        FileDelete(TestConfigPath)
}

CleanupTest() {
    if DirExist(TestBase)
        DirDelete(TestBase, true)
}

try {
    if !DirExist(TestBase)
        DirCreate(TestBase)

    ; -----------------------------------------------------------------------
    ; Journal round-trip
    Progress("round-trip")
    ResetJournal()
    MakeFile(TestBase "\round.txt")
    batch := UA_FileUndo_Begin("Test", "Round trip")
    FileMove(TestBase "\round.txt", TestBase "\round-moved.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\round.txt", TestBase "\round-moved.txt", false)
    UA_FileUndo_Commit(batch)
    UA_FileUndo_Load()
    AssertUndo(UA_FileUndo_Batches.Length = 1 && UA_FileUndo_Batches[1]["label"] = "Round trip"
        && UA_FileUndo_Batches[1]["ops"].Length = 1 && UA_FileUndo_Batches[1]["status"] = "undoable"
        && UA_FileUndo_Batches[1]["ops"][1]["identity"] != "",
        "A committed batch survives save/load with its identity")

    ; -----------------------------------------------------------------------
    ; LIFO reversal of a move batch
    Progress("lifo")
    ResetJournal()
    MakeFile(TestBase "\a.txt", "alpha")
    MakeFile(TestBase "\b.txt", "beta")
    DirCreate(TestBase "\sub")
    batch := UA_FileUndo_Begin("Test", "Two moves")
    FileMove(TestBase "\a.txt", TestBase "\sub\a.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\a.txt", TestBase "\sub\a.txt", false)
    FileMove(TestBase "\b.txt", TestBase "\sub\b.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\b.txt", TestBase "\sub\b.txt", false)
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(result["ok"] && result["undone"] = 2
        && FileExist(TestBase "\a.txt") && FileExist(TestBase "\b.txt")
        && !FileExist(TestBase "\sub\a.txt") && batch["status"] = "undone",
        "Undo restores both moved files and marks the batch undone")

    ; -----------------------------------------------------------------------
    ; Wrapper folder: rmdir undo recreates it before children move back
    Progress("wrapper")
    ResetJournal()
    DirCreate(TestBase "\wrapper")
    MakeFile(TestBase "\wrapper\child.txt", "child")
    batch := UA_FileUndo_Begin("Test", "Unpack wrapper")
    FileMove(TestBase "\wrapper\child.txt", TestBase "\child.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\wrapper\child.txt", TestBase "\child.txt", false)
    DirDelete(TestBase "\wrapper")
    UA_FileUndo_Record(batch, "rmdir", TestBase "\wrapper")
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(result["ok"] && FileExist(TestBase "\wrapper\child.txt")
        && FileRead(TestBase "\wrapper\child.txt") = "child",
        "Undo recreates the deleted wrapper and restores its child")

    ; -----------------------------------------------------------------------
    ; mkdir undo removes only empty created folders
    Progress("mkdir")
    ResetJournal()
    DirCreate(TestBase "\created")
    batch := UA_FileUndo_Begin("Test", "Mkdir")
    UA_FileUndo_Record(batch, "mkdir", TestBase "\created")
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(result["ok"] && !DirExist(TestBase "\created"), "Undo removes an empty created folder")
    ResetJournal()
    DirCreate(TestBase "\created")
    MakeFile(TestBase "\created\occupant.txt")
    batch := UA_FileUndo_Begin("Test", "Mkdir occupied")
    UA_FileUndo_Record(batch, "mkdir", TestBase "\created")
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(!result["ok"] && FileExist(TestBase "\created\occupant.txt") && batch["status"] = "undoable",
        "Undo refuses to remove a created folder that is no longer empty")

    ; -----------------------------------------------------------------------
    ; Collision: the original path is occupied -> nothing is overwritten
    Progress("collision")
    ResetJournal()
    MakeFile(TestBase "\collide.txt", "original")
    batch := UA_FileUndo_Begin("Test", "Collision")
    FileMove(TestBase "\collide.txt", TestBase "\collide-moved.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\collide.txt", TestBase "\collide-moved.txt", false)
    UA_FileUndo_Commit(batch)
    MakeFile(TestBase "\collide.txt", "replacement")
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(!result["ok"] && FileRead(TestBase "\collide.txt") = "replacement"
        && FileExist(TestBase "\collide-moved.txt") && batch["status"] = "undoable",
        "Undo stops at an occupied original path without overwriting")

    ; -----------------------------------------------------------------------
    ; Identity mismatch: a replaced item is not restored
    Progress("identity")
    ResetJournal()
    MakeFile(TestBase "\ident.txt", "original")
    batch := UA_FileUndo_Begin("Test", "Identity")
    FileMove(TestBase "\ident.txt", TestBase "\ident-moved.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\ident.txt", TestBase "\ident-moved.txt", false)
    UA_FileUndo_Commit(batch)
    FileDelete(TestBase "\ident-moved.txt")
    MakeFile(TestBase "\ident-moved.txt", "impostor")
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(!result["ok"] && FileRead(TestBase "\ident-moved.txt") = "impostor"
        && !FileExist(TestBase "\ident.txt"),
        "Undo refuses a moved item whose identity no longer matches")

    ; -----------------------------------------------------------------------
    ; Copy undo recycles the created copy and keeps the source
    Progress("copy")
    ResetJournal()
    MakeFile(TestBase "\source.txt", "source")
    FileCopy(TestBase "\source.txt", TestBase "\copy.txt")
    batch := UA_FileUndo_Begin("Test", "Copy")
    UA_FileUndo_Record(batch, "copy", TestBase "\source.txt", TestBase "\copy.txt", false)
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(result["ok"] && !FileExist(TestBase "\copy.txt") && FileExist(TestBase "\source.txt"),
        "Undo of a copy removes the copy and keeps the original")

    ; -----------------------------------------------------------------------
    ; Overwrite steps are irreversible; later steps still reverse (partial)
    Progress("overwrite")
    ResetJournal()
    MakeFile(TestBase "\over.txt", "victim")
    batch := UA_FileUndo_Begin("Test", "Overwrite batch")
    UA_FileUndo_Record(batch, "overwrite", TestBase "\staged.txt", TestBase "\over.txt")
    MakeFile(TestBase "\late.txt", "late")
    FileMove(TestBase "\late.txt", TestBase "\late-moved.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\late.txt", TestBase "\late-moved.txt", false)
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(!result["ok"] && result["undone"] = 1 && FileExist(TestBase "\late.txt")
        && batch["status"] = "partial",
        "Undo reverses steps after an irreversible overwrite and reports partial")

    ; -----------------------------------------------------------------------
    ; Case-only rename undo
    Progress("case-only")
    ResetJournal()
    MakeFile(TestBase "\Case.txt", "case")
    batch := UA_FileUndo_Begin("Test", "Case rename")
    UA_SR_Move(TestBase "\Case.txt", TestBase "\case.txt")
    UA_FileUndo_Record(batch, "move", TestBase "\Case.txt", TestBase "\case.txt", false)
    UA_FileUndo_Commit(batch)
    result := UA_FileUndo_UndoBatch(batch)
    AssertUndo(result["ok"] && FileExist(TestBase "\Case.txt"),
        "Undo restores a case-only rename")

    ; -----------------------------------------------------------------------
    ; History cap and disabled-module no-ops
    Progress("cap")
    ResetJournal()
    UA_FileUndo_MaxBatches := 3
    Loop 5 {
        b := UA_FileUndo_Begin("Test", "Batch " A_Index)
        UA_FileUndo_Record(b, "mkdir", TestBase "\cap-" A_Index)
        UA_FileUndo_Commit(b)
    }
    AssertUndo(UA_FileUndo_Batches.Length = 3 && UA_FileUndo_Batches[1]["label"] = "Batch 5",
        "The journal keeps only the newest batches up to the cap")
    UA_FileUndo_MaxBatches := 30
    TestModuleEnabled := false
    AssertUndo(!IsObject(UA_FileUndo_Begin("Test", "Disabled")), "Disabled module records nothing")
    UA_FileUndo_Record(0, "move", "x", "y")
    UA_FileUndo_Commit(0)
    AssertUndo(UA_FileUndo_Batches.Length = 3, "Record/Commit tolerate a null batch")
    TestModuleEnabled := true

    ; -----------------------------------------------------------------------
    ; Corrupt journal is preserved, never silently overwritten
    Progress("corrupt")
    ResetJournal()
    FileAppend("{corrupt", TestConfigPath, "UTF-8")
    UA_FileUndo_Load()
    AssertUndo(UA_FileUndo_LoadError != "" && UA_FileUndo_Batches.Length = 0,
        "A corrupt journal loads as an error with no batches")
    AssertUndo(!UA_FileUndo_Save() && FileRead(TestConfigPath) = "{corrupt",
        "Saving is refused while the journal load error is unresolved")

    CleanupTest()
    FileAppend("ALL FILE UNDO TESTS PASSED" Chr(10), "*")
    ExitApp(0)
} catch as testErr {
    CleanupTest()
    FileAppend("FAIL " testErr.Message " (" testErr.File ":" testErr.Line ")" Chr(10), "**")
    ExitApp(1)
}
