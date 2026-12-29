; WinRAR archive and extraction helper module for Unified-Assist.
; Hotkeys live with the other Explorer-scoped hotkeys in Unified-Assist-v2.ahk:
; Win+Shift+Z archives selections; Win+Shift+E extracts here;
; Ctrl+Win+Shift+E extracts to a folder named after each archive.

global ArchiveGui := 0
global ArchiveFileList := []
global ArchiveDefaultDir := ""
global ArchiveNameEdit := 0
global ArchiveSeparateCheck := 0
global UA_Archive_Job := 0
global UA_Archive_Queue := []
global UA_Archive_CompletedJobs := []
global UA_Archive_SettingsGui := 0

ShowProgressTooltip(message) {
    screenWidth := A_ScreenWidth
    screenHeight := A_ScreenHeight
    ToolTip(message, screenWidth // 2, screenHeight - 50, 1)
}

HideProgressTooltip() {
    ToolTip(,,, 1)
}

ArchiveSelectedFiles(sourceHwnd := 0) {
    global UA_Archive_Job
    if !IsObject(UA_Archive_Job)
        ShowProgressTooltip("Getting selected files...")
    selectedFiles := GetSelectedFilesUniversal(sourceHwnd)

    if (selectedFiles.Length = 0) {
        if !IsObject(UA_Archive_Job)
            HideProgressTooltip()
        MsgBox("No files or folders are selected.", "No Selection", 48)
        return
    }

    SplitPath(selectedFiles[1], , &workingDir)
    if (selectedFiles.Length = 1) {
        ArchiveSingleFile(selectedFiles[1], workingDir)
    } else {
        if !IsObject(UA_Archive_Job)
            HideProgressTooltip()
        ShowArchiveGui(selectedFiles, workingDir)
    }
}

GetSelectedFilesUniversal(sourceHwnd := 0) {
    selectedFiles := []
    seen := Map()
    targetHwnd := sourceHwnd ? sourceHwnd : WinExist("A")
    if !targetHwnd || !WinExist("ahk_id " targetHwnd)
        return selectedFiles

    ; Query the explicit original Explorer window, not an unrelated active UI.
    try {
        for window in ComObject("Shell.Application").Windows {
            try {
                if (window.HWND = targetHwnd) {
                    for item in window.Document.SelectedItems
                        UA_Archive_AddSelectedPath(selectedFiles, seen, item.Path)
                    ; The empty Explorer selection is authoritative too.
                    return selectedFiles
                }
            }
        }
    }

    ; Non-Explorer sources (desktop, dialogs, Everything) can use Ctrl+C only
    ; if the same source is active. File selections arrive as CF_HDROP;
    ; Everything-style sources may provide one path per clipboard text line.
    if !WinActive("ahk_id " targetHwnd)
        return selectedFiles
    clipboardBackup := ClipboardAll()
    try {
        A_Clipboard := ""
        Send("^c")
        if ClipWait(2) {
            for path in UA_Archive_ClipboardDropFiles()
                UA_Archive_AddSelectedPath(selectedFiles, seen, path, true)
            try clipboardText := A_Clipboard
            catch
                clipboardText := ""
            for path in StrSplit(clipboardText, "`n", "`r")
                UA_Archive_AddSelectedPath(selectedFiles, seen, path, true)
        }
    } finally {
        if IsObject(clipboardBackup)
            try A_Clipboard := clipboardBackup
    }

    return selectedFiles
}

UA_Archive_AddSelectedPath(selectedFiles, seen, path, requireExisting := false) {
    if (Type(path) != "String")
        return
    path := Trim(path, " `t`r`n")
    if (StrLen(path) >= 2 && SubStr(path, 1, 1) = '"' && SubStr(path, -1) = '"')
        path := SubStr(path, 2, -1)
    if path = "" || (requireExisting && !FileExist(path))
        return
    key := StrLower(path)
    if seen.Has(key)
        return
    seen[key] := true
    selectedFiles.Push(path)
}

; Read shell file selections copied with CF_HDROP (Windows desktop, Explorer,
; and file managers). The clipboard must already be openable, and the caller
; is responsible for preserving/restoring the previous clipboard contents.
UA_Archive_ClipboardDropFiles() {
    paths := []
    if !DllCall("OpenClipboard", "Ptr", 0, "Int")
        return paths
    try {
        hDrop := DllCall("GetClipboardData", "UInt", 15, "Ptr")
        if !hDrop
            return paths
        count := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", 0xFFFFFFFF,
            "Ptr", 0, "UInt", 0, "UInt")
        Loop count {
            length := DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", A_Index - 1,
                "Ptr", 0, "UInt", 0, "UInt")
            if !length
                continue
            pathBuffer := Buffer((length + 1) * 2, 0)
            DllCall("shell32\DragQueryFileW", "Ptr", hDrop, "UInt", A_Index - 1,
                "Ptr", pathBuffer.Ptr, "UInt", length + 1, "UInt")
            path := StrGet(pathBuffer, "UTF-16")
            if path != ""
                paths.Push(path)
        }
    } finally DllCall("CloseClipboard")
    return paths
}

ArchiveSingleFile(filePath, workingDir) {
    global UA_Archive_Job
    SplitPath(filePath, &fileName, , , &fileNameNoExt)
    if InStr(FileGetAttrib(filePath), "D")
        fileNameNoExt := fileName

    archivePath := workingDir "\" fileNameNoExt ".rar"
    winrarPath := GetWinRarPath()
    if winrarPath = "" {
        if !IsObject(UA_Archive_Job)
            HideProgressTooltip()
        MsgBox("WinRAR was not found. Please install WinRAR.", "Error", 16)
        return
    }
    CreateSingleArchive([filePath], archivePath, winrarPath, workingDir)
}

