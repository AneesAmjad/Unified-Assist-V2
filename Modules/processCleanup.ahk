; On-demand only. The catalog is the eligibility boundary. Profiles contain
; exact catalog keys, never PIDs, scripts, wildcard patterns or privileges.
UA_Cleanup_Catalog() {
    static catalog := Map(
        "RetailDemo", ["Must review", "Retail Demo", "Keep on store display devices."],
        "Fax", ["Must review", "Fax", "Keep if sending or receiving faxes."],
        "MapsBroker", ["Must review", "Downloaded Maps", "Offline maps may be unavailable."],
        "WMPNetworkSvc", ["Must review", "Media library sharing", "Stops streaming shared media to devices."],
        "AJRouter", ["Normal", "AllJoyn Router", "Keep for AllJoyn smart devices."],
        "XboxGipSvc", ["Normal", "Xbox accessories", "Keep for Xbox controllers and accessories."],
        "XboxNetApiSvc", ["Normal", "Xbox Live networking", "Keep for online gaming."],
        "XblAuthManager", ["Normal", "Xbox Live sign-in", "Xbox sign-in and games may fail."],
        "XblGameSave", ["Think", "Xbox game saves", "Wait for cloud saves to finish first."],
        "wisvc", ["Normal", "Windows Insider", "Keep if using Insider preview builds."],
        "WalletService", ["Normal", "Wallet", "Wallet apps may lose functionality."],
        "icssvc", ["Think", "Mobile Hotspot", "Disconnects devices using your hotspot."],
        "PhoneSvc", ["Normal", "Phone Service", "May interrupt calling and phone integration."],
        "WiaRpc", ["Normal", "Still image events", "Camera and scanner launches may stop."],
        "stisvc", ["Think", "Image Acquisition", "Interrupts scanner or camera use."],
        "lfsvc", ["Think", "Geolocation", "Location and geofence features may fail."],
        "Spooler", ["Think", "Print Spooler", "Stops printing, including Print to PDF."],
        "WSearch", ["Think", "Windows Search", "File and email searches may be incomplete."],
        "AdobeARMservice", ["Normal", "Acrobat Update Service", "Wait for Adobe updates to finish first.", "Updates"],
        "gupdate", ["Normal", "Google Update", "Wait for Google app updates to finish first.", "Updates"],
        "gupdatem", ["Normal", "Google Update (manual)", "Wait for Google app updates to finish first.", "Updates"],
        "edgeupdate", ["Normal", "Edge Update", "Wait for browser updates to finish first.", "Updates"],
        "edgeupdatem", ["Normal", "Edge Update (manual)", "Wait for browser updates to finish first.", "Updates"],
        "adobearm.exe", ["Normal", "Acrobat updater", "Check that no Adobe update is in progress.", "Updates"],
        "acrotray.exe", ["Normal", "Acrobat tray", "PDF conversion shortcuts may stop working."],
        "adobeipcbroker.exe", ["Think", "Adobe IPC Broker", "Close Adobe apps first. Integration may stop."],
        "acrobatnotificationclient.exe", ["Must review", "Acrobat notifications", "Optional notices may be missed."],
        "googleupdate.exe", ["Normal", "Google Update", "Skip while installing. Updates may be delayed.", "Updates"],
        "googleupdater.exe", ["Normal", "Google Updater", "Skip while installing. Updates may be delayed.", "Updates"],
        "microsoftedgeupdate.exe", ["Normal", "Edge updater", "Skip while installing. Updates may be delayed.", "Updates"],
        "chrome.exe", ["Think", "Google Chrome", "Ends background extensions and downloads."],
        "msedge.exe", ["Think", "Microsoft Edge", "Ends background extensions and downloads."],
        "vivaldi.exe", ["Think", "Vivaldi", "Ends background extensions and downloads."],
        "brave.exe", ["Think", "Brave", "Ends background extensions and downloads."],
        "firefox.exe", ["Think", "Firefox", "Check for downloads and pending session saves."],
        "widgetboard.exe", ["Must review", "Windows Widgets", "Optional widget board may restart."],
        "widgets.exe", ["Must review", "Windows Widgets", "Optional widgets may restart."],
        "microsoftstartfeedprovider.exe", ["Must review", "Microsoft Start", "Optional news feed may restart."],
        "phoneexperiencehost.exe", ["Normal", "Phone Link", "Phone notifications and calls may stop."],
        "spotify.exe", ["Normal", "Spotify", "Stops playback and offline downloads."],
        "steam.exe", ["Think", "Steam", "Check games, downloads and cloud saves first."],
        "epicgameslauncher.exe", ["Think", "Epic Games", "Check games and downloads first."],
        "discord.exe", ["Think", "Discord", "Disconnects calls and notifications."],
        "ms-teams.exe", ["Think", "Teams", "Disconnects meetings and notifications."],
        "slack.exe", ["Think", "Slack", "Disconnects calls and notifications."],
        "onedrive.exe", ["Think", "OneDrive", "Check sync first. Changes may stay local."],
        "dropbox.exe", ["Think", "Dropbox", "Check sync first. Changes may stay local."],
        "sharex.exe", ["Normal", "ShareX", "Capture shortcuts and uploads will stop."],
        "everything.exe", ["Normal", "Everything", "File search shortcuts may stop."],
        "githubdesktop.exe", ["Think", "GitHub Desktop", "Wait for all Git operations to finish."],
        "jusched.exe", ["Normal", "Java update scheduler", "Next update check may be delayed.", "Updates"])
    return catalog
}

