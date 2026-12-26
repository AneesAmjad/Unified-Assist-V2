;=======================================================================
; EXPLORER CONTEXT MENU
; Middle-click on an empty Explorer area invokes the background
; context-menu item "Go to..." by NAME via Win32 menu APIs, instead of
; sending a mnemonic key. Newly installed programs that add or reorder
; context-menu items can no longer break the action.
;=======================================================================

UA_ECM_MButton() {
    context := UA_Diag_Context(0, true)
    ; Open the Explorer background context menu at the cursor.
    Send("+{Click Right}")

    ; Poll for the popup menu window instead of relying on activation.
    UA_ECM_hwnd := 0
    Loop 40 {
        UA_ECM_hwnd := WinExist("ahk_class #32768")
        if UA_ECM_hwnd
            break
        Sleep(25)
    }
    if !UA_ECM_hwnd {
        UA_Diag_Record("Explorer Context Menu", "Invoke Go to...", "Explorer did not open a classic context menu within one second.", UA_ECM_MButton, context)
        return false
    }
    ; Shell extensions can populate their menu entries asynchronously.
    Loop 20 {
        if !WinExist("ahk_id " UA_ECM_hwnd) {
            UA_Diag_Record("Explorer Context Menu", "Invoke Go to...", "The context menu closed before Go to... could be selected.", UA_ECM_MButton, context)
            return false
        }
        if UA_ECM_InvokeMenuText("Go to", UA_ECM_hwnd)
            return true
        Sleep(25)
    }
    ; Leave the menu open if the item is missing. Sending mnemonic keys here
    ; can activate Group by, Sort by or another unrelated command.
    UA_Diag_Record("Explorer Context Menu", "Invoke Go to...", "The menu opened, but Go to... was missing, disabled, or could not be clicked.", UA_ECM_MButton, context)
    return false
}

