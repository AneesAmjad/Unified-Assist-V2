; File Operation Undo: a shared journal of successful batch file operations.
; Executors record each successful step; undo reverses a batch LIFO and never
; overwrites existing data. Smart Rename and File Triage keep their own undo.
global UA_FileUndo_Batches := []
global UA_FileUndo_LoadError := ""
global UA_FileUndo_Busy := false
global UA_FileUndo_MaxBatches := 30
global UA_FileUndo_Gui := 0
global UA_FileUndo_List := 0
global UA_FileUndo_RowMap := []
global UA_FileUndo_Status := 0
global UA_FileUndo_BtnUndo := 0
global UA_FileUndo_BtnRefresh := 0
global UA_FileUndo_BtnClear := 0

UA_FileUndo_ConfigPath() => UA_GetConfigPath("FileUndo.json")

UA_FileUndo_Init(*) {
    static initialized := false
    if initialized
        return
    initialized := true
    UA_FileUndo_Load()
}

UA_FileUndo_Load() {
    global UA_FileUndo_Batches, UA_FileUndo_LoadError
    path := UA_FileUndo_ConfigPath()
    if !FileExist(path)
        return
    try {
        parsed := Json.parse(FileRead(path, "UTF-8"), false, true)
        if !(parsed is Map) || parsed.Get("version", 0) != 1 || !(parsed.Get("batches", 0) is Array)
            throw ValueError("Unsupported FileUndo data format.")
        restored := []
        for entry in parsed["batches"] {
            if !(entry is Map) || !(entry.Get("ops", 0) is Array)
                continue
            ops := []
            for op in entry["ops"] {
                if !(op is Map)
                    continue
                kind := op.Get("kind", "")
                if kind != "move" && kind != "copy" && kind != "mkdir" && kind != "rmdir" && kind != "overwrite"
                    continue
                clean := Map("kind", kind, "reversible", !!op.Get("reversible", false), "done", !!op.Get("done", false))
                if kind = "mkdir" || kind = "rmdir"
                    clean["path"] := op.Get("path", "")
                else {
                    clean["src"] := op.Get("src", ""), clean["dst"] := op.Get("dst", "")
                    clean["dir"] := !!op.Get("dir", false), clean["identity"] := op.Get("identity", "")
                }
                ops.Push(clean)
            }
            if !ops.Length
                continue
            status := entry.Get("status", "undoable")
            if status != "undoable" && status != "partial" && status != "undone"
                status := "undoable"
            restored.Push(Map("id", entry.Get("id", ""), "time", entry.Get("time", ""),
                "module", entry.Get("module", ""), "label", entry.Get("label", "File operation"),
                "status", status, "ops", ops, "undone", entry.Get("undone", 0)))
        }
        UA_FileUndo_Batches := restored, UA_FileUndo_LoadError := ""
    } catch as err {
        UA_FileUndo_LoadError := err.Message
        UA_FileUndo_Batches := []
    }
}

UA_FileUndo_Save() {
    global UA_FileUndo_Batches, UA_FileUndo_LoadError
    ; A journal that failed to load must not be silently overwritten.
    if UA_FileUndo_LoadError != ""
        return false
    try {
        UA_Config_Write(UA_FileUndo_ConfigPath(), Map("version", 1, "batches", UA_FileUndo_Batches))
        return true
    } catch as err {
        UA_Diag_Record("File Undo", "Save journal", err)
        return false
    }
}

UA_FileUndo_Begin(module, label) {
    if !UA_ModuleEnabled("File Undo")
        return 0
    return Map("id", A_Now "-" A_MSec "-" Random(1000, 9999),
        "time", FormatTime(, "yyyy-MM-dd HH:mm:ss"), "module", module, "label", label,
        "status", "undoable", "ops", [], "undone", 0)
}

UA_FileUndo_Record(batch, kind, src, dst := "", isDir := false) {
    if !IsObject(batch)
        return
    if kind = "mkdir" || kind = "rmdir" {
        batch["ops"].Push(Map("kind", kind, "path", src, "reversible", true, "done", false))
        return
    }
    if kind = "overwrite" {
        batch["ops"].Push(Map("kind", kind, "src", src, "dst", dst, "reversible", false, "done", false))
        return
    }
    ; Without a verifiable identity a later undo could restore the wrong item.
    identity := UA_FileIdentity(dst)
    batch["ops"].Push(Map("kind", kind, "src", src, "dst", dst, "dir", !!isDir,
        "identity", identity, "reversible", identity != "", "done", false))
}