UA_Cleanup_Name(value) {
    name := Trim(value)
    if !RegExMatch(name, "^[^\x00-\x1f]{1,60}$")
        throw Error("Enter a profile name of 1 to 60 characters.")
    return name
}

UA_Cleanup_Load(path) {
    profiles := Map()
    profiles.CaseSense := "Off"
    if !FileExist(path)
        return profiles
    if FileGetSize(path) > 524288
        throw Error("The cleanup profile file is too large.")
    data := Json.parse(FileRead(path, "UTF-8"), false, true)
    if !(data is Map) || data.Get("version", 0) != 1 || !(data.Get("profiles", 0) is Map)
        throw Error("Invalid cleanup profile file. The original file was preserved.")
    for name, entries in data["profiles"] {
        if !(entries is Array) || profiles.Has(name) || UA_Cleanup_Name(name) != name
            throw Error("Invalid or duplicate cleanup profile.")
        checked := Map()
        for exe in entries {
            if !(exe is String) || !UA_Cleanup_Catalog().Has(exe) || checked.Has(exe)
                throw Error("A cleanup profile contains an unknown or duplicate program.")
            checked[exe] := true
        }
        profiles[name] := entries
    }
    return profiles
}

UA_Cleanup_Save(path, profiles) {
    if profiles.Count > 100
        throw Error("Keep at most 100 cleanup profiles.")
    UA_Config_Write(path, Map("version", 1, "profiles", profiles))
}

; Enumerate once per explicit scan. Restrict queries to known names.
UA_Cleanup_Pids() {
    found := Map(), catalog := UA_Cleanup_Catalog()
    snap := DllCall("kernel32\CreateToolhelp32Snapshot", "UInt", 2, "UInt", 0, "Ptr")
    if snap = -1
        throw OSError()
    try {
        entry := Buffer(A_PtrSize = 8 ? 568 : 556, 0)
        NumPut("UInt", entry.Size, entry)
        if !DllCall("kernel32\Process32FirstW", "Ptr", snap, "Ptr", entry)
            throw OSError()
        loop {
            exe := StrLower(StrGet(entry.Ptr + (A_PtrSize = 8 ? 44 : 36), "UTF-16"))
            if catalog.Has(exe) && !UA_Cleanup_IsService(exe) {
                if !found.Has(exe)
                    found[exe] := []
                found[exe].Push(NumGet(entry, 8, "UInt"))
            }
            if !DllCall("kernel32\Process32NextW", "Ptr", snap, "Ptr", entry) {
                if A_LastError != 18
                    throw OSError()
                break
            }
        }
    } finally DllCall("CloseHandle", "Ptr", snap)
    return found
}

