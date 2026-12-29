;=======================================================================
; SHARED UTILITIES
; Cross-module service functions used by the host script and modules.
;=======================================================================

UA_RemoveToolTip() {
    global
    ToolTip()
    SetTimer(UA_RemoveToolTip,0)
return
}

UA_getSelectedFiles() {
    UA_selectedFiles := ""

    for UA_window in ComObject("Shell.Application").Windows {
        if (UA_window.HWND = WinActive("A")) {
            for UA_item in UA_window.Document.SelectedItems {
                UA_selectedFiles .= UA_item.Path . "`n"
            }
            break
        }
    }

    return RTrim(UA_selectedFiles, "`n")
}

UA_getCurrentExplorerPath() {
    UA_currentPath := ""

    try {
        for UA_window in ComObject("Shell.Application").Windows {
            if (UA_window.HWND = WinActive("A")) {
                UA_currentPath := UA_window.Document.Folder.Self.Path
                break
            }
        }
    } Catch Error as UA_e {
        ; Fallback method using clipboard
        UA_clipSaved := ClipboardAll()
        Send("^l")
        Sleep(100)
        Send("^c")
        Errorlevel := !ClipWait(1)
        UA_currentPath := A_Clipboard
        A_Clipboard := UA_clipSaved
        Send("{Escape}")
    }

    return UA_currentPath
}

UA_ToggleGroupByFileTypes() {
    UA_activeHwnd := WinActive("A")
    if (!UA_activeHwnd)
        return

    try {
        for UA_window in ComObject("Shell.Application").Windows {
            if (UA_window.HWND = UA_activeHwnd) {
                UA_doc := UA_window.Document
                try
                    UA_groupBy := UA_doc.GroupBy
                Catch
                    UA_groupBy := ""

                if (UA_groupBy = "System.ItemTypeText")
                    UA_doc.GroupBy := "System.Null"
                else
                    UA_doc.GroupBy := "System.ItemTypeText"
                return
            }
        }
    } Catch Error as UA_e {
        ; Fall back to keyboard navigation if COM access fails.
    }

    Send("!vg")
    Sleep(80)
    Send("t")
}

UA_ToLower(UA_text) {
    UA_out := ""
    UA_out := StrLower(UA_text)
    return UA_out
}

UA_MdIndentedBlock(UA_text) {
    UA_norm := StrReplace(UA_text, "`r`n", "`n")
    UA_norm := StrReplace(UA_norm, "`r", "`n")
    UA_norm := "    " . UA_norm
    UA_norm := StrReplace(UA_norm, "`n", "`n    ")
    return UA_norm . "`n"
}

UA_SaveFullScreenshot(UA_outPath) {
    try {
        exitCode := RunWait(UA_PS_WorkerCommand("screenshot", UA_outPath), , "Hide")
        return exitCode = 0 && !!FileExist(UA_outPath)
    } catch as err {
        UA_Diag_Record("Quick Capture Inbox", "PowerShell screenshot", err)
        return false
    }
}

; Saved settings live only in the user's Documents folder.
; Modules provide their own defaults when a settings file does not exist.
UA_GetConfigPath(FileName) {
    configDir := A_MyDocuments "\UnifiedAssist"
    if !DirExist(configDir)
        DirCreate(configDir)
    return configDir "\" FileName
}

UA_GetInboxDir() {
    return A_MyDocuments . "\UnifiedAssist\Inbox"
}


UA_Config_Write(path, value) {
    SplitPath(path, , &directory)
    if !DirExist(directory)
        DirCreate(directory)
    temp := path "." A_TickCount ".tmp"
    try {
        FileAppend(Json.stringify(value), temp, "UTF-8")
        FileMove(temp, path, true)
    } finally {
        if FileExist(temp)
            FileDelete(temp)
    }
}

; Capture the directory entry's identity, including links. Creation time guards
; against a deleted file's index being reused for a replacement.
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


