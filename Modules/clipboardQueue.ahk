;=======================================================================
; CLIPBOARD QUEUE & TEXT APPEND
;=======================================================================

; Concatenate two plaintext selections without changing internal line breaks.
UA_ClipboardAppend_Join(existingText, selectedText) {
    selectedText := Trim(selectedText, " `t`r`n")
    if selectedText = ""
        return existingText
    existingText := RTrim(existingText, " `t`r`n")
    return existingText = "" ? selectedText : existingText " " selectedText
}

UA_ClipboardAppendSelected(*) {
    static busy := false
    if busy
        return
    busy := true
    try {
        context := UA_Context_Capture("keyboard")
        if !context.Get("hwnd", 0) || !WinActive("ahk_id " context["hwnd"])
            throw Error("No active window to copy selected text from.")

        ; Do not replace files/images or other non-text clipboard data.
        previousText := A_Clipboard
        if previousText = "" && ClipWait(0, 1)
            throw Error("The clipboard contains non-text data. Copy text normally first.")

        ; This hotkey includes Win and Alt. Wait for release before sending Ctrl+C.
        for key in ["LWin", "RWin", "LAlt", "RAlt"] {
            if GetKeyState(key, "P") && !KeyWait(key, "T0.8")
                throw Error("Release the shortcut keys and try again.")
        }

        ; Reuses the source-safety guard and restores clipboard after a temporary copy.
        selectedText := UA_QC_ReadSelectedText(context, 0, 0.5)
        if Trim(selectedText, " `t`r`n") = "" {
            UA_ClipboardAppend_Notify("No selected text to append.")
            return
        }
        A_Clipboard := UA_ClipboardAppend_Join(previousText, selectedText)
        UA_ClipboardAppend_Notify("Selected text appended to clipboard.")
    } catch as err {
        UA_Diag_Record("Clipboard Queue", "Append selected text", err)
        UA_ClipboardAppend_Notify("Clipboard unchanged: " err.Message, 3800)
    } finally
        busy := false
}

UA_ClipboardAppend_Notify(message, duration := 2200) {
    ToolTip(message)
    SetTimer(() => ToolTip(), -duration)
}

UA_AddToQueue(mode, selectedPaths := "") {
    global UA_ClipQueue
    ; Explorer shell provides an array. Keyboard shortcuts still use the
    ; existing newline-separated selection returned by UA_getSelectedFiles().
    if IsObject(selectedPaths)
        selected := selectedPaths
    else {
        rawSelection := selectedPaths != "" ? selectedPaths : UA_getSelectedFiles()
        if rawSelection = ""
            return
        selected := StrSplit(rawSelection, "`n")
    }
    if !selected.Length
        return

    for UA_currentFile in selected {
        UA_currentFile := RTrim(UA_currentFile, "`r")
        if UA_currentFile = ""
            continue

        ; Check if already in queue
        UA_alreadyInQueue := false
        for UA_index, UA_item in UA_ClipQueue {
            if (UA_item.path = UA_currentFile) {
                UA_alreadyInQueue := true
                ; Update mode if different
                UA_ClipQueue[UA_index].mode := mode
                break
            }
        }

        if (!UA_alreadyInQueue) {
            UA_ClipQueue.Push({path: UA_currentFile, mode: mode})
        }
    }

    UA_queueSize := UA_ClipQueue.Length
    ToolTip("Added to " mode " queue.`nQueue size: " UA_queueSize)
    SetTimer(UA_RemoveToolTip,2000)
    UA_FB_ProviderChanged("queue")
}

UA_PasteQueue(destinationOverride := "") {
    global UA_ClipQueue
    if UA_ClipQueue.Length = 0 {
        ToolTip("Queue is empty!")
        SetTimer(UA_RemoveToolTip, -2000)
        return
    }

    destinationDir := destinationOverride != "" ? destinationOverride : UA_getCurrentExplorerPath()
    if destinationDir = "" || !DirExist(destinationDir) {
        MsgBox("Could not determine the destination folder.", "Queue Paste", 48)
        return
    }

    result := UA_Queue_Process(destinationDir)
    UA_FB_ProviderChanged("queue")

    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    if result["failed"] {
        MsgBox(result["succeeded"] " succeeded; " result["failed"] " failed and remain in the queue."
            (result["errors"].Length ? Chr(10) Chr(10) UA_Queue_JoinLines(result["errors"]) : ""),
            "Queue Paste — partial result", 48)
    } else {
        ToolTip("Successfully processed " result["succeeded"] " queued item(s).")
        SetTimer(UA_RemoveToolTip, -3000)
    }
}

UA_Queue_Process(destinationDir) {
    global UA_ClipQueue
    pending := [], copied := 0, failed := 0, sampleFailures := []
    batch := UA_FileUndo_Begin("Clipboard Queue", "Queue Paste")
    ; An unsuccessful operation retains its original copy/cut mode for retry.
    for entry in UA_ClipQueue.Clone() {
        try {
            sourcePath := entry.path
            operation := entry.mode
            if operation != "copy" && operation != "cut"
                throw ValueError("Unsupported queue operation: " operation)
            if !FileExist(sourcePath)
                throw Error("Source is missing.")
            SplitPath(sourcePath, &fileName)
            destinationPath := destinationDir "\" fileName
            if StrLower(RTrim(sourcePath, "\")) = StrLower(RTrim(destinationPath, "\"))
                throw Error("Source and destination are the same.")
            if FileExist(destinationPath)
                throw Error("Destination already exists; nothing was overwritten.")

            isDir := InStr(FileGetAttrib(sourcePath), "D") != 0
            if isDir {
                ; Reject recursive folder copies/moves into their own trees.
                sourceRoot := StrLower(RTrim(sourcePath, "\")) "\"
                targetRoot := StrLower(RTrim(destinationDir, "\")) "\"
                if InStr(targetRoot, sourceRoot) = 1
                    throw Error("Destination is inside the source folder.")
                if operation = "copy"
                    DirCopy(sourcePath, destinationPath, false)
                else
                    DirMove(sourcePath, destinationPath)
            } else {
                if operation = "copy"
                    FileCopy(sourcePath, destinationPath, false)
                else
                    FileMove(sourcePath, destinationPath, false)
            }
            copied++
            UA_FileUndo_Record(batch, operation = "copy" ? "copy" : "move", sourcePath, destinationPath, isDir)
        } catch as err {
            failed++
            pending.Push(entry)
            if sampleFailures.Length < 4
                sampleFailures.Push(entry.path ": " err.Message)
            UA_Diag_Record("Clipboard Queue", "Paste " entry.mode " " entry.path, err)
        }
    }
    UA_ClipQueue := pending
    UA_FileUndo_Commit(batch)
    return Map("succeeded", copied, "failed", failed, "errors", sampleFailures)
}

UA_Queue_JoinLines(lines) {
    message := ""
    for line in lines
        message .= (message != "" ? Chr(10) : "") line
    return message
}

UA_ClearQueue() {
    global UA_ClipQueue
    UA_ClipQueue := []
    ToolTip("Clipboard Queue Cleared")
    SetTimer(UA_RemoveToolTip,2000)
    UA_FB_ProviderChanged("queue")
}

; Clipboard shortcuts are registered by Modules\settings.ahk.