UA_Cleanup_Visible() {
    visible := Map(), prior := A_DetectHiddenWindows
    DetectHiddenWindows(false)
    try {
        for hwnd in WinGetList() {
            pid := UA_App_WindowPid(hwnd)
            if pid
                visible[pid] := true
        }
    } finally DetectHiddenWindows(prior)
    return visible
}

UA_Cleanup_Identity(handle, pid, exe) {
    if !UA_Cleanup_Catalog().Has(exe) || UA_Cleanup_IsService(exe) || UA_App_IsProtectedProcess(exe, pid, DllCall("GetCurrentProcessId", "UInt"))
        throw Error("Protected")
    if !UA_Pause_Alive(handle) || DllCall("GetProcessId", "Ptr", handle, "UInt") != pid
        throw Error("Exited")
    own := 0, session := 0, criticalFlag := 0
    if !DllCall("ProcessIdToSessionId", "UInt", DllCall("GetCurrentProcessId", "UInt"), "UInt*", &own)
        || !DllCall("ProcessIdToSessionId", "UInt", pid, "UInt*", &session) || !own || session != own
        throw Error("Service or other session")
    if !DllCall("IsProcessCritical", "Ptr", handle, "Int*", &criticalFlag) || criticalFlag
        throw Error("Protected")
    UA_Pause_ValidateOwner(handle)
    chars := 32768, buf := Buffer(chars * 2)
    if !DllCall("QueryFullProcessImageNameW", "Ptr", handle, "UInt", 0, "Ptr", buf, "UInt*", &chars)
        throw Error("Unverified")
    path := StrGet(buf, chars, "UTF-16")
    SplitPath(path, &leaf)
    if leaf != exe || !UA_Pause_PathEligible(path, leaf) || UA_Pause_Status(pid) != "Not managed"
        throw Error("Protected or paused")
    return {pid:pid, created:UA_Pause_Created(handle), path:path}
}

UA_Cleanup_Scan(includeServices := true) {
    groups := UA_Cleanup_Pids(), visible := UA_Cleanup_Visible(), result := Map()
    for exe, ids in groups {
        group := {members:Map(), count:ids.Length, bytes:0, measured:0, blocked:""}
        result[exe] := group
        for pid in ids {
            if visible.Has(pid)
                group.blocked := "Open window"
            h := DllCall("OpenProcess", "UInt", 0x101000, "Int", 0, "UInt", pid, "Ptr")
            if !h {
                group.blocked := "Protected"
                continue
            }
            try {
                group.members[pid] := UA_Cleanup_Identity(h, pid, exe)
                counters := Buffer(A_PtrSize = 8 ? 80 : 44, 0)
                NumPut("UInt", counters.Size, counters)
                if DllCall("psapi\GetProcessMemoryInfo", "Ptr", h, "Ptr", counters, "UInt", counters.Size) {
                    group.bytes += NumGet(counters, counters.Size - A_PtrSize, "UPtr")
                    group.measured++
                }
            } catch {
                group.blocked := "Protected"
            } finally DllCall("CloseHandle", "Ptr", h)
        }
    }
    if includeServices {
        for key in UA_Cleanup_Catalog()
            if UA_Cleanup_IsService(key)
                result[key] := UA_Cleanup_Service(key)
    }
    return result
}

UA_Cleanup_Same(before, after) {
    if !before || !after || before.blocked != "" || after.blocked != ""
        return false
    if before.HasOwnProp("servicePid")
        return after.HasOwnProp("servicePid") && before.servicePid && before.servicePid = after.servicePid
    if after.HasOwnProp("servicePid")
        || !before.count || before.count != after.count
        || before.count != before.members.Count || after.count != after.members.Count
        return false
    for pid, item in before.members {
        fresh := after.members.Get(pid, 0)
        if !fresh || fresh.created != item.created || fresh.path != item.path
            return false
    }
    return true
}

