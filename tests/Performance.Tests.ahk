#Requires AutoHotkey v2.0
#SingleInstance Off
; Exit before the main script registers hooks or opens any user configuration.
Suspend(true)
try {
    PerfChecks()
    ExitApp(0)
} catch as perfFailure {
    FileAppend("FAIL " perfFailure.Message " at " perfFailure.File ":" perfFailure.Line "`n", "*")
    ExitApp(1)
}

PerfAssert(ok, description) {
    if !ok
        throw Error(description)
}

PerfWaitQuiet(state) {
    loop 20 {
        Sleep(25)
        if !state["signal"].Changed()
            return
    }
    throw Error("watch failed to settle")
}

PerfChecks() {
    global UA_Diag_Performance := Map(), UA_StartupStep := UA_Diag_NowMs()
    UA_Diag_StartupStep("test")
    PerfAssert(UA_Diag_Performance["Startup test (ms)"]["count"] = 1, "startup timing")
    corners := UA_HC_DefaultCorners()
    for name, corner in corners
        corner["enabled"] := false
    PerfAssert(!UA_HC_HasTrigger(corners), "inactive corners")
    corners["TopLeft"] := Map("enabled", true, "action", "", "item", Map())
    PerfAssert(UA_HC_HasTrigger(corners), "custom corner")

    for action in UA_Action_BuildCatalog(false)
        PerfAssert(UA_Action_Label(action.key) = action.name, action.key)
    started := UA_Diag_NowMs()
    loop 200 {
        for action in UA_Action_BuildCatalog(false)
            if action.key = "monitor_off"
                break
    }
    rebuild := UA_Diag_NowMs() - started
    started := UA_Diag_NowMs()
    loop 200
        UA_Action_Label("monitor_off")
    FileAppend(Format("200 built-in label lookups, rebuild {:.3f} ms, cached {:.3f} ms`n",
        rebuild, UA_Diag_NowMs() - started), "*")

    SplitPath(A_AhkPath, &exe)
    started := UA_Diag_NowMs()
    loop 5
        PerfAssert(ProcessExist(exe), "running process")
    direct := UA_Diag_NowMs() - started
    results := Map()
    started := UA_Diag_NowMs()
    loop 5
        PerfAssert(UA_Auto_ProcessRunning(exe, results), "shared process result")
    FileAppend(Format("5 duplicate rules, direct {:.3f} ms, shared {:.3f} ms`n",
        direct, UA_Diag_NowMs() - started), "*")
    PerfAssert(results.Count = 1, "one target per tick")
    a := Map("ready", false), b := Map("ready", false)
    baseline := Map("x", Map("signature", "one"))
    UA_Auto_EventStable(a, baseline)
    UA_Auto_EventStable(b, baseline)
    UA_Auto_EventStable(a, Map())
    PerfAssert(b["known"].Count && baseline.Count, "independent rule baselines")

    root := A_Temp "\UA-perf-" DllCall("GetCurrentProcessId") "-" A_TickCount
    DirCreate(root)
    try {
        DirCreate(root "\nested")
        loop 300
            FileAppend("sample", root "\nested\" A_Index ".txt")
        state := Map("includeSubfolders", true, "ready", Map(), "pending", Map(),
            "lastScan", A_TickCount, "lastError", "")
        PerfAssert(UA_FP_ScanDue(root, state), "first scan")
        PerfAssert(state["signal"] && state["signal"].handle, "local watcher")
        PerfAssert(!UA_FP_ScanDue(root, state), "idle skip")
        started := UA_Diag_NowMs()
        loop 5
            snapshot := UA_FP_ExportSnapshot(root, true, [])
        scan := UA_Diag_NowMs() - started
        PerfAssert(snapshot.Count = 301, "recursive sample size")
        ; Drain delayed filesystem events from creating the sample tree.
        PerfWaitQuiet(state)
        started := UA_Diag_NowMs()
        loop 5
            PerfAssert(!UA_FP_ScanDue(root, state), "idle directory")
        FileAppend(Format("5 idle ticks, full snapshots {:.3f} ms, signal checks {:.3f} ms`n",
            scan, UA_Diag_NowMs() - started), "*")
        loop 2 {
            PerfWaitQuiet(state)
            FileAppend("change", root "\nested\new" A_Index ".txt")
            deadline := A_TickCount + 1000
            while !UA_FP_ScanDue(root, state)
                if A_TickCount > deadline
                    throw Error("missed nested write")
                else
                    Sleep(10)
        }
        PerfAssert(UA_FP_ScanDue(root, state, true), "manual scan")
        state["pending"]["x"] := 1
        PerfAssert(UA_FP_ScanDue(root, state), "pending write")
        state["pending"].Clear()
        state["ready"]["x"] := 1
        PerfAssert(UA_FP_ScanDue(root, state), "pending batch")
        state["ready"].Clear()
        state["lastScan"] -= 31000
        PerfAssert(UA_FP_ScanDue(root, state), "periodic reconciliation")
        state["lastScan"] := A_TickCount
        state["signal"] := 0
        PerfAssert(UA_FP_ScanDue(root, state), "polling fallback")
    } finally {
        if IsSet(state)
            state.Clear()
        DirDelete(root, true)
    }
}

#Include ..\Unified-Assist-v2.ahk