; Clipboard exports default to the native Windows Desktop (including
; redirected/OneDrive desktops). Explorer may supply a destination folder.
; Preserve the existing timestamped, collision-avoiding filenames.
UA_Desktop_NextClipboardPath(kind, extension, destinationDir := "") {
    if destinationDir = ""
        destinationDir := A_Desktop
    if !DirExist(destinationDir)
        throw Error("Clipboard destination folder does not exist: " destinationDir)
    base := RTrim(destinationDir, "\") "\" kind "-" FormatTime(, "yyyy-MM-dd_HH-mm-ss")
        . "-" Format("{:03}", A_MSec)
    candidate := base "." extension
    suffix := 1
    while FileExist(candidate) {
        candidate := base "-" suffix "." extension
        suffix++
    }
    return candidate
}

UA_Desktop_ClipboardNotice(message) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -2500)
}

; Prefer the original PNG clipboard format, when available, so transparent
; images retain alpha rather than being flattened by a CF_BITMAP conversion.
UA_Desktop_WriteNativeClipboardPng(path) {
    pngClipboardFormat := DllCall("user32\RegisterClipboardFormatW", "Str", "PNG", "UInt")
    if !pngClipboardFormat || !DllCall("user32\IsClipboardFormatAvailable", "UInt", pngClipboardFormat, "Int")
        return false
    if !DllCall("user32\OpenClipboard", "Ptr", 0, "Int")
        throw Error("Clipboard is in use. Try again.")
    data := 0, locked := false
    try {
        data := DllCall("user32\GetClipboardData", "UInt", pngClipboardFormat, "Ptr")
        if !data
            return false
        length := DllCall("kernel32\GlobalSize", "Ptr", data, "UPtr")
        if length < 8 || length > 268435456
            return false
        ptr := DllCall("kernel32\GlobalLock", "Ptr", data, "Ptr")
        if !ptr
            return false
        locked := true
        ; PNG file signature (little-endian UInt64).
        if NumGet(ptr, 0, "UInt64") != 0x0A1A0A0D474E5089
            return false
        stream := FileOpen(path, "w")
        if !IsObject(stream)
            throw Error("Could not create PNG file.")
        try {
            if stream.RawWrite(ptr, length) != length
                throw Error("Could not write the complete PNG.")
        } finally
            stream.Close()
        return true
    } finally {
        if locked
            DllCall("kernel32\GlobalUnlock", "Ptr", data)
        DllCall("user32\CloseClipboard")
    }
}

; CF_BITMAP is owned by the clipboard; convert while it is open and NEVER
; DeleteObject() the borrowed handle. Our GDI+ bitmap has independent life.
UA_Desktop_WriteBitmapClipboardPng(path) {
    if !DllCall("user32\IsClipboardFormatAvailable", "UInt", 2, "Int")
        return false
    token := 0, image := 0
    try {
        token := Gdip_Startup()
        if !DllCall("user32\OpenClipboard", "Ptr", 0, "Int")
            throw Error("Clipboard is in use. Try again.")
        try {
            handle := DllCall("user32\GetClipboardData", "UInt", 2, "Ptr")
            if handle
                image := Gdip_CreateBitmapFromHBITMAP(handle)
        } finally
            DllCall("user32\CloseClipboard")
        if !image
            return false
        if Gdip_SaveBitmapToFile(image, path) != 0
            throw Error("Could not encode clipboard image as PNG.")
        return true
    } finally {
        if image
            Gdip_DisposeImage(image)
        if token
            Gdip_Shutdown(token)
    }
}

; Selection rule is intentionally simple: a clipboard image takes precedence
; over its optional text/alt-text representation.
UA_Desktop_SelectClipboardKind(hasImage, hasText) {
    return hasImage ? "image" : (hasText ? "text" : "")
}

UA_Desktop_SaveClipboardAsFile(destinationDir := "") {
    if destinationDir = ""
        destinationDir := A_Desktop
    if !DirExist(destinationDir) {
        UA_Desktop_ClipboardNotice("Clipboard destination folder does not exist.")
        return false
    }
    pngFormatId := DllCall("user32\RegisterClipboardFormatW", "Str", "PNG", "UInt")
    imageAvailable := (pngFormatId && DllCall("user32\IsClipboardFormatAvailable", "UInt", pngFormatId, "Int"))
        || DllCall("user32\IsClipboardFormatAvailable", "UInt", 2, "Int") ; CF_BITMAP
    textAvailable := DllCall("user32\IsClipboardFormatAvailable", "UInt", 13, "Int") ; CF_UNICODETEXT
    kind := UA_Desktop_SelectClipboardKind(imageAvailable, textAvailable)
    if kind = "image"
        return UA_Desktop_SaveClipboardImage(destinationDir)
    if kind = "text"
        return UA_Desktop_SaveClipboardText(destinationDir)
    UA_Desktop_ClipboardNotice("Clipboard contains no image or text to save.")
    return false
}