; Validate the entire reviewed group before ending any member. A replacement
; process can never inherit the access handle of the reviewed instance.
UA_Cleanup_EndGroup(exe, group) {
    handles := Map(), ended := 0
    try {
        for pid, item in group.members {
            h := DllCall("OpenProcess", "UInt", 0x101001, "Int", 0, "UInt", pid, "Ptr")
            if !h
                throw Error("Access denied or exited")
            handles[pid] := h
            identity := UA_Cleanup_Identity(h, pid, exe)
            if identity.created != item.created || identity.path != item.path
                throw Error("Process changed")
        }
        visible := UA_Cleanup_Visible()
        for pid in handles
            if visible.Has(pid)
                throw Error("Window opened")
        for pid, h in handles {
            if DllCall("TerminateProcess", "Ptr", h, "UInt", 1)
                && DllCall("WaitForSingleObject", "Ptr", h, "UInt", 500, "UInt") = 0
                ended++
        }
        return ended " of " handles.Count " confirmed ended"
    } catch as err {
        return "Skipped (changed or protected)"
    } finally {
        for pid, h in handles
            DllCall("CloseHandle", "Ptr", h)
    }
}

UA_Cleanup_IsService(key) => !InStr(key, ".exe") && UA_Cleanup_Catalog().Has(key)

; Query the local service by exact short name. Never open its host for termination.
UA_Cleanup_Service(key) {
    item := {blocked:"Unavailable", servicePid:0, admin:false, count:0}
    if !UA_Cleanup_IsService(key)
        return item
    scm := DllCall("advapi32\OpenSCManagerW", "Ptr", 0, "Ptr", 0, "UInt", 1, "Ptr")
    if !scm
        return item
    service := 0
    try {
        service := DllCall("advapi32\OpenServiceW", "Ptr", scm, "Str", key, "UInt", 4, "Ptr")
        if !service {
            item.blocked := A_LastError = 1060 ? "Not installed" : "Unavailable"
            return item
        }
        data := Buffer(36, 0), used := 0
        if !DllCall("advapi32\QueryServiceStatusEx", "Ptr", service, "UInt", 0,
            "Ptr", data, "UInt", data.Size, "UInt*", &used)
            return item
        status := NumGet(data, 4, "UInt")
        if status = 1 {
            item.blocked := "Stopped"
            return item
        }
        if status != 4 {
            item.blocked := status = 3 ? "Stopping" : "Busy or paused"
            return item
        }
        item.count := 1
        item.servicePid := NumGet(data, 28, "UInt")
        if !(NumGet(data, 0, "UInt") & 0x30) || !(NumGet(data, 8, "UInt") & 1) || !item.servicePid {
            item.blocked := "Cannot stop"
            return item
        }
        access := DllCall("advapi32\OpenServiceW", "Ptr", scm, "Str", key, "UInt", 0x20, "Ptr")
        if access
            DllCall("advapi32\CloseServiceHandle", "Ptr", access)
        else
            item.admin := true
        item.blocked := ""
        return item
    } finally {
        if service
            DllCall("advapi32\CloseServiceHandle", "Ptr", service)
        DllCall("advapi32\CloseServiceHandle", "Ptr", scm)
    }
}

UA_Cleanup_StopService(key, reviewed) {
    if !UA_Cleanup_IsService(key)
        return "Skipped"
    fresh := UA_Cleanup_Service(key)
    if !UA_Cleanup_Same(reviewed, fresh) || fresh.admin != reviewed.admin
        return "Skipped (status changed)"
    ; Use the Windows system binary with a catalog constant, never a shell or
    ; user-provided arguments. No force, dependent stops or configuration edits.
    try {
        command := (fresh.admin ? "*RunAs " : "") '"' A_WinDir '\System32\sc.exe" stop ' key
        code := RunWait(command, A_WinDir "\System32", "Hide")
        if code
            return "Windows declined stop (" code ")"
        loop 12 {
            current := UA_Cleanup_Service(key)
            if current.blocked = "Stopped"
                return "Stopped"
            if current.blocked != "Stopping"
                return "Stop requested, check status"
            Sleep(100)
        }
        return "Stop pending"
    } catch {
        return "Skipped (cancelled or denied)"
    }
}