; Finds a top-level item of the open classic context menu by its visible
; text (case, mnemonics and trailing ellipsis ignored) and clicks it at its
; screen position. Returns true on success.
UA_ECM_InvokeMenuText(target, menuHwnd) {
    ; GetMenu retrieves a window's menu bar, not a #32768 popup's menu.
    ; MN_GETHMENU retrieves the HMENU belonging to the popup itself.
    hMenu := DllCall("SendMessageW", "ptr", menuHwnd, "uint", 0x01E1,
        "ptr", 0, "ptr", 0, "ptr")
    if !hMenu
        return false

    count := DllCall("GetMenuItemCount", "ptr", hMenu, "int")
    UA_ECM_buf := Buffer(520, 0)
    UA_ECM_t := StrLower(target)
    Loop count {
        UA_ECM_idx := A_Index - 1
        UA_ECM_len := DllCall("GetMenuStringW", "ptr", hMenu, "uint", UA_ECM_idx, "ptr", UA_ECM_buf, "int", UA_ECM_buf.Size // 2, "uint", 0x400)  ; MF_BYPOSITION
        if !UA_ECM_len
            continue
        UA_ECM_text := StrLower(StrReplace(StrGet(UA_ECM_buf, UA_ECM_len, "UTF-16"), "&", ""))
        UA_ECM_text := Trim(RegExReplace(UA_ECM_text, "(?:\.{3}|\x{2026})\s*$", ""))
        if (UA_ECM_text = UA_ECM_t) {
            state := DllCall("GetMenuState", "ptr", hMenu, "uint", UA_ECM_idx, "uint", 0x400, "uint")
            if (state = 0xFFFFFFFF || (state & 0x13))  ; disabled, grayed or submenu
                return false
            UA_ECM_rect := Buffer(16)
            if DllCall("GetMenuItemRect", "ptr", menuHwnd, "ptr", hMenu, "uint", UA_ECM_idx, "ptr", UA_ECM_rect) {
                UA_ECM_x := NumGet(UA_ECM_rect, 0, "int") + (NumGet(UA_ECM_rect, 8, "int") - NumGet(UA_ECM_rect, 0, "int")) // 2
                UA_ECM_y := NumGet(UA_ECM_rect, 4, "int") + (NumGet(UA_ECM_rect, 12, "int") - NumGet(UA_ECM_rect, 4, "int")) // 2
                previousMode := A_CoordModeMouse
                CoordMode("Mouse", "Screen")
                try Click(UA_ECM_x, UA_ECM_y)
                finally CoordMode("Mouse", previousMode)
                return true
            }
        }
    }
    return false
}


;=======================================================================
; OPTIONAL WINDOWS EXPLORER REGISTRY INTEGRATION
; Classic Windows shell submenu (Windows 11: Show more options).
; Installed only on explicit request; current-user registry, no admin.
; Uses a small one-shot AHK bridge to dispatch into the running instance.
;=======================================================================

UA_ECM_ShellMenus() {
    prefix := "HKCU\Software\Classes\"
    uaShellMenus := [
        Map("root", prefix "*\shell\UnifiedAssist", "context", "file",
            "verbs", [
                ["01_Shelf", "Add to Shelf", "shelf"],
                ["02_QueueCopy", "Queue Copy", "queue-copy"],
                ["03_QueueMove", "Queue Move", "queue-move"],
                ["04_CreateMove", "Create Folder && Move Selection...", "create-move"],
                ["05_MoveExisting", "Move to Existing Folder...", "move-existing"],
                ["06_CopyNames", "Copy File Names", "copy-names"],
                ["23_Rename", "Translate Names...", "rename-translate"],
                ["20_Rename", "Smart Rename...", "rename-all"],
                ["22_Rename", "Simplify Names...", "rename-simplify"],
                ["24_Rename", "Find && Replace...", "rename-replace"],
                ["25_Rename", "Rename from CSV...", "rename-csv"],
                ["30_Utility", "Change File Properties...", "file-properties"],
                ["40_Utility", "Copy File Information...", "copy-file-info"],
                ["39_Utility", "Advanced File Selection...", "advanced-file-selection"],
                ["33_Utility", "Find Duplicate Files...", "duplicate-files"],
                ["34_Utility", "Calculate / Verify Checksum...", "file-checksum"],
                ["35_Utility", "Copy File Content", "copy-file-content"],
                ["36_Utility", "Split File...", "split-file"],
                ["37_Utility", "Join File Parts...", "join-file"],
                ["18_HardLinks", "Find Hard Links...", "link-hardnames"],
                ["11_LinkPick", "Pick Link Source", "link-pick"],
                ["12_LinkInspect", "Inspect Links...", "link-inspect"],
                ["15_LinkOpen", "Open Link Target", "link-open"],
                ["16_LinkCopy", "Copy Link Target", "link-copy"],
                ["17_LinkRepair", "Repair Link...", "link-repair"]
            ]),
        Map("root", prefix "Directory\shell\UnifiedAssist", "context", "folder",
            "verbs", [
                ["01_Shelf", "Add to Shelf", "shelf"],
                ["02_QueueCopy", "Queue Copy", "queue-copy"],
                ["03_QueueMove", "Queue Move", "queue-move"],
                ["04_Simplify", "Simplify Structure / Ungroup Levels...", "simplify"],
                ["05_Unpack", "Unpack Folder Contents", "unpack"],
                ["06_Tree", "Show Folder Tree", "tree"],
                ["07_CreateMove", "Create Folder && Move Selection...", "create-move"],
                ["08_MoveExisting", "Move to Existing Folder...", "move-existing"],
                ["09_CopyNames", "Copy File Names", "copy-names"],
                ["10_PasteAsFile", "Paste as File", "paste-as-file"],
                ["11_GitSync", "Git Sync...", "git-sync"],
                ["23_Rename", "Translate Names...", "rename-translate"],
                ["20_Rename", "Smart Rename...", "rename-all"],
                ["22_Rename", "Simplify Names...", "rename-simplify"],
                ["24_Rename", "Find && Replace...", "rename-replace"],
                ["25_Rename", "Rename from CSV...", "rename-csv"],
                ["30_Utility", "Change File Properties...", "file-properties"],
                ["40_Utility", "Copy File Information...", "copy-file-info"],
                ["31_Utility", "Analyze Folder Sizes...", "folder-sizes"],
                ["38_Utility", "Compare Folders...", "compare-folders"],
                ["41_Utility", "Folder Templates / Clone Structure...", "folder-templates"],
                ["39_Utility", "Advanced File Selection...", "advanced-file-selection"],
                ["32_Utility", "Find Empty Folders...", "empty-folders"],
                ["33_Utility", "Find Duplicate Files...", "duplicate-files"],
                ["11_LinkPick", "Pick Link Source", "link-pick"],
                ["12_LinkInspect", "Inspect Links...", "link-inspect"],
                ["15_LinkOpen", "Open Link Target", "link-open"],
                ["16_LinkCopy", "Copy Link Target", "link-copy"],
                ["17_LinkRepair", "Repair Link...", "link-repair"],
                ["13_LinkPaste", "Paste as Link...", "link-paste"],
                ["14_Transfer", "Advanced File Transfer / Presets...", "advanced-transfer"]
            ]),
        Map("root", prefix "Directory\Background\shell\UnifiedAssist", "context", "background",
            "verbs", [
                ["01_PasteQueue", "Paste Queued Files Here", "paste-queue"],
                ["02_PasteAsFile", "Paste as File", "paste-as-file"],
                ["03_GitSync", "Git Sync...", "git-sync"],
                ["03_LinkPaste", "Paste as Link...", "link-paste"],
                ["31_Utility", "Analyze Folder Sizes...", "folder-sizes"],
                ["38_Utility", "Compare Folders...", "compare-folders"],
                ["41_Utility", "Folder Templates / Clone Structure...", "folder-templates"],
                ["39_Utility", "Advanced File Selection...", "advanced-file-selection"],
                ["32_Utility", "Find Empty Folders...", "empty-folders"],
                ["33_Utility", "Find Duplicate Files...", "duplicate-files"],
                ["04_Transfer", "Advanced File Transfer / Presets...", "advanced-transfer"]
            ])
    ]
    UA_TriageAI_AppendShellVerbs(uaShellMenus)
    return uaShellMenus
}

UA_ECM_RemoveRetiredRenameVerb() {
    changed := false
    for root in ["HKCU\Software\Classes\*\shell\UnifiedAssist", "HKCU\Software\Classes\Directory\shell\UnifiedAssist"] {
        key := root "\shell\21_Rename"
        ; Remove only our exact legacy verb, never unrelated registrations.
        if RegRead(key, "MUIVerb", "") != "Clean Names"
            continue
        try {
            RegDeleteKey(key)
            changed := true
        } catch as err {
            UA_Diag_Record("Explorer Context Menu", "Remove retired Clean Names command", err)
        }
    }
    if changed
        UA_ECM_ShellRefresh()
}

UA_ECM_ShellRefresh() {
    ; Notify Explorer that per-user file associations have changed.
    DllCall("Shell32\SHChangeNotify", "Int", 0x08000000, "UInt", 0, "Ptr", 0, "Ptr", 0)
}

UA_ECM_ShellRemove(showNotice := true, *) {
    failures := []
    for shellEntry in UA_ECM_ShellMenus() {
        try RegDeleteKey(shellEntry["root"])
        catch as err {
            ; Missing registrations are expected; report actual failures only.
            if RegRead(shellEntry["root"], "MUIVerb", "") = "Unified Assist"
                failures.Push(shellEntry["root"] ": " err.Message)
        }
    }
    UA_ECM_ShellRefresh()
    if showNotice {
        if failures.Length
            MsgBox("Some Explorer registrations could not be removed:" Chr(10)
                . UA_UnpackJoin(failures), "Unified Assist Explorer menu", 48)
        else
            MsgBox("Unified Assist commands were removed from the Explorer menu.",
                "Unified Assist Explorer menu")
    }
    return !failures.Length
}

; Resolve stock icon locations on this Windows installation, rather than
; hard-coding resource indices that differ across Windows releases.
UA_ECM_StockIcon(uaIconId) {
    static uaIcons := Map()
    if uaIcons.Has(uaIconId)
        return uaIcons[uaIconId]
    uaHandleOffset := A_PtrSize = 8 ? 8 : 4
    uaPathOffset := uaHandleOffset + A_PtrSize + 8
    uaIconInfo := Buffer(A_PtrSize = 8 ? 544 : 536, 0)
    NumPut("uint", uaIconInfo.Size, uaIconInfo)
    uaIconLocation := ""
    try {
        if DllCall("Shell32\SHGetStockIconInfo", "int", uaIconId, "uint", 0, "ptr", uaIconInfo, "int") = 0 {
            uaResourcePath := StrGet(uaIconInfo.Ptr + uaPathOffset, 260, "UTF-16")
            if uaResourcePath != ""
                uaIconLocation := Chr(34) uaResourcePath Chr(34) "," NumGet(uaIconInfo, uaPathOffset - 4, "int")
        }
    }
    uaIcons[uaIconId] := uaIconLocation
    return uaIconLocation
}

UA_ECM_VerbIcon(uaVerb) {
    switch uaVerb {
        case "queue-copy", "copy-file-info", "copy-names", "copy-file-content", "paste-as-file", "paste-queue", "link-copy":
            return UA_ECM_StockIcon(1)
        case "folder-templates", "shelf", "queue-move", "create-move", "move-existing", "simplify", "unpack", "tree", "link-open":
            return UA_ECM_StockIcon(4)
        case "folder-sizes", "advanced-transfer":
            return UA_ECM_StockIcon(8)
        case "compare-folders", "advanced-file-selection", "empty-folders", "duplicate-files", "link-inspect", "link-hardnames", "file-checksum":
            return UA_ECM_StockIcon(22)
        case "link-pick", "link-paste", "link-repair":
            return UA_ECM_StockIcon(29)
        case "file-properties":
            return UA_ECM_StockIcon(0)
        case "split-file", "join-file":
            return UA_ECM_StockIcon(1)
        default:
            return UA_ECM_StockIcon(83)
    }
}

UA_ECM_ShellInstall(*) {
    bridge := A_ScriptDir "\ExplorerShellBridge.ahk"
    if !FileExist(bridge) {
        MsgBox("ExplorerShellBridge.ahk is missing from the Unified Assist folder.",
            "Unified Assist Explorer menu", 48)
        return
    }
    quote := Chr(34)
    try {
        uaMenuLayout := UA_ECM_LoadLayout()
        ; Check ownership before rebuilding any of our three registered roots.
        for shellEntry in UA_ECM_ShellMenus() {
            root := shellEntry["root"]
            if UA_ECM_RootExists(root) && RegRead(root, "MUIVerb", "") != "Unified Assist"
                throw Error("Unrecognized existing menu registration: " root)
        }
        for shellEntry in UA_ECM_ShellMenus() {
            root := shellEntry["root"]
            if RegRead(root, "MUIVerb", "") = "Unified Assist"
                RegDeleteKey(root)
            uaMenuVerbs := UA_ECM_OrderedVerbs(shellEntry, uaMenuLayout)
            if !uaMenuVerbs.Length
                continue
            RegCreateKey(root)
            RegWrite("Unified Assist", "REG_SZ", root, "MUIVerb")
            ; Icon failures must not prevent command installation.
            try RegWrite(quote A_AhkPath quote ",0", "REG_SZ", root, "Icon")
            ; Empty SubCommands value means the local shell subkeys form a cascade.
            RegWrite("", "REG_SZ", root, "SubCommands")
            if shellEntry["context"] != "background"
                RegWrite("Player", "REG_SZ", root, "MultiSelectModel")
            arg := shellEntry["context"] = "background" ? "%V" : "%1"
            for uaMenuIndex, uaMenuItem in uaMenuVerbs {
                verb := uaMenuItem.verb
                key := root "\shell\" Format("{:03}", uaMenuIndex) "_" verb[3]
                RegCreateKey(key "\command")
                RegWrite(verb[2], "REG_SZ", key, "MUIVerb")
                ; ECF_SEPARATORAFTER: separator follows a real cascade command.
                if uaMenuItem.dividerAfter
                    RegWrite(0x40, "REG_DWORD", key, "CommandFlags")
                try {
                    uaVerbIcon := UA_ECM_VerbIcon(verb[3])
                    if uaVerbIcon != ""
                        RegWrite(uaVerbIcon, "REG_SZ", key, "Icon")
                }
                if shellEntry["context"] != "background"
                    RegWrite((UA_TriageAI_IsAction(verb[3]) || verb[3] = "paste-as-file" || verb[3] = "link-paste" || verb[3] = "advanced-transfer" || RegExMatch(verb[3], "^(link-(open|copy|repair|hardnames)|copy-file-content|split-file|join-file)$")) ? "Single" : "Player",
                        "REG_SZ", key, "MultiSelectModel")
                RegWrite(quote A_AhkPath quote " " quote bridge quote " " verb[3]
                    . " " quote arg quote, "REG_SZ", key "\command")
            }
        }
        UA_ECM_ShellRefresh()
        MsgBox("Explorer commands installed for the current Windows user."
            . Chr(10) "On Windows 11, right-click and choose Show more options."
            . Chr(10) "Multiple selected files or folders are processed together (up to 100).",
            "Unified Assist Explorer menu")
    } catch as err {
        UA_ECM_ShellRefresh()
        MsgBox("Could not install the Explorer menu: " err.Message,
            "Unified Assist Explorer menu", 48)
    }
}

; Explorer invokes a classic static verb once per selected item. Coalesce those
; calls by command, then invoke the existing operation
; once for the complete unique selection. No file paths are sent through
; clipboard or a temporary on-disk queue.
global UA_ECM_ShellPending := Map()

UA_ECM_ShellInit() {
    ; Never use PostMessage with WM_COPYDATA: its pointer is only valid while
    ; the sender waits. The receiver copies the payload before scheduling work.
    OnMessage(0x004A, UA_ECM_ShellReceive)
    UA_ECM_RemoveRetiredRenameVerb()
}

UA_ECM_ShellReceive(wParam, lParam, msg, hwnd) {
    if hwnd != A_ScriptHwnd || !lParam
        return 0
    marker := NumGet(lParam, 0, "UPtr")
    if marker = 0x55414155
        return UA_Auto_ScheduledReceive(wParam, lParam)
    if marker != 0x55414543
        return 0
    size := NumGet(lParam, A_PtrSize, "UInt")
    source := NumGet(lParam, 2 * A_PtrSize, "Ptr")
    if !source || size < 6 || size > 65536 || Mod(size, 2)
        return 0
    message := RTrim(StrGet(source, size // 2, "UTF-16"), Chr(0))
    split := InStr(message, Chr(10))
    if !split
        return 0
    action := SubStr(message, 1, split - 1)
    path := SubStr(message, split + 1)
    if !UA_ECM_ShellAllowed(action, path)
        return 0
    UA_ECM_ShellQueue(action, path)
    return 1
}

UA_ECM_ShellAllowed(action, path) {
    if !FileExist(path) && !(RegExMatch(action, "^link-(inspect|open|copy|repair)$") && UA_FL_Attributes(path) != 0xFFFFFFFF)
        return false
    folder := !!DirExist(path)
    if UA_TriageAI_IsAction(action)
        return folder
    switch action {
        case "shelf", "queue-copy", "queue-move", "create-move", "move-existing", "copy-names", "copy-file-info", "advanced-file-selection", "file-properties", "duplicate-files", "link-pick", "link-inspect", "link-open", "link-copy", "link-repair", "link-hardnames":
            return true
        case "rename-all", "rename-clean", "rename-simplify", "rename-translate", "rename-replace", "rename-csv":
            return true
        case "file-checksum", "copy-file-content", "split-file", "join-file":
            return !folder
        case "folder-sizes", "empty-folders", "compare-folders", "folder-templates":
            return folder
        case "simplify", "unpack", "tree", "paste-queue", "paste-as-file", "link-paste", "advanced-transfer", "git-sync":
            return folder
    }
    return false
}

UA_ECM_ShellQueue(action, path) {
    global UA_ECM_ShellPending
    if action = "paste-queue" {
        SetTimer(UA_ECM_ShellDispatch.Bind(action, [path]), -1)
        return
    }

    ; One batch per action also handles selections from Explorer search
    ; results where the chosen items have different parent directories.
    key := action
    if !UA_ECM_ShellPending.Has(key) {
        UA_ECM_ShellPending[key] := Map(
            "action", action, "paths", [], "seen", Map(), "timer", 0)
    }
    batch := UA_ECM_ShellPending[key]
    normalized := StrLower(path)
    if !batch["seen"].Has(normalized) {
        if batch["paths"].Length >= 100
            return
        batch["seen"][normalized] := true
        batch["paths"].Push(path)
    }

    ; Keep gathering while Explorer's per-file process launches are arriving.
    ; Restarting this one-shot timer avoids multiple dialogs or batch operations.
    if IsObject(batch["timer"])
        SetTimer(batch["timer"], 0)
    batch["timer"] := UA_ECM_ShellFlush.Bind(key)
    SetTimer(batch["timer"], -900)
}

UA_ECM_ShellFlush(key) {
    global UA_ECM_ShellPending
    if !UA_ECM_ShellPending.Has(key)
        return
    batch := UA_ECM_ShellPending[key]
    UA_ECM_ShellPending.Delete(key)
    if batch["paths"].Length
        UA_ECM_ShellDispatch(batch["action"], batch["paths"])
}

UA_ECM_ShellDispatch(action, paths) {
    if !UA_ModuleEnabled("Explorer Context Menu") || !paths.Length
        return
    try {
        if UA_TriageAI_IsAction(action) {
            if paths.Length != 1 {
                MsgBox("Choose one folder for AI triage.", "Unified Assist Explorer menu", 48)
                return
            }
            UA_TriageAI_Launch(action, 0, paths[1])
        } else if action = "shelf" {
            if UA_ModuleEnabled("Shelf") {
                for path in paths
                    UA_Shelf_AddPath(path, false)
                UA_Shelf_Save()
                UA_Shelf_Populate()
            }
        } else if action = "queue-copy" || action = "queue-move" {
            if UA_ModuleEnabled("Clipboard Queue")
                UA_AddToQueue(action = "queue-copy" ? "copy" : "cut", paths)
        } else if action = "paste-queue" {
            if UA_ModuleEnabled("Clipboard Queue")
                UA_PasteQueue(paths[1])
        } else if action = "paste-as-file" {
            ; A clipboard paste has exactly one destination, not one copy per
            ; selected folder. A single-selected folder or blank-area menu
            ; both supply their own explicit destination path.
            if paths.Length != 1 {
                MsgBox("Choose a single destination folder for Paste as File.",
                    "Unified Assist Explorer menu", 48)
                return
            }
            UA_Desktop_SaveClipboardAsFile(paths[1])
        } else if RegExMatch(action, "^(copy-file-info|folder-templates|compare-folders|advanced-file-selection|file-properties|folder-sizes|empty-folders|duplicate-files|file-checksum|copy-file-content|split-file|join-file)$") {
            if !UA_ModuleEnabled("Folder Management")
                return
            switch action {
                case "copy-file-info":
                    UA_FU_CopyInfo(0, paths)
                case "folder-templates":
                    UA_FU_Open("structure", 0, paths)
                case "compare-folders":
                    UA_FU_Open("compare", 0, paths)
                case "advanced-file-selection":
                    UA_FU_Open("select", 0, paths)
                case "file-properties":
                    UA_FU_Properties(0, paths)
                case "folder-sizes":
                    UA_FU_Open("sizes", 0, paths)
                case "empty-folders":
                    UA_FU_Open("empty", 0, paths)
                case "duplicate-files":
                    UA_FU_Open("duplicates", 0, paths)
                case "file-checksum":
                    UA_FU_Open("hash", 0, paths)
                case "copy-file-content":
                    UA_FU_CopyContent(0, paths)
                case "split-file":
                    UA_FU_Open("split", 0, paths)
                case "join-file":
                    UA_FU_Open("join", 0, paths)
            }
        } else if action = "link-pick" {
            if UA_ModuleEnabled("Folder Management")
                UA_FL_Pick(0, paths)
        } else if action = "link-inspect" {
            if UA_ModuleEnabled("Folder Management")
                UA_FL_Inspect(0, paths)
        } else if RegExMatch(action, "^link-(open|copy|repair|hardnames)$") {
            if !UA_ModuleEnabled("Folder Management")
                return
            if paths.Length != 1 {
                MsgBox("Choose one link or file.", "Unified Assist Explorer menu", 48)
                return
            }
            if action = "link-repair"
                UA_FL_Repair(paths[1])
            else if action = "link-hardnames"
                UA_FL_ShowHardLinks(paths[1])
            else
                UA_FL_TargetAction(paths[1], action = "link-copy")
        } else if action = "link-paste" || action = "advanced-transfer" {
            if !UA_ModuleEnabled("Folder Management")
                return
            if paths.Length != 1 {
                MsgBox("Choose a single folder.", "Unified Assist Explorer menu", 48)
                return
            }
            if action = "link-paste"
                UA_FL_Paste(paths[1])
            else
                UA_FT_Open(0, paths)
        } else if action = "create-move" {
            if UA_ModuleEnabled("Folder Management")
                UA_createAndMove(paths)
        } else if action = "move-existing" {
            if UA_ModuleEnabled("Folder Management")
                UA_moveToExistingFolder(paths)
        } else if action = "copy-names" {
            names := []
            for itemPath in paths {
                SplitPath(itemPath, &itemName)
                if itemName != ""
                    names.Push(itemName)
            }
            if names.Length {
                A_Clipboard := UA_UnpackJoin(names)
                TrayTip("Unified Assist", "Copied " names.Length " file/folder name(s).")
            }
        } else if RegExMatch(action, "^rename-(all|clean|simplify|translate|replace|csv)$") {
            if UA_ModuleEnabled("Folder Management")
                UA_SR_Open(SubStr(action, 8), 0, paths)
        } else if action = "simplify" {
            if UA_ModuleEnabled("Folder Management")
                UA_SimplifyStructure(0, paths)
        } else if action = "unpack" {
            if UA_ModuleEnabled("Folder Management")
                UA_unpackFolder(paths)
        } else if action = "tree" {
            if UA_ModuleEnabled("Tree View")
                UA_ShowTreeStructure(paths)
        } else if action = "git-sync" {
            UA_GS_SyncFolders(paths)
        }
    } catch as err {
        UA_Diag_Record("Explorer Context Menu", action " (" paths.Length " items)", err)
        MsgBox("Explorer command failed: " err.Message,
            "Unified Assist Explorer menu", 48)
    }
}


; Store only known verb IDs and order, independently per Explorer surface.
; Newly introduced verbs appear at the end, enabled by default.
UA_ECM_RootExists(uaRoot) {
    uaRegHandle := 0
    uaRegCode := DllCall("Advapi32\RegOpenKeyExW", "ptr", -2147483647, "wstr", SubStr(uaRoot, 6),
        "uint", 0, "uint", 0x20019, "ptr*", &uaRegHandle, "int")
    if uaRegCode = 0 {
        DllCall("Advapi32\RegCloseKey", "ptr", uaRegHandle)
        return true
    }
    if uaRegCode = 2 || uaRegCode = 3
        return false
    throw Error("Could not inspect Explorer registry key: " uaRoot " (" uaRegCode ")")
}

UA_ECM_LoadLayout() {
    uaLayoutPath := UA_GetConfigPath("ExplorerMenuLayout.json")
    if !FileExist(uaLayoutPath)
        return Map()
    uaLayout := Json.parse(FileRead(uaLayoutPath, "UTF-8"), false, true)
    if !(uaLayout is Map)
        throw Error("Invalid Explorer menu layout. Restore defaults from Customize.")
    return uaLayout
}

UA_ECM_LayoutRows(uaShellEntry, uaLayout) {
    uaKnown := Map(), uaSeen := Map(), uaRows := []
    for uaVerb in uaShellEntry["verbs"]
        uaKnown[uaVerb[3]] := uaVerb
    uaSaved := uaLayout.Get(uaShellEntry["context"], [])
    if !(uaSaved is Array)
        throw Error("Invalid saved Explorer menu layout.")
    for uaEntry in uaSaved {
        if !(uaEntry is Map)
            throw Error("Invalid Explorer menu entry.")
        uaId := uaEntry.Get("id", "")
        if uaId = "__divider" {
            uaRows.Push({verb:["", "──────── Divider ────────", "__divider"], enabled:!!uaEntry.Get("enabled", true)})
            continue
        }
        if uaKnown.Has(uaId) && !uaSeen.Has(uaId) {
            uaRows.Push({verb:uaKnown[uaId], enabled:!!uaEntry.Get("enabled", true)})
            uaSeen[uaId] := true
        }
    }
    for uaVerb in uaShellEntry["verbs"] {
        if !uaSeen.Has(uaVerb[3])
            uaRows.Push({verb:uaVerb, enabled:uaVerb.Length < 4 || uaVerb[4]})
    }
    return uaRows
}

UA_ECM_OrderedVerbs(uaShellEntry, uaLayout) {
    uaResult := []
    uaDividerPending := false
    for uaEntry in UA_ECM_LayoutRows(uaShellEntry, uaLayout) {
        if !uaEntry.enabled
            continue
        if uaEntry.verb[3] = "__divider" {
            if uaResult.Length
                uaDividerPending := true
            continue
        }
        ; Collapse adjacent dividers, ignore leading/trailing dividers,
        ; and keep boundaries when intervening commands are hidden.
        if uaDividerPending && uaResult.Length
            uaResult[uaResult.Length].dividerAfter := true
        uaResult.Push({verb:uaEntry.verb, dividerAfter:false})
        uaDividerPending := false
    }
    return uaResult
}

UA_ECM_Customize(*) {
    uaMenus := UA_ECM_ShellMenus(), uaDraft := Map()
    try uaDraft := UA_ECM_LoadLayout()
    catch as uaErr {
        if MsgBox(uaErr.Message Chr(10) "Load default layout instead?", "Customize Explorer menu", "YesNo") != "Yes"
            return
    }
    uaMenuGui := Gui(, "Customize Explorer menu")
    Theme.ApplyWindow(uaMenuGui)
    uaMenuGui.Add("Text", "w560", "Uncheck to hide commands or dividers. Move rows to organize the menu.")
    uaContextCtrl := uaMenuGui.Add("DropDownList", "w560 Choose1", ["Selected files","Selected folders","Folder background"])
    uaList := uaMenuGui.Add("ListView", "w560 r17 Checked -Multi NoSortHdr", ["Command","Action ID"])
    uaList.ModifyCol(1, 380), uaList.ModifyCol(2, 155)
    uaMenuGui.Add("Button", "w100", "Move up").OnEvent("Click", (*) => MoveRow(-1))
    uaMenuGui.Add("Button", "x+8 w100", "Move down").OnEvent("Click", (*) => MoveRow(1))
    uaMenuGui.Add("Button", "x+8 w135", "Add divider").OnEvent("Click", (*) => InsertDivider())
    uaMenuGui.Add("Button", "x+8 w145", "Remove divider").OnEvent("Click", (*) => DeleteDivider())
    uaMenuGui.Add("Text", "xm w560", "Dividers are inserted after the selected row, or at the end if none is selected.")
    uaMenuGui.Add("Button", "xm w145", "Restore defaults").OnEvent("Click", (*) => RestoreLayout())
    uaMenuGui.Add("Button", "x+8 w160 Default", "Save and reinstall").OnEvent("Click", (*) => SaveLayout())
    uaMenuGui.Add("Button", "x+8 w100", "Cancel").OnEvent("Click", (*) => uaMenuGui.Destroy())
    uaCurrent := 1
    uaContextCtrl.OnEvent("Change", (*) => ChangeContext())
    PopulateRows()
    uaMenuGui.Show()
    Theme.ApplyControls(uaMenuGui)

    SaveCurrent() {
        uaSavedRows := []
        uaCheckedRows := Map(), uaCheckedRow := 0
        while (uaCheckedRow := uaList.GetNext(uaCheckedRow, "Checked"))
            uaCheckedRows[uaCheckedRow] := true
        Loop uaList.GetCount()
            uaSavedRows.Push(Map("id", uaList.GetText(A_Index, 2), "enabled", uaCheckedRows.Has(A_Index)))
        uaDraft[uaMenus[uaCurrent]["context"]] := uaSavedRows
    }
    PopulateRows() {
        uaList.Delete()
        for uaEntry in UA_ECM_LayoutRows(uaMenus[uaCurrent], uaDraft)
            uaList.Add(uaEntry.enabled ? "Check" : "", uaEntry.verb[2], uaEntry.verb[3])
    }
    ChangeContext() {
        SaveCurrent()
        uaCurrent := uaContextCtrl.Value
        PopulateRows()
    }
    MoveRow(uaDirection) {
        uaSelectedRow := uaList.GetNext()
        uaTargetRow := uaSelectedRow + uaDirection
        if !uaSelectedRow || uaTargetRow < 1 || uaTargetRow > uaList.GetCount()
            return
        SaveCurrent()
        uaSavedRows := uaDraft[uaMenus[uaCurrent]["context"]]
        uaTempEntry := uaSavedRows[uaSelectedRow]
        uaSavedRows[uaSelectedRow] := uaSavedRows[uaTargetRow]
        uaSavedRows[uaTargetRow] := uaTempEntry
        PopulateRows()
        uaList.Modify(uaTargetRow, "Select Focus Vis")
    }
    InsertDivider() {
        uaSelectedRow := uaList.GetNext()
        SaveCurrent()
        uaSavedRows := uaDraft[uaMenus[uaCurrent]["context"]]
        uaInsertAt := uaSelectedRow ? uaSelectedRow + 1 : uaSavedRows.Length + 1
        uaSavedRows.InsertAt(uaInsertAt, Map("id", "__divider", "enabled", true))
        PopulateRows()
        uaList.Modify(uaInsertAt, "Select Focus Vis")
    }
    DeleteDivider() {
        uaSelectedRow := uaList.GetNext()
        if !uaSelectedRow || uaList.GetText(uaSelectedRow, 2) != "__divider" {
            MsgBox("Select a divider row to remove.", "Customize Explorer menu", 48)
            return
        }
        SaveCurrent()
        uaSavedRows := uaDraft[uaMenus[uaCurrent]["context"]]
        uaSavedRows.RemoveAt(uaSelectedRow)
        PopulateRows()
        if uaSavedRows.Length
            uaList.Modify(Min(uaSelectedRow, uaSavedRows.Length), "Select Focus Vis")
    }
    RestoreLayout() {
        if MsgBox("Restore all three Explorer surfaces to their defaults?", "Restore menu", "YesNo") != "Yes"
            return
        uaDraft := Map()
        PopulateRows()
    }
    SaveLayout() {
        try {
            SaveCurrent()
            UA_Config_Write(UA_GetConfigPath("ExplorerMenuLayout.json"), uaDraft)
            uaMenuGui.Destroy()
            UA_ECM_ShellInstall()
        } catch as uaErr
            MsgBox(uaErr.Message, "Customize Explorer menu", 48)
    }
}
