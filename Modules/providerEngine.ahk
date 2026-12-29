; Shared providers return presentation-neutral item maps. Each caller supplies its own options.
global UA_Providers := Map(), UA_Provider_Cache := Map(), UA_Item_Functions := Map()
global UA_Provider_MRUWindows := [], UA_Provider_ForegroundHook := 0, UA_Provider_ForegroundCallback := 0

UA_Provider_Init() {
    static initialized := false
    if initialized
        return
    initialized := true
    UA_Provider_Register("current_folder", UA_Provider_CurrentFolder, 0)
    UA_Provider_Register("clipboard_queue", UA_Provider_ClipboardQueue, 0)
    UA_Provider_Register("recent_folders", UA_Provider_RecentFolders, 30000)
    UA_Provider_Register("recent_files", UA_Provider_RecentFiles, 30000)
    UA_Provider_Register("open_windows", UA_Provider_OpenWindows, 0)
    UA_Provider_Register("common_folders", UA_Provider_CommonFolders, 0)
    UA_Provider_Register("drives", UA_Provider_Drives, 0)
    UA_Provider_Register("recent_windows", UA_Provider_RecentWindows, 0)
    UA_Provider_Register("running_apps", UA_Provider_RunningApps, 0)
    UA_Provider_Register("favorite_folders", UA_Provider_FavoriteFolders, 0)
    UA_Provider_Register("ua_actions", UA_Provider_Actions, 0)
    UA_Provider_Register("text_cleanup_presets", UA_Provider_TextCleanupPresets, 0)
    UA_Item_RegisterFunction("UA_Provider_ActivateWindow", UA_Provider_ActivateWindow)
    UA_Item_RegisterFunction("UA_QAP_ActivateWindow", UA_Provider_ActivateWindow)
    UA_Provider_InstallForegroundHook()
    OnExit(UA_Provider_Shutdown)
}

UA_Provider_Shutdown(*) {
    UA_Provider_UninstallForegroundHook()
}

UA_Provider_Register(name, callback, cacheMs := 0) {
    global UA_Providers
    if Trim(name) = "" || !IsObject(callback) || !HasMethod(callback, "Call") || cacheMs < 0
        throw ValueError("Provider requires a name, callback and nonnegative cache duration.")
    UA_Providers[StrLower(name)] := Map("callback", callback, "cacheMs", cacheMs)
    UA_Provider_Invalidate()
}

UA_Provider_Invalidate(*) {
    global UA_Provider_Cache
    UA_Provider_Cache := Map()
}

; Copy recursively so a consumer can never truncate or relabel another consumer's cache.
UA_Item_Clone(value) {
    if value is Array {
        result := []
        for child in value
            result.Push(UA_Item_Clone(child))
        return result
    }
    if value is Map {
        result := Map()
        for key, child in value
            result[key] := UA_Item_Clone(child)
        return result
    }
    return value
}

UA_Provider_Get(item, context) {
    global UA_Providers, UA_Provider_Cache
    name := StrLower(item.Get("provider", ""))
    try {
        if !UA_Providers.Has(name)
            throw ValueError("Unknown provider: " name)
        definition := UA_Providers[name]
        ; Only providers explicitly registered as context-independent may cache.
        cacheKey := name "|" Json.stringify(item, 0)
        if definition["cacheMs"] > 0 && UA_Provider_Cache.Has(cacheKey)
            && A_TickCount - UA_Provider_Cache[cacheKey]["time"] < definition["cacheMs"]
            result := UA_Item_Clone(UA_Provider_Cache[cacheKey]["items"])
        else {
            result := definition["callback"].Call(context, UA_Item_Clone(item))
            if !(result is Array)
                throw TypeError("Provider must return an Array: " name)
            if definition["cacheMs"] > 0 {
                if UA_Provider_Cache.Count >= 64
                    UA_Provider_Invalidate()
                UA_Provider_Cache[cacheKey] := Map("time", A_TickCount, "items", UA_Item_Clone(result))
            }
            result := UA_Item_Clone(result)
        }
        filtered := []
        limit := item.Get("limit", 12)
        for entry in result {
            if !entry.Get("enabled", true) || !UA_Context_Matches(entry.Get("when", 0), context)
                continue
            filtered.Push(entry)
            if limit > 0 && filtered.Length >= limit
                break
        }
        return filtered
    } catch as err {
        UA_Diag_Record("Providers", "Load " name, err)
        return []
    }
}