; Build a frozen review from this scan. Inactive choices stay in the profile.
UA_Cleanup_Plan(chosen, snapshot) {
    pending := [], lines := "", skipped := "", admins := 0
    for key in chosen {
        if !UA_Cleanup_Catalog().Has(key)
            continue
        item := snapshot.Get(key, 0)
        if !item || item.blocked != "" {
            skipped .= key "  —  " (item ? item.blocked : "Not running") "`r`n"
            continue
        }
        pending.Push(key)
        if UA_Cleanup_IsService(key) {
            admins += item.admin
            action := item.admin ? "Stop service (admin)" : "Stop service"
        } else
            action := "End " item.count " process(es)"
        lines .= key "  —  " action "  —  " UA_Cleanup_Catalog()[key][3] "`r`n"
    }
    if skipped != ""
        lines .= "`r`nSkipped this time`r`n" skipped
    return {pending:pending, lines:lines, admins:admins}
}

UA_Cleanup_Show(*) {
    static panel := 0
    if !UA_ModuleEnabled("Process Cleanup") {
        MsgBox("Enable Process Cleanup in Tray > Modules first.", "Process Cleanup")
        return
    }
    if !panel
        panel := UA_Cleanup_Panel()
    panel.Open()
}

class UA_Cleanup_Panel {
    static visiblePanel := 0

    ; An owned window stays above its owner even when the owner gets focus.
    ; Detach before Running Programs destroys its window so this panel survives.
    static SetRunningProgramsOwner(owner := 0) {
        panel := this.visiblePanel
        if panel
            panel.win.Opt(owner ? "+Owner" owner.Hwnd : "-Owner")
    }

    busy := false
    __New(path := "") {
        this.path := path != "" ? path : UA_GetConfigPath("ProcessCleanup.json")
        g := Gui("+Resize +MinSize940x530", "Process Cleanup")
        this.win := g
        Theme.ApplyWindow(g)
        g.SetFont("s13 Bold")
        g.Add("Text", "x16 y14 w800 h30", "Choose what to stop this time")
        g.SetFont("s9 Norm")
        g.Add("Text", "x16 y48 w915 h22", "Must review = optional if unused      |      Normal = feature may stop      |      Think = check for active work or sync first")
        this.profile := g.Add("ComboBox", "x16 y78 w240 R10")
        this.profile.OnEvent("Change", ObjBindMethod(this, "ProfileChanged"))
        for spec in [[268,105,"Save profile","Save"],[381,85,"Delete","DeleteProfile"],[480,95,"Rescan","Rescan"]]
            g.Add("Button", "x" spec[1] " y76 w" spec[2] " h29", spec[3]).OnEvent("Click", ObjBindMethod(this, spec[4]))
        g.Add("Text", "x590 y82 w320 h22", "Type a name or pick a saved profile.")
        g.Add("Text", "x16 y121 w86 h22", "Quick select")
        for choice in ["All", "None", "Must review", "Normal", "Think", "Updates"]
            g.Add("Button", "x+6 y115 w98 h29", choice).OnEvent("Click", ObjBindMethod(this, "QuickSelect", choice))
        g.Add("Text", "x+12 y121 w180 h22", "Replaces current checks")
        this.list := g.Add("ListView", "x16 y156 w948 h302 Checked -Multi -SortHdr",
            ["Review", "Type", "Program or service", "State", "MiB", "Executable / service ID", "What to check"])
        for idx, width in [94, 65, 151, 104, 50, 189, 370]
            this.list.ModifyCol(idx, width)
        this.list.ModifyCol(5, "Right")
        this.list.OnEvent("ItemCheck", ObjBindMethod(this, "Count"))
        this.status := g.Add("Text", "x16 y468 w900 h22")
        this.hint := g.Add("Text", "x16 y500 w710 h44", "Checks are saved only when you save a profile. Open apps are skipped. Services may ask for admin approval. Windows or an app can restart stopped items.")
        this.runButton := g.Add("Button", "x780 y498 w182 h36", "Review and run once...")
        this.runButton.OnEvent("Click", ObjBindMethod(this, "Review"))
        g.OnEvent("Size", ObjBindMethod(this, "Resize"))
        g.OnEvent("Close", ObjBindMethod(this, "Close"))
        g.OnEvent("Escape", ObjBindMethod(this, "Close"))
        Theme.ApplyControls(g)
    }