ShowArchiveGui(fileList, defaultDir) {
    global ArchiveGui, ArchiveFileList, ArchiveDefaultDir, ArchiveNameEdit, ArchiveSeparateCheck

    ArchiveFileList := fileList
    ArchiveDefaultDir := defaultDir
    SplitPath(defaultDir, &folderName)
    defaultName := (folderName = "" ? "Archive" : folderName) ".rar"

    if IsObject(ArchiveGui)
        ArchiveGui.Destroy()

    archiveGui := Gui("+Resize +MinSize400x300", "Archive Settings")
    Theme.ApplyWindow(archiveGui)
    archiveGui.SetFont("s8")
    archiveGui.AddText("x10 y10 w100", "Archive Name:")
    ArchiveNameEdit := archiveGui.AddEdit("x120 y8 w250 -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), defaultName)
    archiveGui.AddText("x10 y45 w100", "Location:")
    locationEdit := archiveGui.AddEdit("x120 y43 w250 ReadOnly -E0x200 c" Theme.Get("TextSecondary") " Background" Theme.Get("Input"), defaultDir)
    ArchiveSeparateCheck := archiveGui.AddCheckBox("x120 y75 w250", "Put each file in separate archive")
    archiveGui.AddText("x10 y105", "Selected Files:")
    fileListBox := archiveGui.AddListBox("x10 y125 w360 h120 -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), [])
    Theme.Frame(ArchiveNameEdit), Theme.Frame(locationEdit), Theme.Frame(fileListBox)

    for filePath in fileList {
        SplitPath(filePath, &fileName)
        fileListBox.Add([fileName])
    }

    createButton := archiveGui.AddButton("x200 y260 w80 h30 Default", "Create")
    cancelButton := archiveGui.AddButton("x290 y260 w80 h30", "Cancel")
    createButton.OnEvent("Click", CreateArchiveFromGui)
    cancelButton.OnEvent("Click", (*) => CloseArchiveGui(archiveGui))
    archiveGui.OnEvent("Close", CloseArchiveGui)
    ArchiveGui := archiveGui
    archiveGui.Show("w390 h300")
    Theme.ApplyControls(archiveGui)
}

CloseArchiveGui(gui) {
    global ArchiveGui
    ArchiveGui := 0
    gui.Destroy()
}

CreateArchiveFromGui(*) {
    global ArchiveGui, ArchiveFileList, ArchiveDefaultDir, ArchiveNameEdit, ArchiveSeparateCheck

    archiveName := Trim(ArchiveNameEdit.Value)
    if (archiveName = "") {
        MsgBox("Please enter an archive name.", "Error", 48)
        return
    }
    if !RegExMatch(archiveName, "i)\.rar$")
        archiveName .= ".rar"

    winrarPath := GetWinRarPath()
    if (winrarPath = "") {
        MsgBox("WinRAR was not found. Please install WinRAR.", "Error", 16)
        return
    }

    ; GUI controls are destroyed with their parent window, so retain the option
    ; before closing the GUI.
    useSeparateArchives := ArchiveSeparateCheck.Value
    ArchiveGui.Destroy()
    ArchiveGui := 0
    if useSeparateArchives
        CreateSeparateArchives(ArchiveFileList, ArchiveDefaultDir, winrarPath)
    else
        CreateSingleArchive(ArchiveFileList, ArchiveDefaultDir "\" archiveName, winrarPath, ArchiveDefaultDir)
}

CreateSingleArchive(fileList, archivePath, winrarPath, workingDir := "") {
    SplitPath(archivePath, &archiveName)
    tasks := [Map(
        "archivePath", archivePath,
        "files", fileList,
        "workingDir", workingDir,
        "label", archiveName
    )]
    UA_Archive_StartJob("create_single", tasks, winrarPath)
}

CreateSeparateArchives(fileList, location, winrarPath) {
    tasks := []
    for filePath in fileList {
        SplitPath(filePath, &fileName, , , &fileNameNoExt)
        if InStr(FileGetAttrib(filePath), "D")
            fileNameNoExt := fileName
        archivePath := location "\" fileNameNoExt ".rar"
        tasks.Push(Map(
            "archivePath", archivePath,
            "files", [filePath],
            "workingDir", location,
            "sourcePath", filePath,
            "label", fileName
        ))
    }
    UA_Archive_StartJob("create_separate", tasks, winrarPath)
}

UA_Archive_StartJob(kind, tasks, winrarPath, mode := "", completion := 0, alive := 0) {
    global UA_Archive_Queue, UA_Archive_Job
    if !tasks.Length
        return false

    try settings := UA_Archive_SettingsRead()
    catch as err {
        if IsObject(completion)
            throw err
        MsgBox("Could not load archive settings:" Chr(10) err.Message, "Archive Files", 16)
        return false
    }

    job := Map(
        "kind", kind,
        "mode", mode,
        "tasks", tasks,
        "winrarPath", winrarPath,
        "settings", settings,
        "index", 0,
        "current", 0,
        "pid", 0,
        "handle", 0,
        "successes", [],
        "failures", [],
        "notices", [],
        "successfulSources", Map(),
        "lockToken", 0, "completion", completion, "alive", alive
    )

    duplicate := UA_Archive_FindDuplicate(job)
    if IsObject(duplicate) {
        if IsObject(completion)
            return false
        message := duplicate["state"] = "running"
            ? "This archive operation is already running."
            : "Already queued - position #" duplicate["position"] "."
        UA_Archive_NotifyQueue(message)
        return false
    }

    UA_Archive_Queue.Push(job)
    UA_Archive_DispatchNext()
    position := UA_Archive_QueuedPosition(job)
    if position && !IsObject(completion) {
        running := IsObject(UA_Archive_Job) ? 1 : 0
        message := "Archive queued - position #" position "." Chr(10)
            running " running - " UA_Archive_Queue.Length " waiting."
        if !running
            message .= Chr(10) "Waiting for another file operation."
        UA_Archive_NotifyQueue(message)
        UA_Archive_RefreshProgress()
    }
    return true
}

; Compare requested inputs and destinations, independent of selection order.
; Active extraction tasks may already be wrapped with their staging metadata.
UA_Archive_NormalPath(path) {
    return StrLower(RTrim(StrReplace(path, "/", "\"), "\"))
}

UA_Archive_SameFiles(filesA, filesB) {
    if filesA.Length != filesB.Length
        return false
    remaining := Map()
    for filePath in filesA {
        key := UA_Archive_NormalPath(filePath)
        remaining[key] := remaining.Get(key, 0) + 1
    }
    for filePath in filesB {
        key := UA_Archive_NormalPath(filePath)
        if !remaining.Has(key) || remaining[key] = 0
            return false
        remaining[key]--
    }
    return true
}

UA_Archive_SameTask(taskA, taskB, kind) {
    if kind = "extract" {
        archiveA := taskA is Map ? taskA["archive"] : taskA
        archiveB := taskB is Map ? taskB["archive"] : taskB
        return UA_Archive_NormalPath(archiveA.file) = UA_Archive_NormalPath(archiveB.file)
    }
    return UA_Archive_NormalPath(taskA["archivePath"]) = UA_Archive_NormalPath(taskB["archivePath"])
        && UA_Archive_SameFiles(taskA["files"], taskB["files"])
}

UA_Archive_SameJob(first, second) {
    if first["kind"] != second["kind"] || first["mode"] != second["mode"]
        || first["tasks"].Length != second["tasks"].Length
        return false
    matched := Map()
    for firstTask in first["tasks"] {
        found := false
        for index, secondTask in second["tasks"] {
            if matched.Has(index)
                continue
            if UA_Archive_SameTask(firstTask, secondTask, first["kind"]) {
                matched[index] := true
                found := true
                break
            }
        }
        if !found
            return false
    }
    return true
}

UA_Archive_FindDuplicate(candidate) {
    global UA_Archive_Job, UA_Archive_Queue
    if IsObject(UA_Archive_Job) && UA_Archive_SameJob(candidate, UA_Archive_Job)
        return Map("state", "running", "position", 0)
    for index, waiting in UA_Archive_Queue {
        if UA_Archive_SameJob(candidate, waiting)
            return Map("state", "queued", "position", index)
    }
    return 0
}

UA_Archive_QueuedPosition(job) {
    global UA_Archive_Queue
    for index, waiting in UA_Archive_Queue {
        if ObjPtr(waiting) = ObjPtr(job)
            return index
    }
    return 0
}

; Notification uses tooltip slot 2 so the running job's progress remains visible.
UA_Archive_NotifyQueue(message) {
    SetTimer(UA_Archive_HideQueueNotice, 0)
    ToolTip(message, A_ScreenWidth // 2, A_ScreenHeight - 125, 2)
    SetTimer(UA_Archive_HideQueueNotice, -3000)
}

UA_Archive_HideQueueNotice(*) {
    ToolTip(,,, 2)
}

UA_Archive_RefreshProgress() {
    global UA_Archive_Job
    if IsObject(UA_Archive_Job) && IsObject(UA_Archive_Job["current"])
        UA_Archive_ShowProgress(UA_Archive_Job, UA_Archive_Job["current"])
}

; Exactly one WinRAR job holds the existing shared file-operations lock.
; When another module owns that lock, retry starting the queued job later.
UA_Archive_DispatchNext(*) {
    global UA_Archive_Job, UA_Archive_Queue
    if IsObject(UA_Archive_Job) || !UA_Archive_Queue.Length {
        SetTimer(UA_Archive_DispatchNext, 0)
        return
    }

    lockToken := UA_Diag_ExclusiveAcquire("file-operations")
    if !IsObject(lockToken) {
        SetTimer(UA_Archive_DispatchNext, 750)
        return
    }

    SetTimer(UA_Archive_DispatchNext, 0)
    job := UA_Archive_Queue.RemoveAt(1)
    job["lockToken"] := lockToken
    UA_Archive_Job := job
    try UA_Archive_StartNext()
    catch as err {
        UA_Diag_Record("Archive Files", "Start queued operation", err)
        if job["handle"] {
            try SetTimer(UA_Archive_Poll, 250)
        } else {
            job["failures"].Push("Could not start operation: " err.Message)
            UA_Archive_FinishJob()
        }
    }
}

UA_Archive_StartNext() {
    global UA_Archive_Job
    job := UA_Archive_Job
    if !IsObject(job)
        return

    while job["index"] < job["tasks"].Length {
        if IsObject(job.Get("alive", 0)) && !job["alive"].Call() {
            job["failures"].Push("Scheduled operation cancelled before starting the next item.")
            break
        }
        job["index"]++
        task := job["tasks"][job["index"]]
        try {
            if job["kind"] = "extract" {
                task := UA_Archive_PrepareExtractionTask(task, job["mode"])
                job["tasks"][job["index"]] := task
            }
            job["current"] := task
            command := UA_Archive_BuildCommand(job, task)
            workingDir := task.Has("workingDir") && task["workingDir"] != "" ? task["workingDir"] : A_WorkingDir
            if !IsObject(job.Get("completion", 0))
                UA_Archive_ShowProgress(job, task)
            handle := UA_Archive_CreateProcess(job["winrarPath"], command, workingDir, &pid)
            job["handle"] := handle
            job["pid"] := pid
            if job["settings"]["LowPriority"]
                try DllCall("SetPriorityClass", "Ptr", handle, "UInt", 0x4000, "Int")
            SetTimer(UA_Archive_Poll, 250)
            return
        } catch as err {
            if job["handle"] {
                ; Once CreateProcess succeeds, keep its handle and monitor the
                ; process even if a later UI/timer setup step needs retrying.
                try SetTimer(UA_Archive_Poll, 250)
                return
            }
            job["pid"] := 0
            if IsObject(task) && task is Map {
                if task.Has("targetDir") && DirExist(task["targetDir"]) {
                    ; A launch failure leaves an empty staging folder; remove only
                    ; that empty folder. Any partial extraction is always retained.
                    try DirDelete(task["targetDir"])
                }
            }
            UA_Archive_RecordTaskFailure(job, task, err.Message)
        }
    }
    UA_Archive_FinishJob()
}

UA_Archive_BuildCommand(job, task) {
    threadSwitch := job["settings"]["Threads"] > 0 ? " -mt" job["settings"]["Threads"] : ""
    if IsObject(job.Get("completion", 0))
        threadSwitch .= " -ibck -inul"
    if job["kind"] = "extract" {
        archive := task["archive"]
        return UA_Archive_QuoteArgument(job["winrarPath"]) " x -o-" threadSwitch " " UA_Archive_QuoteArgument(archive.file) " " UA_Archive_QuoteArgument(task["targetDir"] "\")
    }

    fileArgs := ""
    for filePath in task["files"]
        fileArgs .= " " UA_Archive_QuoteArgument(filePath)
    return UA_Archive_QuoteArgument(job["winrarPath"]) " a -ep1" threadSwitch " " UA_Archive_QuoteArgument(task["archivePath"]) fileArgs
}

UA_Archive_QuoteArgument(value) {
    ; Windows command-line parsing treats a trailing backslash before a closing
    ; quote as an escape. Double it so destination paths remain correctly quoted.
    if SubStr(value, -1) = "\"
        value .= "\"
    return '"' value '"'
}

; CreateProcess gives us the process handle directly, avoiding the PID-reuse
; race that would occur if we launched with Run and opened the process later.
UA_Archive_CreateProcess(exePath, command, workingDir, &pid, creationFlags := 0) {
    startup := Buffer(A_PtrSize = 8 ? 104 : 68, 0)
    NumPut("UInt", startup.Size, startup, 0)
    processInfo := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
    commandLine := Buffer((StrLen(command) + 1) * 2, 0)
    StrPut(command, commandLine, "UTF-16")

    created := DllCall("CreateProcessW",
        "WStr", exePath,
        "Ptr", commandLine,
        "Ptr", 0,
        "Ptr", 0,
        "Int", false,
        "UInt", creationFlags,
        "Ptr", 0,
        "WStr", workingDir,
        "Ptr", startup,
        "Ptr", processInfo,
        "Int")
    if !created {
        winError := A_LastError
        throw Error("Could not start WinRAR (Windows error " winError ").")
    }

    processHandle := NumGet(processInfo, 0, "Ptr")
    threadHandle := NumGet(processInfo, A_PtrSize, "Ptr")
    pid := NumGet(processInfo, A_PtrSize * 2, "UInt")
    if threadHandle
        DllCall("CloseHandle", "Ptr", threadHandle, "Int")
    if !processHandle
        throw Error("WinRAR started without a process handle.")
    return processHandle
}

UA_Archive_ShowProgress(job, task) {
    global UA_Archive_Queue
    action := job["kind"] = "extract" ? "Extracting" : "Creating archive"
    message := action " (" job["index"] "/" job["tasks"].Length ")" Chr(10)
        UA_Archive_TaskLabel(task)
    if UA_Archive_Queue.Length
        message .= Chr(10) UA_Archive_Queue.Length " waiting"
    ShowProgressTooltip(message)
}

UA_Archive_TaskLabel(task) {
    if IsObject(task) && task is Map {
        if task.Has("label")
            return task["label"]
        if task.Has("archive")
            return task["archive"].name
        if task.Has("archivePath") {
            SplitPath(task["archivePath"], &name)
            return name
        }
    }
    try return task.name
    return "Archive"
}

UA_Archive_Poll(*) {
    global UA_Archive_Job
    static polling := false
    if polling
        return
    job := UA_Archive_Job
    if !IsObject(job) || !job["handle"]
        return

    polling := true
    try {
        try {
            if IsObject(job.Get("alive", 0)) && !job["alive"].Call() && !job.Get("cancelSent", false) {
                job["cancelSent"] := true
                try DllCall("TerminateProcess", "Ptr", job["handle"], "UInt", 255, "Int")
            }
            waitResult := DllCall("WaitForSingleObject", "Ptr", job["handle"], "UInt", 0, "UInt")
            if waitResult = 0x00000102
                return
            if waitResult != 0
                throw Error("Windows process wait returned " waitResult ".")

            exitCode := 0
            if !DllCall("GetExitCodeProcess", "Ptr", job["handle"], "UInt*", &exitCode, "Int")
                throw Error("Windows could not read the WinRAR exit status.")
        } catch as err {
            if job["pid"] && ProcessExist(job["pid"])
                return
            UA_Archive_CloseProcess(job)
            UA_Archive_RecordTaskFailure(job, job["current"],
                "WinRAR process monitoring failed: " err.Message ". Original files were kept.")
            UA_Archive_StartNext()
            return
        }

        UA_Archive_CloseProcess(job)
        try UA_Archive_HandleExit(job, exitCode)
        catch as err {
            UA_Archive_RecordTaskFailure(job, job["current"],
                "Could not finalize the completed WinRAR task: " err.Message)
            UA_Archive_StartNext()
        }
    } finally {
        polling := false
    }
}

UA_Archive_CloseProcess(job) {
    if job["handle"] {
        DllCall("CloseHandle", "Ptr", job["handle"], "Int")
        job["handle"] := 0
    }
    job["pid"] := 0
}

UA_Archive_HandleExit(job, exitCode) {
    task := job["current"]
    result := job["kind"] = "extract"
        ? UA_Archive_CompleteExtraction(task, exitCode, !IsObject(job.Get("completion", 0)))
        : UA_Archive_CompleteCreation(task, exitCode)

    if result.Get("cancelled", false) {
        job["failures"].Push(result["message"])
        job["cancelled"] := true
        job["notStarted"] := job["tasks"].Length - job["index"]
        UA_Archive_FinishJob()
        return
    }
    if result["ok"] {
        job["successes"].Push(task)
        if result.Get("message", "") != ""
            job["notices"].Push(result["message"])
        if job["kind"] = "create_separate"
            job["successfulSources"][task["sourcePath"]] := true
    } else {
        job["failures"].Push(result["message"])
    }
    UA_Archive_StartNext()
}

UA_Archive_CompleteCreation(task, exitCode) {
    if exitCode = 0 && FileExist(task["archivePath"]) && !DirExist(task["archivePath"])
        return Map("ok", true, "message", "")

    message := exitCode = 255 ? "Cancelled by user. Source files were kept; inspect the output for a partial archive: " task["archivePath"] : (exitCode = 0 ? "WinRAR returned success, but no archive was found at " task["archivePath"] : "WinRAR returned exit code " exitCode ". Source files were kept; inspect possible partial output at " task["archivePath"])
    return Map("ok", false, "cancelled", exitCode = 255,
        "message", task["label"] ": " message)
}

UA_Archive_RecordTaskFailure(job, task, message) {
    label := UA_Archive_TaskLabel(task)
    fullMessage := label ": " message
    if IsObject(task) && task is Map {
        if task.Has("targetDir") && DirExist(task["targetDir"])
            fullMessage .= " Staged output retained at " task["targetDir"]
    }
    job["failures"].Push(fullMessage)
    UA_Diag_Record("Archive Files", "Process " label, fullMessage)
}

UA_Archive_FinishJob() {
    global UA_Archive_Job, UA_Archive_Queue, UA_Archive_CompletedJobs
    SetTimer(UA_Archive_Poll, 0)
    HideProgressTooltip()
    job := UA_Archive_Job
    if !IsObject(job)
        return

    callback := job.Get("completion", 0)
    if !IsObject(callback)
        UA_Archive_CompletedJobs.Push(job)
    ; Keep the lease until staged output is published.
    try {
        if IsObject(callback)
            callback.Call(job)
    } catch as err {
        UA_Diag_Record("Archive Files", "Scheduled completion callback", err)
    } finally {
        UA_Diag_ExclusiveRelease("file-operations", job["lockToken"])
        UA_Archive_Job := 0
    }

    if UA_Archive_Queue.Length {
        ; Do not pause queued work for completion/recycle dialogs.
        SetTimer(UA_Archive_DispatchNext, -10)
        return
    }
    UA_Archive_ShowCompletedJobs()
}

UA_Archive_ShowCompletedJobs() {
    global UA_Archive_CompletedJobs
    completed := UA_Archive_CompletedJobs
    UA_Archive_CompletedJobs := []
    if !completed.Length
        return
    try {
        if completed.Length = 1 {
            job := completed[1]
            if job["kind"] = "create_single"
                UA_Archive_ShowCreateSummary(job)
            else if job["kind"] = "create_separate"
                UA_Archive_ShowSeparateSummary(job)
            else
                UA_Archive_ShowExtractSummary(job)
        } else
            UA_Archive_ShowBatchSummary(completed)
    } catch as err {
        UA_Diag_Record("Archive Files", "Show operation summary", err)
        MsgBox("The archive operations finished, but their summary could not be displayed:"
            Chr(10) err.Message, "Archive Files", 48)
    }
}

; Show one summary after the queue drains. Only then offer recycling of
; successful sources, so later queued jobs cannot lose their inputs.
UA_Archive_ShowBatchSummary(completed) {
    details := completed.Length " archive operations finished."
    extractSources := Map(), createdSources := Map()
    failures := 0
    for job in completed {
        successCount := job["successes"].Length
        failures += job["failures"].Length
        label := job["kind"] = "extract" ? "Extract" : "Create"
        details .= Chr(10) label ": " successCount "/" job["tasks"].Length " completed"
        if job["failures"].Length
            details .= Chr(10) UA_Archive_JoinLines(job["failures"])
        if job.Get("notices", []).Length
            details .= Chr(10) UA_Archive_JoinLines(job["notices"])
        if job["kind"] = "extract" {
            for task in job["successes"]
                if task.Get("recycleEligible", true)
                    extractSources[UA_Archive_NormalPath(task["archive"].file)] := task["archive"].file
        } else if job["kind"] = "create_separate" {
            for filePath, _ in job["successfulSources"]
                createdSources[UA_Archive_NormalPath(filePath)] := filePath
        }
    }
    MsgBox(details, "Archive Queue Result", failures ? 48 : 64)
    if extractSources.Count {
        if MsgBox("Move " extractSources.Count " successfully extracted original archive(s) to the Recycle Bin?",
            "Extraction Result", "YesNo Icon?") = "Yes"
            UA_Archive_RecycleCompleted(extractSources)
    }
    if createdSources.Count {
        if MsgBox("Move " createdSources.Count " successfully archived source item(s) to the Recycle Bin?",
            "Archive Result", "YesNo Icon?") = "Yes"
            UA_Archive_RecycleCompleted(createdSources)
    }
}

UA_Archive_RecycleCompleted(paths) {
    deletedCount := 0
    for _, sourcePath in paths {
        try {
            FileRecycle(sourcePath)
            deletedCount++
        } catch as err {
            UA_Diag_Record("Archive Files", "Recycle completed source " sourcePath, err)
        }
    }
    if deletedCount
        TrayTip("Moved " deletedCount " item(s) to the Recycle Bin.", "Archive Files")
    RefreshExplorer()
}

UA_Archive_OnExit(exitReason, exitCode) {
    global UA_Archive_Job, UA_Archive_Queue, UA_Archive_CompletedJobs
    if (!IsObject(UA_Archive_Job) && !UA_Archive_Queue.Length && !UA_Archive_CompletedJobs.Length)
        || exitReason = "Shutdown" || exitReason = "Logoff" || exitReason = "Error"
        return 0
    choice := MsgBox("An archive operation is running or queued. Exiting or reloading Unified Assist will discard waiting jobs, stop progress monitoring, and may skip the completion/recycle prompt. The current WinRAR process may continue independently." Chr(10) Chr(10) "Exit anyway?",
        "Archive operation in progress", "YesNo Icon! Default2")
    return choice = "No" ? 1 : 0
}

UA_Archive_ShowCreateSummary(job) {
    if job["successes"].Length = 1 && !job["failures"].Length {
        TrayTip("Archive completed successfully.", "Archive Helper")
        return
    }
    message := job["successes"].Length " of 1 archive(s) created successfully."
    if job["failures"].Length
        message .= Chr(10) Chr(10) UA_Archive_JoinLines(job["failures"])
    MsgBox(message, "Archive Result", job["successes"].Length ? 64 : 48)
}

UA_Archive_ShowSeparateSummary(job) {
    successCount := job["successes"].Length
    totalCount := job["tasks"].Length
    message := successCount " of " totalCount " archives were created successfully."
    if job["failures"].Length
        message .= Chr(10) Chr(10) "Failed archives:" Chr(10) UA_Archive_JoinLines(job["failures"])
    if job.Has("cancelled") && job["cancelled"] && job["notStarted"] > 0
        message .= Chr(10) "Cancelled by user; " job["notStarted"] " queued archive(s) were not started."
    if !successCount {
        MsgBox(message, "Archive Result", 48)
        return
    }
    if MsgBox(message Chr(10) Chr(10) "Move successfully archived items to the Recycle Bin?",
        "Archive Result", "YesNo Icon?") = "Yes" {
        deletedCount := 0
        for filePath, _ in job["successfulSources"] {
            try {
                FileRecycle(filePath)
                deletedCount++
            } catch as err {
                UA_Diag_Record("Archive Files", "Recycle archived item " filePath, err)
            }
        }
        if deletedCount
            TrayTip("Moved " deletedCount " item(s) to the Recycle Bin.", "Archive Helper")
    }
}

UA_Archive_ShowExtractSummary(job) {
    RefreshExplorer()
    successCount := job["successes"].Length
    totalCount := job["tasks"].Length
    resultText := successCount " of " totalCount " archive(s) processed."
    if job["failures"].Length
        resultText .= Chr(10) Chr(10) "Failed or incomplete archives were kept. Partial staging data was retained when available." Chr(10) UA_Archive_JoinLines(job["failures"])
    if job.Get("notices", []).Length
        resultText .= Chr(10) Chr(10) UA_Archive_JoinLines(job["notices"])
    if job.Has("cancelled") && job["cancelled"] && job["notStarted"] > 0
        resultText .= Chr(10) "Cancelled by user; " job["notStarted"] " queued archive(s) were not started."
    if !successCount {
        MsgBox(resultText, "Archive Extraction", 48)
        return
    }

    recyclable := Map()
    for task in job["successes"]
        if task.Get("recycleEligible", true)
            recyclable[UA_Archive_NormalPath(task["archive"].file)] := task["archive"].file
    if !recyclable.Count {
        MsgBox(resultText, "Archive Extraction", job["failures"].Length ? 48 : 64)
        return
    }
    if MsgBox(resultText Chr(10) Chr(10) "Move only the " recyclable.Count
        " archive(s) with published files to the Recycle Bin?",
        "Extraction Result", "YesNo Icon?") = "Yes"
        UA_Archive_RecycleCompleted(recyclable)
}


UA_Archive_SettingsRead() {
    path := UA_GetConfigPath("ArchiveSettings.ini")
    lowPriority := IniRead(path, "Performance", "LowPriority", "1") = "1"
    rawThreads := IniRead(path, "Performance", "Threads", "0")
    threads := RegExMatch(rawThreads, "^\d+$") ? Integer(rawThreads) : 0
    if threads < 1 || threads > 64
        threads := 0
    return Map("LowPriority", lowPriority, "Threads", threads)
}

UA_Archive_SettingsShow(*) {
    global UA_Archive_SettingsGui
    if IsObject(UA_Archive_SettingsGui) {
        UA_Archive_SettingsGui.Show()
        return
    }

    settings := UA_Archive_SettingsRead()
    g := Gui(, "Archive Settings")
    UA_Archive_SettingsGui := g
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 14
    g.SetFont("s9")
    g.AddText("xm w330", "Performance")
    lowPriority := g.AddCheckBox("xm y+10 w330", "Run WinRAR at below-normal priority")
    lowPriority.Value := settings["LowPriority"]
    g.AddText("xm y+14 w100", "CPU threads")
    threadOptions := ["Automatic", "1", "2", "4", "6", "8", "12", "16", "24", "32", "48", "64"]
    threadControl := g.AddDropDownList("x+10 yp-3 w110", threadOptions)
    selected := 1
    if settings["Threads"] {
        for index, option in threadOptions
            if option = String(settings["Threads"])
                selected := index
    }
    threadControl.Choose(selected)
    g.AddText("xm y+12 w330 c" Theme.Get("TextSecondary"),
        "Automatic lets WinRAR choose its thread count. Lower limits reduce CPU use but may increase processing time and slightly change compression results.")
    saveButton := g.AddButton("x180 y+18 w80 h28 Default", "Save")
    cancelButton := g.AddButton("x+8 yp w80 h28", "Cancel")
    saveButton.OnEvent("Click", (*) => UA_Archive_SettingsSave(g, lowPriority, threadControl))
    cancelButton.OnEvent("Click", (*) => UA_Archive_SettingsClose(g))
    g.OnEvent("Close", UA_Archive_SettingsClose)
    Theme.ApplyControls(g)
    g.Show("w370")
}

UA_Archive_SettingsSave(gui, lowPriority, threadControl) {
    path := UA_GetConfigPath("ArchiveSettings.ini")
    threads := threadControl.Text = "Automatic" ? 0 : Integer(threadControl.Text)
    try {
        IniWrite(lowPriority.Value ? "1" : "0", path, "Performance", "LowPriority")
        IniWrite(String(threads), path, "Performance", "Threads")
        UA_Archive_SettingsClose(gui)
        TrayTip("Archive settings saved.", "Archive Files")
    } catch as err {
        MsgBox("Could not save archive settings:" Chr(10) err.Message, "Archive Settings", 16)
    }
}

UA_Archive_SettingsClose(gui, *) {
    global UA_Archive_SettingsGui
    UA_Archive_SettingsGui := 0
    try gui.Destroy()
}

GetWinRarPath() {
    possiblePaths := [
        "C:\Program Files\WinRAR\WinRAR.exe",
        "C:\Program Files (x86)\WinRAR\WinRAR.exe"
    ]
    for path in possiblePaths {
        if FileExist(path)
            return path
    }

    for registryKey in ["HKEY_LOCAL_MACHINE\SOFTWARE\WinRAR", "HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\WinRAR"] {
        try winrarPath := RegRead(registryKey, "exe32")
        catch
            continue
        if FileExist(winrarPath) {
            SplitPath(winrarPath, &exeName)
            if StrLower(exeName) = "winrar.exe"
                return winrarPath
            SplitPath(winrarPath, , &winrarDir)
            guiPath := winrarDir "\WinRAR.exe"
            if FileExist(guiPath)
                return guiPath
        }
    }
    return ""
}

; Atomically reserve a new destination so an external process cannot create
; the same folder between the uniqueness check and extraction start.
UA_Archive_CreateUniqueFolder(basePath) {
    candidate := basePath
    suffix := 2
    loop {
        if DllCall("CreateDirectoryW", "WStr", candidate, "Ptr", 0, "Int")
            return candidate
        winError := A_LastError
        if winError != 183
            throw Error("Could not create extraction destination (Windows error " winError "): " candidate)
        candidate := basePath " (" suffix ")"
        suffix++
    }
}

; Compare the complete staged tree before publishing anything. Existing
; directories merge; existing files are handled by one archive-level prompt.
UA_Archive_PathWithin(path, parent) {
    path := UA_Archive_NormalPath(path)
    parent := UA_Archive_NormalPath(parent)
    return path = parent || SubStr(path, 1, StrLen(parent) + 1) = parent "\"
}

UA_Archive_PathBlocked(path, blockedRoots) {
    for root in blockedRoots
        if UA_Archive_PathWithin(path, root)
            return true
    return false
}

UA_Archive_StagePlan(stagePath, destinationDir) {
    rawDirectories := [], rawFiles := []
    Loop Files, stagePath "\*", "FDR" {
        relativePath := SubStr(A_LoopFileFullPath, StrLen(stagePath) + 2)
        targetPath := destinationDir "\" relativePath
        if InStr(A_LoopFileAttrib, "D")
            rawDirectories.Push(targetPath)
        else
            rawFiles.Push(Map("source", A_LoopFileFullPath, "destination", targetPath))
    }

    directories := [], files := [], conflicts := [], typeConflicts := [], blockedDirs := []
    for directoryPath in rawDirectories {
        if FileExist(directoryPath) && !DirExist(directoryPath) {
            blockedDirs.Push(directoryPath)
            typeConflicts.Push("Folder blocked by an existing file: " directoryPath)
        }
    }
    for directoryPath in rawDirectories
        if !UA_Archive_PathBlocked(directoryPath, blockedDirs)
            directories.Push(directoryPath)

    for entry in rawFiles {
        targetPath := entry["destination"]
        if UA_Archive_PathBlocked(targetPath, blockedDirs)
            continue
        if DirExist(targetPath) {
            typeConflicts.Push("File blocked by an existing folder: " targetPath)
            continue
        }
        entry["conflict"] := !!FileExist(targetPath)
        if entry["conflict"]
            conflicts.Push(entry)
        files.Push(entry)
    }
    return Map("directories", directories, "files", files, "conflicts", conflicts,
        "typeConflicts", typeConflicts, "blockedDirs", blockedDirs)
}

UA_Archive_ConfirmOverwrite(archive, plan, allowPrompt) {
    conflicts := plan["conflicts"]
    if !conflicts.Length || !allowPrompt
        return false

    message := archive.name " contains " conflicts.Length " file(s) that already exist in the destination."
    limit := Min(5, conflicts.Length)
    Loop limit
        message .= Chr(10) " • " conflicts[A_Index]["destination"]
    if conflicts.Length > limit
        message .= Chr(10) " • ... and " (conflicts.Length - limit) " more"
    message .= Chr(10) Chr(10) "Yes: overwrite all existing files"
        . Chr(10) "No: skip all existing files and extract the rest"
    if plan["typeConflicts"].Length
        message .= Chr(10) Chr(10) plan["typeConflicts"].Length " file/folder type conflict(s) will be skipped to protect existing folders."
    return MsgBox(message, "Archive destination conflicts", "YesNo Icon? Default2") = "Yes"
}

UA_Archive_ApplyStage(plan, overwrite) {
    written := 0, overwritten := 0, skipped := 0
    typeConflicts := plan["typeConflicts"].Length
    failures := [], blockedDirs := plan["blockedDirs"].Clone()
    batch := UA_FileUndo_Begin("Archive Files", "Extract here")

    for directoryPath in plan["directories"] {
        if UA_Archive_PathBlocked(directoryPath, blockedDirs)
            continue
        try {
            if FileExist(directoryPath) && !DirExist(directoryPath) {
                blockedDirs.Push(directoryPath)
                typeConflicts++
                continue
            }
            if !DirExist(directoryPath) {
                DirCreate(directoryPath)
                UA_FileUndo_Record(batch, "mkdir", directoryPath)
            }
        } catch as err {
            blockedDirs.Push(directoryPath)
            failures.Push("Folder " directoryPath ": " err.Message)
        }
    }

    for entry in plan["files"] {
        destination := entry["destination"]
        if UA_Archive_PathBlocked(destination, blockedDirs)
            continue
        try {
            SplitPath(destination, , &parentDir)
            if FileExist(parentDir) && !DirExist(parentDir) {
                typeConflicts++
                continue
            }
            if !DirExist(parentDir)
                DirCreate(parentDir)
            if DirExist(destination) {
                typeConflicts++
                continue
            }
            if FileExist(destination) {
                ; Only overwrite a file that was present during preflight and
                ; therefore included in the user's explicit approval.
                if !overwrite || !entry["conflict"] {
                    skipped++
                    continue
                }
                FileMove(entry["source"], destination, true)
                overwritten++
                ; The previous file is destroyed by the approved overwrite; the
                ; undo engine must stop here rather than pretend to restore it.
                UA_FileUndo_Record(batch, "overwrite", entry["source"], destination)
            } else {
                FileMove(entry["source"], destination, false)
                written++
                ; Staging is temporary: undo recycles the published file instead
                ; of moving it back into a deleted staging folder.
                UA_FileUndo_Record(batch, "copy", entry["source"], destination, false)
            }
        } catch as err {
            failures.Push(destination ": " err.Message)
        }
    }
    UA_FileUndo_Commit(batch)
    return Map("written", written, "overwritten", overwritten, "skipped", skipped,
        "typeConflicts", typeConflicts, "failures", failures)
}

UA_Archive_PrepareExtractionTask(archive, mode) {
    if mode != "Folder" && mode != "Here"
        throw ValueError("Unsupported extraction mode: " mode)
    basePath := mode = "Folder" ? archive.dir "\" archive.nameNoExt : archive.dir "\.UA-Extract-" archive.nameNoExt "-" A_TickCount
    targetDir := UA_Archive_CreateUniqueFolder(basePath)
    return Map("archive", archive, "targetDir", targetDir, "mode", mode,
        "label", archive.name)
}

; Called only after WinRAR exits. User cancellation and all failures preserve
; the original archive and any partial staging output for recovery.
UA_Archive_CompleteExtraction(task, exitCode, allowPrompt := true) {
    archive := task["archive"]
    targetDir := task["targetDir"]
    if exitCode = 255
        return Map("ok", false, "cancelled", true,
            "message", archive.name ": Cancelled by user. Partial output retained at " targetDir)
    if exitCode != 0
        return Map("ok", false, "cancelled", false,
            "message", archive.name ": WinRAR returned exit code " exitCode
                ". Partial output retained at " targetDir)
    if !DirExist(targetDir)
        return Map("ok", false, "cancelled", false,
            "message", archive.name ": Extraction destination disappeared. Original archive was kept.")

    try {
        message := ""
        if task["mode"] = "Here" {
            plan := UA_Archive_StagePlan(targetDir, archive.dir)
            overwrite := UA_Archive_ConfirmOverwrite(archive, plan, allowPrompt)
            applied := UA_Archive_ApplyStage(plan, overwrite)
            if applied["failures"].Length {
                detail := applied["failures"].Length " file/folder write(s) could not be published."
                if applied["written"]
                    detail .= " Published " applied["written"] " new file(s)."
                if applied["overwritten"]
                    detail .= " Overwrote " applied["overwritten"] " file(s)."
                if applied["skipped"]
                    detail .= " Skipped " applied["skipped"] " existing file(s)."
                detail .= Chr(10) UA_Archive_JoinLines(applied["failures"])
                throw Error(detail)
            }
            DirDelete(targetDir, true)
            task["recycleEligible"] := applied["written"] + applied["overwritten"] > 0
                && applied["skipped"] = 0 && applied["typeConflicts"] = 0
            notes := []
            if applied["overwritten"]
                notes.Push("Overwrote " applied["overwritten"] " existing file(s).")
            if applied["skipped"]
                notes.Push("Skipped " applied["skipped"] " existing file(s).")
            if applied["typeConflicts"]
                notes.Push("Skipped " applied["typeConflicts"] " file/folder type conflict(s) to protect existing data.")
            if !task["recycleEligible"] {
                if applied["skipped"] || applied["typeConflicts"]
                    notes.Push("The original archive was kept because some entries were skipped.")
                else
                    notes.Push("No files were published; the original archive was kept.")
            }
            message := notes.Length ? archive.name ": " UA_Archive_JoinLines(notes) : ""
        } else {
            task["recycleEligible"] := true
            batch := UA_FileUndo_Begin("Archive Files", "Extract to folder")
            UA_FileUndo_Record(batch, "copy", targetDir, targetDir, true)
            UA_FileUndo_Commit(batch)
        }
        return Map("ok", true, "message", message, "destination", targetDir)
    } catch as err {
        UA_Diag_Record("Archive Files", "Finalize extraction " archive.file, err)
        return Map("ok", false, "cancelled", false,
            "message", archive.name ": " err.Message ". Remaining staged output: " targetDir)
    }
}

ExtractArchives(mode, sourceHwnd := 0) {
    if mode != "Folder" && mode != "Here" {
        MsgBox("Unsupported extraction mode.", "Archive Extraction", 48)
        return
    }

    selectedFiles := GetSelectedFilesUniversal(sourceHwnd)
    if selectedFiles.Length = 0 {
        MsgBox("No files are selected.", "No Selection", 48)
        return
    }

    winrarPath := GetWinRarPath()
    if winrarPath = "" {
        MsgBox("WinRAR was not found. Please install WinRAR or check its installation path.",
            "Error", 16)
        return
    }

    archiveFiles := []
    supportedExtensions := Map("rar", true, "zip", true, "7z", true)
    for currentFile in selectedFiles {
        if !FileExist(currentFile)
            continue
        SplitPath(currentFile, &fileName, &fileDir, &fileExt, &fileNameNoExt)
        if supportedExtensions.Has(StrLower(fileExt))
            archiveFiles.Push({file: currentFile, name: fileName, dir: fileDir, nameNoExt: fileNameNoExt})
    }
    if archiveFiles.Length = 0 {
        MsgBox("No supported archive files are selected. Supported: RAR, ZIP, 7Z.",
            "No Archives", 48)
        return
    }

    UA_Archive_StartJob("extract", archiveFiles, winrarPath, mode)
}

UA_Archive_JoinLines(lines) {
    joined := ""
    for item in lines
        joined .= (joined != "" ? Chr(10) : "") item
    return joined
}

RefreshExplorer() {
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
}