UA_Desktop_SaveClipboardImage(destinationDir := "") {
    path := UA_Desktop_NextClipboardPath("Clipboard-Image", "png", destinationDir)
    try {
        if !UA_Desktop_WriteNativeClipboardPng(path)
            && !UA_Desktop_WriteBitmapClipboardPng(path) {
            UA_Desktop_ClipboardNotice("Clipboard does not contain a supported image.")
            return false
        }
        UA_Desktop_ClipboardNotice("Saved clipboard image: " path)
        return true
    } catch as err {
        try {
            if FileExist(path)
                FileDelete(path)
        }
        UA_Desktop_ClipboardNotice("Image export failed: " err.Message)
        return false
    }
}

UA_Desktop_SaveClipboardText(destinationDir := "") {
    if !DllCall("user32\IsClipboardFormatAvailable", "UInt", 13, "Int") {
        UA_Desktop_ClipboardNotice("Clipboard does not contain text.")
        return false
    }
    text := A_Clipboard
    if text = "" {
        UA_Desktop_ClipboardNotice("Clipboard text is empty.")
        return false
    }
    path := UA_Desktop_NextClipboardPath("Clipboard-Text", "txt", destinationDir)
    try {
        FileAppend(text, path, "UTF-8")
        UA_Desktop_ClipboardNotice("Saved clipboard text: " path)
        return true
    } catch as err {
        try {
            if FileExist(path)
                FileDelete(path)
        }
        UA_Desktop_ClipboardNotice("Text export failed: " err.Message)
        return false
    }
}

; Native popup selection for non-activating surfaces. Return an index instead
; of relying on queued AHK Menu callbacks from a GUI/OnMessage thread.
UA_Popup_Choose(labels) {
    static popupOpen := false
    if popupOpen || !labels.Length
        return 0
    popupOpen := true
    popupHandle := 0, popupHost := 0, popupSource := WinExist("A")
    popupSourcePid := 0
    if popupSource
        try popupSourcePid := WinGetPID("ahk_id " popupSource)
    try {
        popupHandle := DllCall("user32\CreatePopupMenu", "Ptr")
        if !popupHandle
            throw OSError()
        for popupIndex, popupLabel in labels {
            if popupLabel = ""
                popupAdded := DllCall("user32\AppendMenuW", "Ptr", popupHandle, "UInt", 0x800, "UPtr", 0, "Ptr", 0, "Int")
            else
                popupAdded := DllCall("user32\AppendMenuW", "Ptr", popupHandle, "UInt", 0, "UPtr", popupIndex, "WStr", popupLabel, "Int")
            if !popupAdded
                throw OSError()
        }
        popupPoint := Buffer(8, 0)
        DllCall("user32\GetCursorPos", "Ptr", popupPoint)
        popupX := NumGet(popupPoint, 0, "Int"), popupY := NumGet(popupPoint, 4, "Int")
        popupHost := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale", "Unified Assist popup")
        popupHost.Show("NA x" popupX " y" popupY " w1 h1")
        DllCall("user32\SetForegroundWindow", "Ptr", popupHost.Hwnd)
        if !WinActive("ahk_id " popupHost.Hwnd)
            WinActivate("ahk_id " popupHost.Hwnd)
        ; TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON
        return DllCall("user32\TrackPopupMenuEx", "Ptr", popupHandle, "UInt", 0x182,
            "Int", popupX, "Int", popupY, "Ptr", popupHost.Hwnd, "Ptr", 0, "UInt")
    } finally {
        popupRestore := IsObject(popupHost) && WinActive("ahk_id " popupHost.Hwnd)
        if popupHandle
            DllCall("user32\DestroyMenu", "Ptr", popupHandle)
        if IsObject(popupHost)
            popupHost.Destroy()
        if popupRestore && popupSource && popupSourcePid {
            try {
                if WinExist("ahk_id " popupSource) && WinGetPID("ahk_id " popupSource) = popupSourcePid
                    WinActivate("ahk_id " popupSource)
            }
        }
        popupOpen := false
    }
}