    Resize(g, mode, w, h) {
        if mode = -1
            return
        this.list.Move(16, 156, w-32, h-248)
        this.status.Move(16, h-82, w-32)
        this.hint.Move(16, h-50, w-240)
        this.runButton.Move(w-198, h-52)
    }

    Close(*) {
        if !this.busy {
            this.win.Hide()
            UA_Cleanup_Panel.SetRunningProgramsOwner()
            UA_Cleanup_Panel.visiblePanel := 0
        }
        return true
    }

    Open() {
        global RunningProgGui
        if this.busy
            return
        if !DllCall("IsWindowVisible", "Ptr", this.win.Hwnd) {
            try this.ReloadProfiles()
            catch as err {
                MsgBox(err.Message "`n" this.path, "Cannot load cleanup profiles", "Icon!")
                return
            }
            this.Populate([])
        }
        UA_Cleanup_Panel.visiblePanel := this
        if IsSet(RunningProgGui) && UA_RP_IsLive()
            UA_Cleanup_Panel.SetRunningProgramsOwner(RunningProgGui)
        this.win.Show("w1100 h580")
    }

    ReloadProfiles(name := "") {
        this.profiles := UA_Cleanup_Load(this.path)
        names := []
        for label in this.profiles
            names.Push(label)
        this.profile.Delete()
        if names.Length
            this.profile.Add(names)
        this.profile.Text := name
    }

    ProfileChanged(*) {
        if !this.busy && this.profile.Value && this.profiles.Has(this.profile.Text)
            this.Apply(this.profiles[this.profile.Text])
    }

    QuickSelect(choice, *) {
        if this.busy
            return
        entries := []
        for key, spec in UA_Cleanup_Catalog()
            if choice = "All" || choice = spec[1] || (spec.Has(4) && choice = spec[4])
                entries.Push(key)
        this.Apply(entries)
    }

    Apply(entries) {
        checked := Map()
        for key in entries
            checked[key] := true
        loop this.list.GetCount()
            this.list.Modify(A_Index, checked.Has(this.list.GetText(A_Index, 6)) ? "Check" : "-Check")
        this.Count()
    }

    Selected() {
        keys := [], row := 0
        while row := this.list.GetNext(row, "Checked")
            keys.Push(this.list.GetText(row, 6))
        return keys
    }

    Count(*) {
        selected := this.Selected(), ready := 0
        for key in selected {
            item := this.snapshot.Get(key, 0)
            if item && item.blocked = ""
                ready++
        }
        this.status.Text := selected.Length " checked    |    " ready " available now    |    MiB shows private memory for apps only. Stopped and absent items can be saved."
        this.runButton.Enabled := ready > 0
    }

    Populate(entries) {
        this.snapshot := UA_Cleanup_Scan()
        this.list.Opt("-Redraw")
        try {
            this.list.Delete()
            ; Show eligible items first. Keep the full portable catalog below.
            for bucket in [1, 2, 3] {
                for level in ["Must review", "Normal", "Think"] {
                    for key, spec in UA_Cleanup_Catalog() {
                        if spec[1] != level
                            continue
                        item := this.snapshot.Get(key, 0)
                        category := !item || !item.count ? 3 : (item.blocked = "" ? 1 : 2)
                        if category != bucket
                            continue
                        state := item ? item.blocked : "Not running"
                        memory := ""
                        if UA_Cleanup_IsService(key) {
                            if state = ""
                                state := item.admin ? "Needs admin" : "Running"
                        } else if item {
                            if state = ""
                                state := "Running (" item.count ")"
                            if item.measured = item.count
                                memory := Round(item.bytes / 1048576, 1)
                        }
                        this.list.Add("", spec[1], UA_Cleanup_IsService(key) ? "Service" : "App", spec[2], state, memory, key, spec[3])
                    }
                }
            }
            this.Apply(entries)
        } finally this.list.Opt("+Redraw")
    }

    Clear(*) {
        if !this.busy {
            this.profile.Text := ""
            this.Apply([])
        }
    }