UA_Item_RegisterFunction(name, callback) {
    global UA_Item_Functions
    if Trim(name) = "" || !IsObject(callback) || !HasMethod(callback, "Call")
        throw ValueError("Item function requires a name and callable callback.")
    UA_Item_Functions[StrLower(name)] := callback
}

UA_Item_Invoke(item, context, source := "Actions", depth := 0, *) {
    itemType := StrLower(item.Get("type", ""))
    try {
        if !item.Get("enabled", true) || !UA_Context_Matches(item.Get("when", 0), context)
            return false
        if depth > 8
            throw ValueError("Workflow nesting cannot exceed eight levels.")
        if (itemType = "workflow")
            return UA_Workflow_Run(item, context, source, depth)
        if item.Get("confirm", false) && MsgBox("Run '" item.Get("label", itemType) "'?", "Confirm Action", "YesNo Icon!") != "Yes"
            return false
        if (itemType = "ua_action")
            return UA_Action_Invoke(item["action"], context)
        if InStr("|app_launch|app_switch|app_open|", "|" itemType "|")
            return UA_App_Invoke(item)
        if itemType = "shortcut"
            return UA_Shortcut_Send(item["keys"], context)
        if itemType = "send" {
            ; Old QAP configs used 'send' for both shortcuts and plain
            ; text. Preserve legacy text while the editor migrates users
            ; to explicit 'shortcut' or 'text' items on save.
            try normalized := UA_Shortcut_Normalize(item["keys"])
            catch
                return UA_Shortcut_SendText(item["keys"], context)
            return UA_Shortcut_Send(normalized, context)
        }
        if itemType = "text"
            return UA_Shortcut_SendText(item["text"], context)
        if (itemType = "run" || itemType = "command") {
            target := UA_Item_Expand(item["target"], context)
            args := UA_Item_Expand(item.Get("args", ""), context)
            workDir := UA_Item_Expand(item.Get("workingDir", ""), context)
            command := (InStr(target, " ") && !RegExMatch(target, "i)^(https?|mailto):")) ? '"' target '"' : target
            return Run(command (args != "" ? " " args : ""), workDir)
        }
        if (itemType = "function") {
            global UA_Item_Functions
            functionName := StrLower(item["function"])
            if !UA_Item_Functions.Has(functionName)
                throw ValueError("Item function is not registered: " item["function"])
            callback := UA_Item_Functions[functionName]
            args := item.Get("args", [])
            if !(args is Array)
                args := args = "" ? [] : [args]
            expanded := []
            for arg in args
                expanded.Push(Type(arg) = "String" ? UA_Item_Expand(arg, context) : arg)
            if item.Get("passContext", false)
                expanded.Push(context)
            return callback.Call(expanded*)
        }
    } catch as err {
        UA_Diag_Record(source, "Run " item.Get("label", itemType), err)
        UA_Item_Notify("Item failed: " item.Get("label", itemType) "`n" err.Message, 3500)
        return false
    }
    UA_Item_Notify("Unsupported item type: " itemType)
    return false
}

UA_Item_Expand(value, context) {
    value := StrReplace(value, "{selectionCount}", context.Get("selectionCount", 0))
    value := StrReplace(value, "{selectedFile}", context.Get("selection", []).Length ? context["selection"][1] : "")
    value := StrReplace(value, "{folder}", context.Get("folder", ""))
    value := StrReplace(value, "{hwnd}", context.Get("hwnd", 0))
    value := StrReplace(value, "{exe}", context.Get("exe", ""))
    value := StrReplace(value, "{title}", context.Get("title", ""))
    value := StrReplace(value, "{scriptDir}", A_ScriptDir)
    value := StrReplace(value, "{desktop}", A_Desktop)
    value := StrReplace(value, "{documents}", A_MyDocuments)
    return value
}

UA_Item_Notify(message, duration := 2500) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
    return false
}

UA_Provider_CurrentFolder(context, item) {
    folder := context.Get("folder", "")
    if !DirExist(folder)
        return []
    SplitPath(folder, &name)
    return [Map("type", "run", "label", name != "" ? name : folder, "target", folder, "icon", A_WinDir "\explorer.exe")]
}

