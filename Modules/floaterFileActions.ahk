; File capabilities are separate from bubble rendering and dock actions.
class UA_Files_State {
    static Context := 0
    static Context3 := 0
    static Context2 := 0
    static Owner := 0
    static Busy := false
}

UA_Files_Guid(value) {
    guid := Buffer(16, 0)
    DllCall("ole32\CLSIDFromString", "WStr", value, "Ptr", guid, "HRESULT")
    return guid
}

UA_Files_CreateContext(paths, owner := 0, extended := true) {
    if !paths.Length
        throw ValueError("Select at least one existing file.")
    pidls := [], folder := 0, context := 0, popup := 0
    try {
        sameParent := true, firstDir := ""
        for path in paths {
            if !FileExist(path)
                throw ValueError("File no longer exists: " path)
            SplitPath(path, , &dir)
            if firstDir = ""
                firstDir := dir
            else if StrLower(dir) != StrLower(firstDir)
                sameParent := false
            pidl := DllCall("shell32\ILCreateFromPathW", "WStr", path, "Ptr")
            if !pidl
                throw Error("Cannot read the Windows file identity: " path)
            pidls.Push(pidl)
        }
        children := Buffer(paths.Length * A_PtrSize, 0)
        if sameParent {
            child := 0
            iidFolder := UA_Files_Guid("{000214E6-0000-0000-C000-000000000046}")
            DllCall("shell32\SHBindToParent", "Ptr", pidls[1], "Ptr", iidFolder,
                "Ptr*", &folder, "Ptr*", &child, "HRESULT")
            for index, pidl in pidls
                NumPut("Ptr", DllCall("shell32\ILFindLastID", "Ptr", pidl, "Ptr"), children, (index - 1) * A_PtrSize)
        } else {
            DllCall("shell32\SHGetDesktopFolder", "Ptr*", &folder, "HRESULT")
            for index, pidl in pidls
                NumPut("Ptr", pidl, children, (index - 1) * A_PtrSize)
        }
        iidMenu := UA_Files_Guid("{000214E4-0000-0000-C000-000000000046}")
        ; IShellFolder::GetUIObjectOf, using real child PIDLs for a shared
        ; folder and absolute desktop-relative PIDLs for mixed locations.
        ComCall(10, folder, "Ptr", owner, "UInt", paths.Length, "Ptr", children,
            "Ptr", iidMenu, "Ptr", 0, "Ptr*", &context)
        popup := DllCall("CreatePopupMenu", "Ptr")
        ComCall(3, context, "Ptr", popup, "UInt", 0, "UInt", 1, "UInt", 0x7FFF,
            "UInt", 0x4 | (extended ? 0x100 : 0)) ; CMF_EXPLORE | CMF_EXTENDEDVERBS
        return Map("context", context, "popup", popup, "folder", folder, "pidls", pidls)
    } catch {
        if popup
            DllCall("DestroyMenu", "Ptr", popup)
        if context
            ObjRelease(context)
        if folder
            ObjRelease(folder)
        for pidl in pidls
            DllCall("ole32\CoTaskMemFree", "Ptr", pidl)
        throw
    }
}

UA_Files_ReleaseContext(session) {
    DllCall("DestroyMenu", "Ptr", session["popup"])
    ObjRelease(session["context"])
    ObjRelease(session["folder"])
    for pidl in session["pidls"]
        DllCall("ole32\CoTaskMemFree", "Ptr", pidl)
}

UA_Files_MenuMessage(wParam, lParam, msg, hwnd) {
    if hwnd != UA_Files_State.Owner
        return
    if UA_Files_State.Context3 {
        result := 0
        try {
            ComCall(7, UA_Files_State.Context3, "UInt", msg, "UPtr", wParam,
                "Ptr", lParam, "Ptr*", &result)
            return result
        }
    } else if UA_Files_State.Context2
        try ComCall(6, UA_Files_State.Context2, "UInt", msg, "UPtr", wParam, "Ptr", lParam)
}