UA_FileUndo_Commit(batch) {
    global UA_FileUndo_Batches, UA_FileUndo_MaxBatches, UA_FileUndo_LoadError
    if !IsObject(batch) || !batch["ops"].Length || UA_FileUndo_LoadError != ""
        return
    UA_FileUndo_Batches.InsertAt(1, batch)
    while UA_FileUndo_Batches.Length > UA_FileUndo_MaxBatches
        UA_FileUndo_Batches.Pop()
    UA_FileUndo_Save()
}

UA_FileUndo_UndoLast(*) {
    global UA_FileUndo_Batches, UA_FileUndo_Busy
    if UA_FileUndo_Busy
        return
    target := 0
    for batch in UA_FileUndo_Batches
        if batch["status"] = "undoable" {
            target := batch
            break
        }
    if !IsObject(target) {
        MsgBox("No file operation batch is available to undo.", "File Operation Undo")
        return
    }
    if MsgBox("Reverse '" target["label"] "' (" target["ops"].Length " recorded step(s), " target["time"] ")?"
        Chr(10) Chr(10) "Existing files will never be overwritten.", "File Operation Undo", "YesNo Icon?") != "Yes"
        return
    result := UA_FileUndo_UndoBatch(target)
    MsgBox(result["ok"] ? "Reversed '" target["label"] "' (" result["undone"] " step(s))."
        : "Undo stopped: " result["message"] Chr(10) Chr(10) result["undone"]
        " step(s) were reversed. Resolve the issue and undo again to continue.",
        "File Operation Undo" (result["ok"] ? "" : " — partial"), result["ok"] ? 64 : 48)
}

UA_FileUndo_UndoBatch(batch) {
    global UA_FileUndo_Busy
    if UA_FileUndo_Busy
        return Map("ok", false, "undone", 0, "message", "An undo is already running.")
    UA_FileUndo_Busy := true
    undone := 0, failure := ""
    try {
        ops := batch["ops"], i := ops.Length
        ; LIFO: wrapper folders are recreated before their children move back.
        while i >= 1 {
            op := ops[i]
            if !op["done"] {
                UA_FileUndo_ReverseOp(op)
                op["done"] := true
                undone++
            }
            i--
        }
        batch["status"] := "undone"
    } catch as err {
        failure := err.Message
        ; Stop at the first conflict: earlier steps may depend on this one.
        batch["status"] := undone ? "partial" : "undoable"
        UA_Diag_Record("File Undo", "Undo " batch["label"], err)
    } finally {
        UA_FileUndo_Busy := false
        doneCount := 0
        for op in batch["ops"]
            if op["done"]
                doneCount++
        batch["undone"] := doneCount
        UA_FileUndo_Save()
        UA_FileUndo_RefreshViews()
    }
    return Map("ok", failure = "", "undone", undone, "message", failure)
}

UA_FileUndo_ReverseOp(op) {
    kind := op["kind"]
    if !op["reversible"]
        throw Error(kind = "overwrite"
            ? "An approved overwrite destroyed the previous file at: " op["dst"]
            : "The item identity could not be verified at: " op["dst"])
    if kind = "rmdir" {
        if DirExist(op["path"])
            return
        if FileExist(op["path"])
            throw Error("Cannot recreate folder, a file now occupies: " op["path"])
        DirCreate(op["path"])
        return
    }
    if kind = "mkdir" {
        if !DirExist(op["path"])
            return
        if !UA_FileUndo_DirEmpty(op["path"])
            throw Error("Created folder is no longer empty, kept: " op["path"])
        DirDelete(op["path"])
        return
    }
    if kind = "copy" {
        if !FileExist(op["dst"])
            return
        if op["identity"] != "" && UA_FileIdentity(op["dst"]) != op["identity"]
            throw Error("The copied item was replaced, kept: " op["dst"])
        FileRecycle(op["dst"])
        return
    }
    if !FileExist(op["dst"])
        throw Error("The moved item is missing: " op["dst"])
    if op["identity"] != "" && UA_FileIdentity(op["dst"]) != op["identity"]
        throw Error("The moved item was replaced: " op["dst"])
    if FileExist(op["src"]) && StrLower(op["src"]) != StrLower(op["dst"])
        throw Error("The original path is occupied, nothing was overwritten: " op["src"])
    SplitPath(op["src"], , &parent)
    if !DirExist(parent)
        throw Error("The original parent folder is no longer available: " parent)
    UA_SR_Move(op["dst"], op["src"])
}