UA_Provider_ClipboardQueue(context, item) {
    global UA_ClipQueue
    result := []
    for queued in UA_ClipQueue {
        path := queued.path
        SplitPath(path, &name)
        result.Push(Map("type", "run", "label", name " [" queued.mode "]", "target", path))
    }
    return result
}

UA_Provider_RecentFolders(context, item) {
    return UA_Provider_ReadRecent(true, item.Get("recentLimit", 10))
}

UA_Provider_RecentFiles(context, item) {
    return UA_Provider_ReadRecent(false, item.Get("recentLimit", 10))
}

UA_Provider_ReadRecent(wantFolders, recentLimit := 10) {
    recentDir := A_AppData "\Microsoft\Windows\Recent"
    found := []
    if !DirExist(recentDir)
        return found
    entries := []
    Loop Files recentDir "\*.lnk", "F" {
        entries.Push(Map("path", A_LoopFileFullPath, "time", A_LoopFileTimeModified))
    }
    UA_Provider_Sort(entries, (a, b) => a["time"] > b["time"] ? -1 : a["time"] < b["time"] ? 1 : 0)
    limit := recentLimit
    for entry in entries {
        try FileGetShortcut(entry["path"], &target)
        catch
            continue
        isFolder := !!DirExist(target)
        if (wantFolders != isFolder) || (!isFolder && !FileExist(target))
            continue
        SplitPath(target, &name)
        found.Push(Map("type", "run", "label", name, "target", target, "icon", isFolder ? A_WinDir "\explorer.exe" : target))
        if limit > 0 && found.Length >= limit
            break
    }
    return found
}

UA_Provider_OpenWindows(context, item) {
    return UA_Provider_GetRecentWindows()
}

UA_Provider_RecentWindows(context, item) {
    return UA_Provider_GetRecentWindows(context.Get("hwnd", 0))
}

; Windows ordered most-recently-focused first (MRU), then windows that have
; not been focused since the script started in Z-order. excludeHwnd removes
; the invoking window from the list.
UA_Provider_GetRecentWindows(excludeHwnd := 0) {
    global UA_Provider_MRUWindows
    mru := IsSet(UA_Provider_MRUWindows) ? UA_Provider_MRUWindows : []
    result := []
    infoMap := Map()
    zOrder := []
    for hwnd in WinGetList() {
        try {
            if (hwnd = excludeHwnd)
                continue
            title := WinGetTitle("ahk_id " hwnd)
            if (title = "" || !DllCall("IsWindowVisible", "Ptr", hwnd))
                continue
            className := WinGetClass("ahk_id " hwnd)
            if (className = "Progman" || className = "WorkerW" || className = "Shell_TrayWnd")
                continue
            cloaked := 0
            try DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Int*", &cloaked, "UInt", 4)
            if cloaked
                continue
            exe := WinGetProcessPath("ahk_id " hwnd)
            zOrder.Push(hwnd)
            infoMap[hwnd] := Map("label", title, "icon", exe, "pid", WinGetPID("ahk_id " hwnd))
        }
    }
    for hwnd in mru {
        if infoMap.Has(hwnd) {
            info := infoMap[hwnd]
            result.Push(Map("type", "function", "label", info["label"], "function", "UA_Provider_ActivateWindow", "args", [hwnd, info["pid"]], "icon", info["icon"]))
            infoMap.Delete(hwnd)
        }
    }
    for hwnd in zOrder {
        if infoMap.Has(hwnd) {
            info := infoMap[hwnd]
            result.Push(Map("type", "function", "label", info["label"], "function", "UA_Provider_ActivateWindow", "args", [hwnd, info["pid"]], "icon", info["icon"]))
        }
    }
    return result
}

