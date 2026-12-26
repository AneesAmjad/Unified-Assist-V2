; Shared native launch, switch and foreground shortcut actions.
; App targets are executable names or paths, never persistent PIDs.
UA_App_ExeName(target) {
    target := Trim(target, ' "`t`r`n')
    if target = ""
        throw ValueError("Select an executable name or path.")
    SplitPath(target, &name)
    if !InStr(name, ".") && !InStr(target, "\") && !InStr(target, "/")
        name .= ".exe"
    return name
}

UA_App_FindWindow(target) {
    global UA_Provider_MRUWindows
    target := Trim(target, ' "`t`r`n')
    name := StrLower(UA_App_ExeName(target))
    pathMatch := InStr(target, "\") || InStr(target, "/")
    candidates := []
    if IsSet(UA_Provider_MRUWindows) {
        for hwnd in UA_Provider_MRUWindows
            candidates.Push(hwnd)
    }
    for hwnd in WinGetList()
        candidates.Push(hwnd)
    seen := Map()
    for hwnd in candidates {
        if seen.Has(hwnd)
            continue
        seen[hwnd] := true
        try {
            if !WinExist("ahk_id " hwnd) || !DllCall("IsWindowVisible", "Ptr", hwnd)
                continue
            if WinGetTitle("ahk_id " hwnd) = ""
                continue
            cloaked := 0
            try DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Int*", &cloaked, "UInt", 4)
            if cloaked || StrLower(WinGetProcessName("ahk_id " hwnd)) != name
                continue
            if pathMatch && StrLower(WinGetProcessPath("ahk_id " hwnd)) != StrLower(target)
                continue
            return hwnd
        }
    }
    return 0
}

UA_App_Run(target) {
    target := Trim(target)
    if target = ""
        throw ValueError("An executable target is required.")
    if !InStr(target, "\") && !InStr(target, "/") && !InStr(target, ".")
        target .= ".exe"
    return Run(InStr(target, " ") ? '"' target '"' : target)
}

UA_App_Invoke(item) {
    kind := item.Get("type", "")
    target := item.Get("target", "")
    if kind != "app_launch" {
        hwnd := UA_App_FindWindow(target)
        if hwnd {
            if WinGetMinMax("ahk_id " hwnd) = -1
                WinRestore("ahk_id " hwnd)
            WinActivate("ahk_id " hwnd)
            return true
        }
        if kind = "app_switch"
            return UA_Item_Notify("Application is not running: " target)
    }
    return UA_App_Run(target)
}

UA_Shortcut_Normalize(keys) {
    ; Accept human-friendly Ctrl+Shift+T as well as AHK's ^+t notation.
    ; Prevent the common failure where Send("Ctrl+H") simply types text.
    keys := Trim(keys)
    if keys = ""
        throw ValueError("Choose a keyboard shortcut.")
    if RegExMatch(keys, "^[\^\!\+#].+") || InStr(keys, "{")
        return keys  ; Existing AutoHotkey Send syntax remains supported.
    tokens := StrSplit(keys, "+")
    if tokens.Length < 1
        throw ValueError("Invalid keyboard shortcut: " keys)
    modifiers := "", key := ""
    for index, token in tokens {
        token := StrLower(Trim(token))
        if token = "ctrl" || token = "control" {
            if !InStr(modifiers, "^")
                modifiers .= "^"
        } else if token = "alt" {
            if !InStr(modifiers, "!")
                modifiers .= "!"
        } else if token = "shift" {
            if !InStr(modifiers, "+")
                modifiers .= "+"
        } else if token = "win" || token = "windows" || token = "meta" {
            if !InStr(modifiers, "#")
                modifiers .= "#"
        } else if index != tokens.Length || key != ""
            throw ValueError("Invalid shortcut. Use Ctrl+H or ^h.")
        else
            key := token
    }
    if key = "" || key = "ctrl" || key = "alt" || key = "shift" || key = "win"
        throw ValueError("Shortcut needs a key such as Ctrl+H or F5.")
    if StrLen(key) = 1 {
        if !RegExMatch(key, "^[a-z0-9]$")
            throw ValueError("For punctuation use AutoHotkey Send syntax.")
        return modifiers key
    }
    aliases := Map("escape", "Esc", "esc", "Esc", "return", "Enter",
        "enter", "Enter", "tab", "Tab", "space", "Space",
        "backspace", "Backspace", "delete", "Delete", "del", "Delete",
        "insert", "Insert", "ins", "Insert", "home", "Home", "end", "End",
        "pageup", "PgUp", "pgup", "PgUp", "pagedown", "PgDn", "pgdn", "PgDn",
        "up", "Up", "down", "Down", "left", "Left", "right", "Right",
        "appskey", "AppsKey", "printscreen", "PrintScreen")
    if aliases.Has(key)
        return modifiers "{" aliases[key] "}"
    if RegExMatch(key, "^f(?:[1-9]|1[0-9]|2[0-4])$")
        return modifiers "{" StrUpper(key) "}"
    throw ValueError("Unknown key '" key "'. Use Ctrl+H, Ctrl+Shift+T or AutoHotkey syntax.")
}

UA_Shortcut_Send(keys, context) {
    hwnd := context.Get("hwnd", 0)
    pid := context.Get("pid", 0)
    if !hwnd || !pid || !WinExist("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != pid
        return UA_Item_Notify("The original window is no longer available.")
    if WinGetMinMax("ahk_id " hwnd) = -1
        WinRestore("ahk_id " hwnd)
    WinActivate("ahk_id " hwnd)
    if !WinWaitActive("ahk_id " hwnd, , 1)
        return UA_Item_Notify("Could not focus the target window.")
    Send(UA_Shortcut_Normalize(keys))
    return true
}

UA_Shortcut_SendText(text, context) {
    ; Literal text entry is a distinct action, not a keyboard shortcut.
    hwnd := context.Get("hwnd", 0), pid := context.Get("pid", 0)
    if !hwnd || !pid || !WinExist("ahk_id " hwnd)
        || WinGetPID("ahk_id " hwnd) != pid
        return UA_Item_Notify("The original window is no longer available.")
    if WinGetMinMax("ahk_id " hwnd) = -1
        WinRestore("ahk_id " hwnd)
    WinActivate("ahk_id " hwnd)
    if !WinWaitActive("ahk_id " hwnd, , 1)
        return UA_Item_Notify("Could not focus the target window.")
    SendText(text)
    return true
}

UA_Window_LastUsed(*) {
    active := WinExist("A")
    for item in UA_Provider_GetRecentWindows(active) {
        args := item.Get("args", [])
        if args.Length >= 2 && WinExist("ahk_id " args[1]) && WinGetPID("ahk_id " args[1]) = args[2] {
            if WinGetMinMax("ahk_id " args[1]) = -1
                WinRestore("ahk_id " args[1])
            WinActivate("ahk_id " args[1])
            return true
        }
    }
    return false
}

; These are native task-switcher keystrokes, not a persistent browser-like history cursor.
UA_Window_Tab(reverse := false) {
    Send(reverse ? "!+{Tab}" : "!{Tab}")
    return true
}


UA_App_RecoveryNotice(message) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -2800)
}

UA_App_OpenResourceMonitor() {
    directory := A_WinDir (A_Is64bitOS && A_PtrSize = 4 ? "\Sysnative\" : "\System32\")
    Run('"' directory 'resmon.exe"')
    return true
}

UA_App_RestartExplorer() {
    ; Never relaunch the interactive desktop shell from an elevated script.
    if A_IsAdmin
        throw Error("Restart Explorer requires Unified Assist to run without administrator elevation.")
    shell := DllCall("user32\GetShellWindow", "Ptr")
    if shell {
        target := UA_App_OpenWindowProcess(shell, 0, "explorer.exe", true, true)
        try {
            UA_App_TerminateProcess(target)
            if DllCall("kernel32\WaitForSingleObject", "Ptr", target["handle"], "UInt", 3000, "UInt") != 0
                throw Error("Explorer did not exit; no duplicate shell was launched.")
        } finally {
            UA_App_CloseProcessTarget(target)
        }
        ; Windows normally restarts its own shell. Give it a bounded chance
        ; to do so before requesting a new shell.
        deadline := A_TickCount + 1500
        while !DllCall("user32\GetShellWindow", "Ptr") && A_TickCount < deadline
            Sleep(100)
    }
    if !DllCall("user32\GetShellWindow", "Ptr")
        Run('"' A_WinDir '\explorer.exe"')
    deadline := A_TickCount + 5000
    while !DllCall("user32\GetShellWindow", "Ptr") && A_TickCount < deadline
        Sleep(100)
    if !DllCall("user32\GetShellWindow", "Ptr")
        throw Error("Explorer restart was requested but the desktop shell did not return.")
    UA_App_RecoveryNotice("Windows Explorer is available.")
    return true
}