UA_Files_ShowShellMenu(paths, owner := 0, extended := true) {
    if UA_Files_State.Busy
        return
    Critical "Off"
    MouseGetPos(&mx, &my)
    host := Gui("-Caption +ToolWindow +AlwaysOnTop", "Floater Windows file menu")
    host.Show("NA x" mx " y" my " w1 h1")
    session := 0
    UA_Files_State.Busy := true
    try {
        session := UA_Files_CreateContext(paths, host.Hwnd, extended)
        UA_Files_State.Context := session["context"]
        UA_Files_State.Owner := host.Hwnd
        try UA_Files_State.Context3 := ComObjQuery(session["context"], "{BCFCE0A0-EC17-11D0-8D10-00A0C90F2719}")
        if !UA_Files_State.Context3
            try UA_Files_State.Context2 := ComObjQuery(session["context"], "{000214F4-0000-0000-C000-000000000046}")
        for msg in [0x117, 0x2B, 0x2C, 0x120]
            OnMessage(msg, UA_Files_MenuMessage)
        DllCall("SetForegroundWindow", "Ptr", host.Hwnd)
        command := DllCall("TrackPopupMenuEx", "Ptr", session["popup"], "UInt", 0x100 | 0x2,
            "Int", mx, "Int", my, "Ptr", host.Hwnd, "Ptr", 0, "UInt")
        if command {
            invoke := Buffer(A_PtrSize = 8 ? 56 : 36, 0)
            NumPut("UInt", invoke.Size, invoke)
            NumPut("Ptr", host.Hwnd, invoke, 8)
            NumPut("Ptr", command - 1, invoke, 16)
            NumPut("Int", 1, invoke, 40)
            ComCall(4, session["context"], "Ptr", invoke)
        }
    } catch as err {
        UA_Diag_Record("Floater file actions", "Windows context menu", err)
        MsgBox("Windows could not open this file menu.`n" err.Message, "File actions")
    } finally {
        for msg in [0x117, 0x2B, 0x2C, 0x120]
            OnMessage(msg, UA_Files_MenuMessage, 0)
        UA_Files_State.Context3 := 0, UA_Files_State.Context2 := 0
        UA_Files_State.Context := 0, UA_Files_State.Owner := 0
        if IsObject(session)
            UA_Files_ReleaseContext(session)
        host.Destroy()
        UA_Files_State.Busy := false
    }
}

; Command-line adapters never run through cmd.exe or PowerShell. Arguments
; are a JSON array; each is quoted independently using Windows argv rules.
UA_Files_Quote(value) {
    result := '"', slashes := 0
    Loop Parse, value {
        if A_LoopField = "\" {
            slashes++
            continue
        }
        if A_LoopField = '"'
            result .= UA_Files_Repeat("\", slashes * 2 + 1) '"'
        else
            result .= UA_Files_Repeat("\", slashes) A_LoopField
        slashes := 0
    }
    return result UA_Files_Repeat("\", slashes * 2) '"'
}

UA_Files_Repeat(value, count) {
    result := ""
    Loop count
        result .= value
    return result
}

UA_Files_Command(tool, paths) {
    if !(paths is Array) || !paths.Length
        throw ValueError("Select at least one file for this application.")
    if !(tool is Map) || !(tool.Get("arguments", 0) is Array)
        || Type(tool.Get("executable", 0)) != "String" || !FileExist(tool["executable"])
        throw ValueError("Choose an existing application and an argument array.")
    command := UA_Files_Quote(tool["executable"])
    for argument in tool["arguments"] {
        if Type(argument) != "String"
            throw ValueError("Application arguments must be strings.")
        if argument = "{files}" {
            for path in paths
                command .= " " UA_Files_Quote(path)
        } else
            command .= " " UA_Files_Quote(StrReplace(argument, "{file}", paths[1]))
    }
    return command
}

UA_Files_RunTool(tool, paths, *) {
    try {
        if tool.Get("perFile", false) {
            for path in paths
                Run(UA_Files_Command(tool, [path]))
        } else
            Run(UA_Files_Command(tool, paths))
    } catch as err
        MsgBox(err.Message, "File tool")
}

UA_Files_ChooseApp(paths, *) {
    app := FileSelect(3, , "Choose the application to open these files", "Applications (*.exe)")
    if app != ""
        UA_Files_RunTool(Map("executable", app, "arguments", ["{files}"]), paths)
}

UA_Files_AddTools(contextMenu, paths, wrap := 0) {
    toolsPath := UA_GetConfigPath("FloaterFileActions.json")
    if FileExist(toolsPath) {
        try {
            tools := Json.parse(FileRead(toolsPath, "UTF-8"), false, true)
            for tool in tools.Get("tools", []) {
                if !(tool is Map) || !tool.Get("enabled", true)
                    continue
                allowed := true
                for path in paths {
                    SplitPath(path, , , &ext)
                    extensions := tool.Get("extensions", "*")
                    if extensions != "*" && !InStr("|" StrLower(extensions) "|", "|" StrLower(ext) "|")
                        allowed := false
                }
                if allowed {
                    callback := UA_Files_RunTool.Bind(tool, paths)
                    contextMenu.Add(tool.Get("name", "File tool"), IsObject(wrap) ? wrap.Bind(callback) : callback)
                }
            }
        } catch as err
            UA_Diag_Record("Floater file actions", "Read tools", err)
    }
    openCallback := UA_Files_ChooseApp.Bind(paths)
    editCallback := UA_Files_EditTools
    contextMenu.Add("Open selection with an app…", IsObject(wrap) ? wrap.Bind(openCallback) : openCallback)
    contextMenu.Add("Configure file tools…", IsObject(wrap) ? wrap.Bind(editCallback) : editCallback)
}

UA_Files_EditTools(*) {
    path := UA_GetConfigPath("FloaterFileActions.json")
    if !FileExist(path)
        UA_Config_Write(path, Map("version", 1, "tools", [Map("name", "Example image tool",
            "enabled", false, "executable", "C:\Path\To\Application.exe",
            "arguments", ["{files}"], "extensions", "png|jpg|jpeg|webp", "perFile", false)]))
    Run('notepad.exe "' path '"')
}