UA_Provider_InstallForegroundHook() {
    global UA_Provider_ForegroundHook, UA_Provider_ForegroundCallback, UA_Provider_MRUWindows
    if !IsSet(UA_Provider_MRUWindows)
        UA_Provider_MRUWindows := []
    if !IsSet(UA_Provider_ForegroundHook)
        UA_Provider_ForegroundHook := 0
    if !IsSet(UA_Provider_ForegroundCallback)
        UA_Provider_ForegroundCallback := 0
    if UA_Provider_ForegroundHook
        return
    ; Normal (non-fast) callback mode: the handler needs a real AHK thread
    ; because it calls user-defined functions and touches global variables.
    ; "F" fast mode skips thread setup, which corrupts object access and
    ; surfaces as random "Object has no method named Call" errors.
    UA_Provider_ForegroundCallback := CallbackCreate(UA_Provider_OnForegroundEvent, , 7)
    UA_Provider_ForegroundHook := DllCall("user32\SetWinEventHook", "UInt", 0x0003, "UInt", 0x0003, "Ptr", 0, "Ptr", UA_Provider_ForegroundCallback, "UInt", 0, "UInt", 0, "UInt", 0x0002, "Ptr")  ; EVENT_SYSTEM_FOREGROUND, WINEVENT_OUTOFCONTEXT
    if !UA_Provider_MRUWindows.Length
        UA_Provider_MRUWindows := WinGetList()  ; seed with Z-order (topmost first)
    if (UA_Provider_MRUWindows.Length > 40)
        UA_Provider_MRUWindows.Length := 40
}

UA_Provider_UninstallForegroundHook() {
    global UA_Provider_ForegroundHook, UA_Provider_ForegroundCallback
    if !IsSet(UA_Provider_ForegroundHook)
        UA_Provider_ForegroundHook := 0
    if !IsSet(UA_Provider_ForegroundCallback)
        UA_Provider_ForegroundCallback := 0
    if UA_Provider_ForegroundHook {
        DllCall("user32\UnhookWinEvent", "Ptr", UA_Provider_ForegroundHook, "Int")
        UA_Provider_ForegroundHook := 0
    }
    if UA_Provider_ForegroundCallback {
        CallbackFree(UA_Provider_ForegroundCallback)
        UA_Provider_ForegroundCallback := 0
    }
}

UA_Provider_OnForegroundEvent(hHook, event, hwnd, idObject, idChild, thread, time) {
    ; An MRU update must never raise an error dialog on every window activation.
    try if (idObject = 0 && hwnd) {
        UA_Provider_PushMRUWindow(hwnd)
        UA_Auto_EventForeground(hwnd)
        UA_QAP_PanelOnForeground(hwnd)
    }
}

UA_Provider_PushMRUWindow(hwnd) {
    global UA_Provider_MRUWindows
    if !IsSet(UA_Provider_MRUWindows)
        UA_Provider_MRUWindows := []
    for i, v in UA_Provider_MRUWindows {
        if (v = hwnd) {
            UA_Provider_MRUWindows.RemoveAt(i)
            break
        }
    }
    UA_Provider_MRUWindows.InsertAt(1, hwnd)
    if (UA_Provider_MRUWindows.Length > 40)
        UA_Provider_MRUWindows.Length := 40
}

UA_Provider_RunningApps(context, item) {
    result := [], seen := Map()
    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd)
                continue
            exeName := WinGetProcessName("ahk_id " hwnd)
            if (exeName = "" || seen.Has(StrLower(exeName)))
                continue
            seen[StrLower(exeName)] := true
            exePath := WinGetProcessPath("ahk_id " hwnd)
            result.Push(Map("type", "app_switch", "label", exeName, "target", exePath, "icon", exePath))
        }
    }
    UA_Provider_Sort(result, UA_Provider_CompareAppLabels)
    return result
}

; AHK v2's < operator performs numeric comparison. Executable names
; must use StrCompare, which also returns 0 for equal labels.
UA_Provider_CompareAppLabels(a, b) {
    return StrCompare(a["label"], b["label"], false)
}

UA_Provider_CommonFolders(context, item) {
    result := []
    folders := [
        ["Desktop", "B4BFCC3A-DB2C-424C-B029-7FE99A87C641"],
        ["Downloads", "374DE290-123F-4565-9164-39C4925E467B"],
        ["Documents", "FDD39AD0-238F-46AF-ADB4-6C85480369C7"],
        ["Pictures", "33E28130-4E1E-4676-835A-98395C3BC3BB"],
        ["Music", "4BD8D571-6D19-48D3-BE97-422220080E43"],
        ["Videos", "18989B1D-99B5-455B-841C-AB7C74E4DDFC"]
    ]
    for entry in folders {
        path := UA_Provider_KnownFolderPath(entry[2])
        if (path = "" || !DirExist(path))
            continue
        result.Push(Map("type", "run", "label", entry[1], "target", path, "icon", A_WinDir "\explorer.exe"))
    }
    return result
}

