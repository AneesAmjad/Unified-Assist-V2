#Requires AutoHotkey v2.0
#SingleInstance Off
#ErrorStdOut
; No startup, real user profiles, process termination or service stops.
Suspend(true)
try {
    CleanupChecks()
    ExitApp(0)
} catch as cleanupFailure {
    FileAppend("FAIL " cleanupFailure.Message " at " cleanupFailure.File ":" cleanupFailure.Line Chr(10), "*")
    ExitApp(1)
}

CleanupAssert(condition, label) {
    if !condition
        throw Error(label)
    FileAppend("PASS " label Chr(10), "*")
}

; Exercise only the confirmation dialog, never the execution method.
CleanupPreviewClick(button) {
    title := "Confirm one-time cleanup ahk_pid " DllCall("GetCurrentProcessId")
    if WinExist(title)
        ControlClick(button, title)
}

CleanupPreviewTimeout() {
    FileAppend("FAIL Confirmation did not close" Chr(10), "*")
    ExitApp(1)
}

CleanupChecks() {
    global RunningProgGui, ogcRP_EditSearch, ogcRP_List
    catalog := UA_Cleanup_Catalog()
    CleanupAssert(UA_Cleanup_IsService("Fax") && !UA_Cleanup_IsService("chrome.exe"), "Service and process separation")
    for key in ["svchost.exe", "winlogon.exe", "explorer.exe", "cmd.exe", "Update.exe", "WinDefend", "wuauserv", "BFE", "RpcSs", "Fax & calc"]
        CleanupAssert(!catalog.Has(key) && !UA_Cleanup_IsService(key), "Excluded " key)
    first := {blocked:"", count:1, members:Map(100, {created:1, path:"test"})}
    next := {blocked:"", count:1, members:Map(100, {created:1, path:"test"})}
    CleanupAssert(UA_Cleanup_Same(first, next), "Unchanged group")
    next.members[100].created := 2
    CleanupAssert(!UA_Cleanup_Same(first, next), "PID reuse")
    next.members[100].created := 1
    next.blocked := "Open window"
    CleanupAssert(!UA_Cleanup_Same(first, next), "Window opened")
    next.blocked := "", next.count := 2
    CleanupAssert(!UA_Cleanup_Same(first, next), "Group changed")
    CleanupAssert(!UA_Cleanup_Same({blocked:"",servicePid:2}, {blocked:"",servicePid:3}), "Service host changed")
    CleanupAssert(!UA_Cleanup_Same({blocked:"",servicePid:2}, {blocked:"Stopped",servicePid:2}), "Stopped service")
    p := A_Temp "\UA-CleanupTest-" DllCall("GetCurrentProcessId") "-" A_TickCount ".json"
    try {
        panel := UA_Cleanup_Panel(p)
        RunningProgGui := Gui("+AlwaysOnTop", "Test Running Programs")
        ogcRP_EditSearch := RunningProgGui.Add("Edit")
        ogcRP_List := RunningProgGui.Add("ListView", "w180 h100", ["Program"])
        RunningProgGui.Show("NA")
        panel.Open()
        CleanupAssert(DllCall("GetWindow", "Ptr", panel.win.Hwnd, "UInt", 4, "Ptr") = RunningProgGui.Hwnd,
            "Cleanup stays above Running Programs")
        panel.Close()
        CleanupAssert(UA_RP_IsLive() && !UA_Cleanup_Panel.visiblePanel, "Closing cleanup preserves Running Programs")
        panel.Open()
        UA_RP_GuiClose()
        CleanupAssert(DllCall("IsWindowVisible", "Ptr", panel.win.Hwnd), "Cleanup survives owner closing")
        panel.Close()
        preview := UA_Cleanup_Plan(["Fax","chrome.exe","msedge.exe","svchost.exe","MapsBroker"],
            Map("Fax", {blocked:"",servicePid:2,admin:true}, "chrome.exe", first,
                "msedge.exe", {blocked:"Open window"}, "svchost.exe", first))
        CleanupAssert(preview.pending.Length = 2 && preview.pending[1] = "Fax"
            && preview.pending[2] = "chrome.exe" && preview.admins = 1
            && InStr(preview.lines,"Open window") && !InStr(preview.lines,"svchost.exe"), "Review excludes unavailable and unknown items")
        SetTimer(CleanupPreviewTimeout, -12000)
        SetTimer(CleanupPreviewClick.Bind("Button1"), -500)
        CleanupAssert(!panel.Confirm(preview), "Cancel returns without approval")
        SetTimer(CleanupPreviewClick.Bind("Button2"), -500)
        CleanupAssert(panel.Confirm(preview), "Run once approves only the displayed plan")
        SetTimer(CleanupPreviewTimeout, 0)
        CleanupAssert(panel.list.GetCount() = catalog.Count, "Complete portable catalog")
        CleanupAssert(!panel.Selected().Length && !panel.runButton.Enabled, "Empty selection on open")
        panel.QuickSelect("All")
        CleanupAssert(panel.Selected().Length = catalog.Count, "All checks the full catalog")
        for level in ["Must review", "Normal", "Think", "Updates"] {
            panel.QuickSelect(level)
            selected := Map()
            for key in panel.Selected()
                selected[key] := true
            for key, spec in catalog {
                updater := !!RegExMatch(spec[2], "i)update")
                if updater && spec[1] != "Normal"
                    throw Error("Unexpected updater risk level " key)
                if selected.Has(key) != (level = "Updates" ? updater : spec[1] = level)
                    throw Error("Wrong selection for " level " / " key)
            }
            CleanupAssert(selected.Count > 0, "Quick select " level)
        }
        panel.QuickSelect("None")
        CleanupAssert(!panel.Selected().Length && !panel.runButton.Enabled, "None clears checks and disables run")
        CleanupAssert(panel.snapshot.Has("Fax") && panel.snapshot.Has("WSearch"), "Live service status read")
        liveApps := 0, liveServices := 0
        for key, group in panel.snapshot {
            if group.count {
                if UA_Cleanup_IsService(key)
                    liveServices++
                else
                    liveApps++
            }
        }
        FileAppend("Observed " liveServices " running catalog services and " liveApps " app groups" Chr(10), "*")
        panel.Apply(["Fax","chrome.exe"])
        panel.Rescan()
        CleanupAssert(panel.Selected().Length = 2, "Checks retained on rescan")
        panel.profile.Text := "Focus"
        panel.Save()
        profiles := UA_Cleanup_Load(p)
        CleanupAssert(profiles["focus"].Length = 2, "Profile round-trip")
        panel.Clear()
        panel.profile.Choose(1)
        panel.ProfileChanged()
        CleanupAssert(panel.Selected().Length = 2, "Profile selection restores checks only")
        panel.win.Destroy()
        for bad in ["svchost.exe", "WinDefend", "Fax /start", "*", "chrome.exe --flag"] {
            UA_Config_Write(p, Map("version",1,"profiles",Map("Invalid",[bad])))
            rejected := false
            try UA_Cleanup_Load(p)
            catch
                rejected := true
            CleanupAssert(rejected, "Invalid profile rejected " bad)
        }
    } finally {
        if FileExist(p)
            FileDelete(p)
    }
}
#Include ..\Unified-Assist-v2.ahk
