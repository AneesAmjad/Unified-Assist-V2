; Completion-aware adapters for existing modules. No active-window selection or
; arbitrary action dispatch: only explicitly configured, path-based actions.
global UA_Auto_ModuleRequest := 0

UA_Auto_ModuleActions() => ["Create RAR archive", "Extract archive to folder", "Move file / folder", "Robocopy missing files", "Robocopy new and changed files"]

UA_Auto_ModuleKey(choice) {
    keys := ["archive_create", "archive_extract", "folder_move", "transfer_missing", "transfer_changed"]
    if choice < 1 || choice > keys.Length
        throw Error("Unknown native action.")
    return keys[choice]
}

UA_Auto_ModuleChoice(key) {
    for idx, value in ["archive_create", "archive_extract", "folder_move", "transfer_missing", "transfer_changed"]
        if value = key
            return idx
    throw Error("Unsupported native action.")
}

UA_Auto_LocalPath(path) {
    if Type(path) != "String" || !RegExMatch(path, 'i)^[a-z]:\\[^*?<>|"\r\n]+$')
        throw Error("Enter a full local file or folder path without wildcards.")
    ; Normalize dot segments before checking ancestor relationships.
    buf := Buffer(65536, 0)
    n := DllCall("GetFullPathNameW", "WStr", path, "UInt", buf.Size // 2, "Ptr", buf.Ptr, "Ptr", 0, "UInt")
    if !n || n >= buf.Size // 2
        throw Error("Invalid local path.")
    full := RTrim(StrGet(buf, "UTF-16"), "\")
    if StrLen(full) <= 2 || InStr(SubStr(full, 3), ":")
        throw Error("Filesystem roots and alternate streams are not supported.")
    return full
}

UA_Auto_ModuleStep(key, source, destination := "", transferOptions := 0) {
    UA_Auto_ModuleChoice(key)
    source := UA_Auto_LocalPath(Trim(source))
    if key = "archive_extract" {
        if !RegExMatch(source, "i)\.(rar|zip|7z)$")
            throw Error("Choose a RAR, ZIP or 7Z archive.")
        destination := ""
    } else {
        destination := UA_Auto_LocalPath(Trim(destination))
        if key = "archive_create" && !RegExMatch(destination, "i)\.rar$")
            throw Error("The output archive path must end in .rar.")
        if key = "archive_create" && (source = destination || InStr(StrLower(destination "\"), StrLower(source "\")) = 1)
            throw Error("The archive must be outside the source folder.")
    }
    ; Paths can be outputs of preceding steps; check existence at execution.
    step := Map("type", "module", "action", key, "target", source, "args", destination, "workingDir", "")
    if key = "transfer_missing" || key = "transfer_changed" {
        opts := transferOptions is Map ? transferOptions : Map()
        threadCount := opts.Get("threads", 8)
        fileRules := opts.Get("files", ""), folderRules := opts.Get("folders", "")
        uaRestartable := opts.Get("restartable", true)
        UA_FT_Command({source: source, dest: destination}, key = "transfer_missing" ? 1 : 2, "preview.log", true, threadCount, fileRules, folderRules, uaRestartable)
        step["transferOptions"] := Map("threads", Integer(threadCount), "files", fileRules, "folders", folderRules, "restartable", uaRestartable)
    }
    return step
}

UA_Auto_ModuleBusy() {
    global UA_Auto_ModuleRequest
    return IsObject(UA_Auto_ModuleRequest)
}

UA_Auto_ModuleAlive(request) {
    return !request.Get("cancelled", false) && UA_ModuleEnabled("Automation")
        && UA_ModuleEnabled(request.Get("owner", "Automation")) && UA_Auto_RequestAlive(request)
}

UA_Auto_ModuleCancel(*) {
    global UA_Auto_ModuleRequest
    if IsObject(UA_Auto_ModuleRequest)
        UA_Auto_ModuleRequest["cancelled"] := true
}

UA_Auto_ModuleFinish(request, code) {
    global UA_Auto_ModuleRequest
    if IsObject(UA_Auto_ModuleRequest) && ObjPtr(UA_Auto_ModuleRequest) = ObjPtr(request)
        UA_Auto_ModuleRequest := 0
    UA_Auto_RequestFinish(request, code)
}

UA_Auto_ModuleDispatch(request, step) {
    global UA_Auto_ModuleRequest
    UA_Auto_ModuleRequest := request
    try {
        if !UA_Auto_ModuleAlive(request)
            throw Error("Scheduled request no longer active.")
        step := UA_Auto_ModuleStep(step["action"], step["target"], step.Get("args", ""), step.Get("transferOptions", 0))
        key := step["action"], source := step["target"], dest := step["args"]
        request["owner"] := (key = "folder_move" || key = "transfer_missing" || key = "transfer_changed") ? "Folder Management" : "Archive Files"
        if !FileExist(source)
            throw Error("Configured source is missing.")
        if key = "transfer_missing" || key = "transfer_changed" {
            UA_FT_RunScheduled(request, step)
            return
        }
        if key = "folder_move" {
            if !UA_ModuleEnabled("Folder Management")
                throw Error("Folder Management is disabled.")
            token := UA_Diag_ExclusiveAcquire("file-operations")
            if !IsObject(token) {
                UA_Auto_ModuleFinish(request, 3)
                return
            }
            try {
                plans := UA_FolderMove_Plan([source], dest)
                if !UA_Auto_ModuleAlive(request)
                    throw Error("Scheduled request cancelled.")
                result := UA_FolderMove_Apply(plans, "Scheduled move", true)
            } finally UA_Diag_ExclusiveRelease("file-operations", token)
            UA_Auto_ModuleFinish(request, result["ok"] ? 0 : 1)
            return
        }
        if !UA_ModuleEnabled("Archive Files")
            throw Error("Archive Files is disabled.")
        winrar := GetWinRarPath()
        if winrar = ""
            throw Error("WinRAR is not installed.")
        if key = "archive_create" {
            SplitPath(dest, &name, &parent)
            if !DirExist(parent) || FileExist(dest)
                throw Error("Archive output already exists or its parent folder is missing.")
            ; Stage in a fresh directory. Publish without overwriting any existing
            ; destination, including one created while the archive was running.
            stage := UA_Archive_CreateUniqueFolder(parent "\.UA-Automation-Archive")
            staged := stage "\" name
            tasks := [Map("archivePath", staged, "files", [source], "workingDir", parent, "label", name)]
            request["stage"] := stage, request["staged"] := staged, request["destination"] := dest
            accepted := UA_Archive_StartJob("create_single", tasks, winrar, "",
                UA_Auto_ModuleArchiveDone.Bind(request), UA_Auto_ModuleAlive.Bind(request))
        } else {
            if DirExist(source)
                throw Error("The extraction source must be a file.")
            SplitPath(source, &name, &parent, &ext, &stem)
            tasks := [{file: source, name: name, dir: parent, nameNoExt: stem}]
            accepted := UA_Archive_StartJob("extract", tasks, winrar, "Folder",
                UA_Auto_ModuleArchiveDone.Bind(request), UA_Auto_ModuleAlive.Bind(request))
        }
        if !accepted
            throw Error("The archive queue rejected the request.")
    } catch {
        ; Never recursively delete partial archives or extraction output.
        if request.Has("stage")
            try DirDelete(request["stage"])
        UA_Auto_ModuleFinish(request, 1)
        UA_Diag_Record("Automation", "Scheduled native action", "The configured action could not complete. Check the source, destination and module settings.")
    }
}

UA_Auto_ModuleArchiveDone(request, job) {
    code := 1
    try {
        if job["successes"].Length != job["tasks"].Length || job["failures"].Length
            throw Error("Archive operation failed.")
        if !UA_Auto_ModuleAlive(request)
            throw Error("Request ended before publication.")
        if request.Has("staged") {
            FileMove(request["staged"], request["destination"], false)
            try DirDelete(request["stage"])
        }
        code := 0
    } catch {
        ; The archive module retains originals and partial/staged output.
        UA_Diag_Record("Automation", "Scheduled archive", "Archive failed or was interrupted. Source files and any staged output were retained.")
    } finally UA_Auto_ModuleFinish(request, code)
}