    Rescan(*) {
        if !this.busy
            this.Populate(this.Selected())
    }

    Save(*) {
        if this.busy
            return
        try {
            name := UA_Cleanup_Name(this.profile.Text)
            entries := this.Selected()
            if !entries.Length
                throw Error("Check at least one program or service first.")
            profiles := UA_Cleanup_Load(this.path)
            if profiles.Has(name) && MsgBox("Replace profile “" name "”?", "Process Cleanup", "YesNo Default2 Owner" this.win.Hwnd) != "Yes"
                return
            profiles[name] := entries
            UA_Cleanup_Save(this.path, profiles)
            this.ReloadProfiles(name)
            this.status.Text := "Saved " entries.Length " choices to " this.path
        } catch as err
            MsgBox(err.Message, "Cannot save profile", "Icon! Owner" this.win.Hwnd)
    }

    DeleteProfile(*) {
        if this.busy
            return
        try {
            name := this.profile.Text
            profiles := UA_Cleanup_Load(this.path)
            if !profiles.Has(name)
                throw Error("Choose a saved profile first.")
            if MsgBox("Delete profile “" name "”?", "Process Cleanup", "YesNo Default2 Owner" this.win.Hwnd) != "Yes"
                return
            profiles.Delete(name)
            UA_Cleanup_Save(this.path, profiles)
            this.ReloadProfiles()
            this.Clear()
        } catch as err
            MsgBox(err.Message, "Cannot delete profile", "Icon! Owner" this.win.Hwnd)
    }

    Confirm(plan) {
        approved := false
        dialog := Gui("+Owner" this.win.Hwnd, "Confirm one-time cleanup")
        Theme.ApplyWindow(dialog)
        dialog.Add("Text", "xm w740 h42", "Unsaved work can be lost. Save files and finish updates first. "
            . (plan.admins ? plan.admins " service(s) may each request administrator approval." : "No startup settings will change."))
        dialog.Add("Edit", "xm w740 h290 ReadOnly -Wrap +HScroll", plan.lines)
        dialog.Add("Button", "xm w110 h32 Default", "Cancel").OnEvent("Click", (*) => dialog.Hide())
        dialog.Add("Button", "x+10 w180 h32", "Run once (" plan.pending.Length ")").OnEvent("Click", Approve)
        dialog.OnEvent("Escape", (*) => dialog.Hide())
        Theme.ApplyControls(dialog)
        this.win.Opt("+Disabled")
        prior := A_DetectHiddenWindows
        try {
            DetectHiddenWindows(false)
            dialog.Show()
            WinWaitClose("ahk_id " dialog.Hwnd)
        } finally {
            DetectHiddenWindows(prior)
            this.win.Opt("-Disabled")
            dialog.Destroy()
        }
        return approved

        Approve(*) {
            approved := true
            dialog.Hide()
        }
    }

    Review(*) {
        if this.busy || !UA_ModuleEnabled("Process Cleanup")
            return
        this.busy := true
        try {
            chosen := this.Selected()
            this.Populate(chosen)
            plan := UA_Cleanup_Plan(chosen, this.snapshot)
            if !plan.pending.Length {
                MsgBox("No checked items can be stopped now.", "Process Cleanup", "Owner" this.win.Hwnd)
                return
            }
            if !this.Confirm(plan)
                return
            report := "", apps := 0
            for key in plan.pending {
                if !UA_ModuleEnabled("Process Cleanup")
                    break
                item := this.snapshot[key]
                if UA_Cleanup_IsService(key)
                    outcome := UA_Cleanup_StopService(key, item)
                else {
                    if !apps
                        apps := UA_Cleanup_Scan(false)
                    fresh := apps.Get(key, 0)
                    outcome := UA_Cleanup_Same(item, fresh) ? UA_Cleanup_EndGroup(key, item) : "Skipped (status changed)"
                }
                report .= key "  —  " outcome "`n"
            }
            this.Populate(chosen)
            MsgBox(report, "Cleanup results", "Owner" this.win.Hwnd)
        } finally this.busy := false
    }
}