UA_FileUndo_DirEmpty(path) {
    Loop Files, path "\*", "FD"
        return false
    return true
}

UA_FileUndo_RefreshViews() {
    global UA_FileUndo_Gui
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    if IsObject(UA_FileUndo_Gui) && WinExist("ahk_id " UA_FileUndo_Gui.Hwnd)
        UA_FileUndo_Populate()
}

UA_FileUndo_Show(*) {
    global UA_FileUndo_Gui, UA_FileUndo_List, UA_FileUndo_Status
    global UA_FileUndo_BtnUndo, UA_FileUndo_BtnRefresh, UA_FileUndo_BtnClear
    if IsObject(UA_FileUndo_Gui) && WinExist("ahk_id " UA_FileUndo_Gui.Hwnd) {
        UA_FileUndo_Gui.Show()
        UA_FileUndo_Populate()
        return
    }
    UA_FileUndo_Gui := Gui("+Resize +MinSize560x360", "File Operation History")
    UA_FileUndo_Gui.OnEvent("Close", UA_FileUndo_GuiClose)
    UA_FileUndo_Gui.OnEvent("Escape", UA_FileUndo_GuiClose)
    UA_FileUndo_Gui.OnEvent("Size", UA_FileUndo_GuiSize)
    Theme.ApplyWindow(UA_FileUndo_Gui)
    UA_FileUndo_Gui.SetFont("s10", "Segoe UI")
    UA_FileUndo_List := UA_FileUndo_Gui.Add("ListView", "x10 y10 w620 h250 AltSubmit NoSortHdr", ["When", "Operation", "Items", "Status"])
    UA_FileUndo_List.OnEvent("DoubleClick", UA_FileUndo_ListDblClick)
    UA_FileUndo_BtnUndo := UA_FileUndo_Gui.Add("Button", "x10 y272 w130 h28", "Undo selected")
    UA_FileUndo_BtnUndo.OnEvent("Click", UA_FileUndo_UndoSelected)
    UA_FileUndo_BtnRefresh := UA_FileUndo_Gui.Add("Button", "x148 y272 w90 h28", "Refresh")
    UA_FileUndo_BtnRefresh.OnEvent("Click", UA_FileUndo_Populate)
    UA_FileUndo_BtnClear := UA_FileUndo_Gui.Add("Button", "x246 y272 w130 h28", "Clear history...")
    UA_FileUndo_BtnClear.OnEvent("Click", UA_FileUndo_ClearHistory)
    UA_FileUndo_Status := UA_FileUndo_Gui.Add("Text", "x10 y312 w620 h22")
    UA_FileUndo_Gui.Show("w640 h344")
    Theme.ApplyControls(UA_FileUndo_Gui)
    UA_FileUndo_Populate()
}

UA_FileUndo_Hide(*) {
    global UA_FileUndo_Gui
    if IsObject(UA_FileUndo_Gui)
        try UA_FileUndo_Gui.Hide()
}
UA_FileUndo_GuiClose(*) => UA_FileUndo_Hide()

UA_FileUndo_GuiSize(GuiObj, MinMax, Width, Height) {
    global UA_FileUndo_List, UA_FileUndo_Status
    global UA_FileUndo_BtnUndo, UA_FileUndo_BtnRefresh, UA_FileUndo_BtnClear
    if (MinMax = -1 || !IsObject(UA_FileUndo_List))
        return
    UA_FileUndo_List.Move(,, Width - 20, Max(120, Height - 94))
    for button in [UA_FileUndo_BtnUndo, UA_FileUndo_BtnRefresh, UA_FileUndo_BtnClear]
        button.Move(, Height - 72)
    UA_FileUndo_Status.Move(, Height - 32, Max(300, Width - 20))
}