UA_Provider_Drives(context, item) {
    result := []
    for letter in StrSplit(DriveGetList("FIXED")) {
        root := letter ":\"
        label := letter ":"
        try {
            dl := DriveGetLabel(root)
            if (dl != "")
                label := dl " (" letter ":)"
        }
        result.Push(Map("type", "submenu", "label", label, "icon", A_WinDir "\System32\shell32.dll|9", "items", UA_Provider_ListDir(root, 20)))
    }
    return result
}

; Folder + file listing for drive hover submenus (folders first, capped).
UA_Provider_ListDir(path, limit) {
    items := []
    if !DirExist(path)
        return items
    dirs := [], files := []
    Loop Files, path "\*", "DF" {
        if InStr(A_LoopFileAttrib, "H") || InStr(A_LoopFileAttrib, "S")
            continue
        entry := Map("name", A_LoopFileName, "path", A_LoopFileFullPath)
        if InStr(A_LoopFileAttrib, "D")
            dirs.Push(entry)
        else
            files.Push(entry)
    }
    byName := (a, b) => StrCompare(a["name"], b["name"], true)
    UA_Provider_Sort(dirs, byName)
    UA_Provider_Sort(files, byName)
    for e in dirs {
        if (items.Length >= limit)
            break
        items.Push(Map("type", "run", "label", e["name"], "target", e["path"], "icon", A_WinDir "\explorer.exe"))
    }
    for e in files {
        if (items.Length >= limit)
            break
        items.Push(Map("type", "run", "label", e["name"], "target", e["path"], "icon", e["path"]))
    }
    return items
}

UA_Provider_KnownFolderPath(guid) {
    buf := Buffer(16, 0)
    if DllCall("ole32\CLSIDFromString", "WStr", "{" guid "}", "Ptr", buf, "HRESULT")
        return ""
    pPath := 0
    if DllCall("shell32\SHGetKnownFolderPath", "Ptr", buf, "UInt", 0, "Ptr", 0, "Ptr*", &pPath := 0, "HRESULT")
        return ""
    path := StrGet(pPath, "UTF-16")
    DllCall("ole32\CoTaskMemFree", "Ptr", pPath)
    return path
}

UA_Provider_FavoriteFolders(context, item) {
    result := []
    for folder in item.Get("favorites", ["{scriptDir}", "{desktop}", "{documents}"]) {
        expanded := UA_Item_Expand(folder, context)
        if !DirExist(expanded)
            continue
        SplitPath(expanded, &name)
        result.Push(Map("type", "run", "label", name != "" ? name : expanded, "target", expanded, "icon", A_WinDir "\explorer.exe"))
    }
    return result
}

UA_Provider_TextCleanupPresets(context, item) {
    result := []
    if !UA_ModuleEnabled("Text Cleanup")
        return result
    for actionKey, presetEntry in UA_TC_ActionPresets()
        result.Push(Map("type", "ua_action", "label", presetEntry["name"], "action", actionKey))
    return result
}

UA_Provider_Actions(context, item) {
    result := []
    for action in UA_GetActions() {
        if !UA_Action_Availability(action.key, context)["available"]
            continue
        if !UA_MM_ActionEnabled(action.key)
            continue
        result.Push(Map("type", "ua_action", "label", action.name, "action", action.key))
    }
    return result
}

UA_Provider_ActivateWindow(hwnd, pid := 0, *) {
    if WinExist("ahk_id " hwnd) && (!pid || WinGetPID("ahk_id " hwnd) = pid)
        WinActivate("ahk_id " hwnd)
}

UA_Provider_Sort(arr, cmp) {
    n := arr.Length
    loop n - 1 {
        i := A_Index
        val := arr[i + 1]
        j := i
        while (j >= 1 && cmp.Call(arr[j], val) > 0) {
            arr[j + 1] := arr[j]
            j--
        }
        arr[j + 1] := val
    }
}