UA_FileUndo_Populate(*) {
    global UA_FileUndo_Batches, UA_FileUndo_List, UA_FileUndo_RowMap, UA_FileUndo_Status, UA_FileUndo_LoadError
    if !IsObject(UA_FileUndo_List)
        return
    UA_FileUndo_List.Opt("-Redraw")
    try {
        UA_FileUndo_List.Delete(), UA_FileUndo_RowMap := []
        for index, batch in UA_FileUndo_Batches {
            status := batch["status"] = "undoable" ? "Undoable" : (batch["status"] = "undone" ? "Undone" : "Partial")
            UA_FileUndo_List.Add("", batch["time"], batch["label"], batch["ops"].Length, status)
            UA_FileUndo_RowMap.Push(index)
        }
    } finally UA_FileUndo_List.Opt("+Redraw")
    UA_FileUndo_List.ModifyCol(1, 150), UA_FileUndo_List.ModifyCol(2, 260), UA_FileUndo_List.ModifyCol(3, 60), UA_FileUndo_List.ModifyCol(4, 110)
    if IsObject(UA_FileUndo_Status)
        UA_FileUndo_Status.Text := UA_FileUndo_LoadError != ""
            ? "Journal could not be loaded: " UA_FileUndo_LoadError
            : UA_FileUndo_Batches.Length " batch(es) recorded. Undo never overwrites existing files."
}

UA_FileUndo_SelectedBatch() {
    global UA_FileUndo_List, UA_FileUndo_RowMap, UA_FileUndo_Batches
    if !IsObject(UA_FileUndo_List)
        return 0
    row := UA_FileUndo_List.GetNext(0)
    if !row || row > UA_FileUndo_RowMap.Length
        return 0
    return UA_FileUndo_Batches[UA_FileUndo_RowMap[row]]
}

UA_FileUndo_UndoSelected(*) {
    global UA_FileUndo_Busy
    if UA_FileUndo_Busy
        return
    batch := UA_FileUndo_SelectedBatch()
    if !IsObject(batch) {
        MsgBox("Select a batch in the list first.", "File Operation Undo")
        return
    }
    if batch["status"] = "undone" {
        MsgBox("This batch was already reversed.", "File Operation Undo")
        return
    }
    if MsgBox("Reverse '" batch["label"] "' (" batch["ops"].Length " recorded step(s), " batch["time"] ")?"
        Chr(10) Chr(10) "Existing files will never be overwritten.", "File Operation Undo", "YesNo Icon?") != "Yes"
        return
    result := UA_FileUndo_UndoBatch(batch)
    MsgBox(result["ok"] ? "Reversed '" batch["label"] "' (" result["undone"] " step(s))."
        : "Undo stopped: " result["message"] Chr(10) Chr(10) result["undone"]
        " step(s) were reversed. Resolve the issue and undo again to continue.",
        "File Operation Undo" (result["ok"] ? "" : " — partial"), result["ok"] ? 64 : 48)
}

UA_FileUndo_ListDblClick(Ctrl, Row, *) {
    global UA_FileUndo_RowMap, UA_FileUndo_Batches
    if !Row || Row > UA_FileUndo_RowMap.Length
        return
    batch := UA_FileUndo_Batches[UA_FileUndo_RowMap[Row]]
    lines := batch["module"] " — " batch["label"] " (" batch["time"] ")"
    limit := Min(20, batch["ops"].Length)
    Loop limit {
        op := batch["ops"][A_Index]
        if op["kind"] = "mkdir" || op["kind"] = "rmdir"
            lines .= Chr(10) op["kind"] ": " op["path"]
        else
            lines .= Chr(10) op["kind"] ": " op["src"] " -> " op["dst"]
    }
    if batch["ops"].Length > limit
        lines .= Chr(10) "... and " (batch["ops"].Length - limit) " more step(s)"
    MsgBox(lines, "Batch detail")
}

UA_FileUndo_ClearHistory(*) {
    global UA_FileUndo_Batches
    if !UA_FileUndo_Batches.Length
        return
    if MsgBox("Clear the recorded operation history? Files on disk are not touched.",
        "File Operation History", "YesNo Icon?") != "Yes"
        return
    UA_FileUndo_Batches := []
    UA_FileUndo_Save()
    UA_FileUndo_Populate()
}