; Confirmation is injectable for isolated tests; UI dispatch always uses the default prompt.
UA_Workflow_Run(item, context, source := "Actions", depth := 0, confirm := 0) {
    UA_Items_Validate([item])
    if depth > 8
        throw ValueError("Workflow nesting cannot exceed eight levels.")
    accepted := IsObject(confirm) ? confirm.Call(item) : MsgBox("Run workflow '" item.Get("label", "Workflow") "' with " item["steps"].Length " steps? Completed steps cannot be automatically undone.", "Confirm Workflow", "YesNo Icon!") = "Yes"
    if !accepted
        return false
    for step in item["steps"] {
        result := UA_Item_Invoke(step, context, source, depth + 1)
        if Type(result) = "Integer" && result = 0
            return false
    }
    return true
}

UA_Item_Normalize(items) {
    result := []
    for original in items {
        item := UA_Item_Clone(original)
        if item.Has("Action") {
            item["type"] := "ua_action"
            item["action"] := item["Action"]
            item.Delete("Action")
        }
        for pair in [["Label", "label"], ["Icon", "icon"]]
            if item.Has(pair[1]) {
                item[pair[2]] := item[pair[1]]
                item.Delete(pair[1])
            }
        if item.Get("type", "") = "submenu"
            item["items"] := UA_Item_Normalize(item.Get("items", []))
        result.Push(item)
    }
    return result
}



UA_Item_Reason(item, context) {
    global UA_Providers, UA_Item_Functions
    if !item.Get("enabled", true)
        return "Item is disabled."
    reason := UA_Context_Reason(item.Get("when", 0), context)
    if reason != ""
        return reason
    kind := item.Get("type", "")
    if kind = "ua_action"
        return UA_Action_Availability(item.Get("action", ""), context)["reason"]
    if InStr("|shortcut|send|text|", "|" kind "|") && !context.Get("hwnd", 0)
        return "No source window available."
    if kind = "provider" && !UA_Providers.Has(StrLower(item.Get("provider", "")))
        return "Provider is not registered."
    if kind = "function" && !UA_Item_Functions.Has(StrLower(item.Get("function", "")))
        return "Function is not registered."
    return ""
}

UA_Items_Validate(items, path := "items", depth := 0, uniqueLabels := false) {
    if depth > 8 || !(items is Array)
        throw ValueError(path " must be an array, with no more than eight nested levels.")
    labels := Map()
    for index, item in items {
        where := path "[" index "]"
        if !(item is Map)
            throw ValueError(where " must be an object.")
        kind := item.Get("type", "")
        if !InStr("|ua_action|provider|submenu|run|command|send|shortcut|text|app_launch|app_switch|app_open|function|workflow|separator|", "|" kind "|")
            throw ValueError(where " has an invalid item type.")
        label := item.Get("label", "")
        if label = "" && kind != "separator" && kind != "provider"
            throw ValueError(where " needs a label.")
        if uniqueLabels && label != "" && labels.Has(label)
            throw ValueError(where " duplicates a label in the same menu.")
        labels[label] := true
        if item.Has("when")
            UA_Context_Validate(item["when"])
        if item.Has("limit") && (!IsInteger(item["limit"]) || item["limit"] < 0)
            throw ValueError(where " has an invalid provider limit.")
        if kind = "submenu"
            UA_Items_Validate(item.Get("items", []), where ".items", depth + 1, uniqueLabels)
        else if kind = "workflow" {
            steps := item.Get("steps", [])
            if !(steps is Array) || !steps.Length || steps.Length > 32
                throw ValueError(where " needs between 1 and 32 workflow steps.")
            UA_Items_Validate(steps, where ".steps", depth + 1)
            for step in steps
                if step["type"] = "submenu" || step["type"] = "provider" || step["type"] = "separator"
                    throw ValueError("Workflow steps must be executable items.")
        } else {
            key := UA_Item_ValueKey(kind)
            if key != "" && Trim(item.Get(key, "")) = ""
                throw ValueError(where " needs " key ".")
            if kind = "shortcut"
                UA_Shortcut_Normalize(item.Get("keys", ""))
            if kind = "function" && !(item.Get("args", []) is Array)
                throw ValueError(where " function arguments must be an array.")
        }
    }
}


UA_Item_ValueKey(kind) {
    return kind = "ua_action" ? "action" : InStr("|run|command|app_launch|app_switch|app_open|", "|" kind "|") ? "target" : (kind = "send" || kind = "shortcut") ? "keys" : kind = "text" ? "text" : kind = "function" ? "function" : kind = "provider" ? "provider" : ""
}
