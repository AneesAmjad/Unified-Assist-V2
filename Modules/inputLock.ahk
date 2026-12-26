; Temporary keyboard/mouse guard; active locks are never restored at startup.
global UA_IL_Duration := 120
global UA_IL_Ready := false
global UA_IL_Error := ""
global UA_IL_WorkerPid := 0
global UA_IL_WorkerHandle := 0
global UA_IL_WorkerHwnd := 0
global UA_IL_Mode := ""
global UA_IL_State := "Unlocked"
global UA_IL_Deadline := 0
global UA_IL_StartTime := 0
global UA_IL_LockDuration := 0
global UA_IL_Message := 0
global UA_IL_Gui := 0
global UA_IL_Controls := Map()

UA_IL_Init(*) {
    global UA_IL_Ready, UA_IL_Duration, UA_IL_Error, UA_IL_Message
    if UA_IL_Ready
        return
    UA_IL_Ready := true
    path := UA_GetConfigPath("InputLock.json")
    if FileExist(path) {
        try {
            data := Json.parse(FileRead(path, "UTF-8"), false, true)
            if !(data is Map)
                throw Error("Invalid Input Lock configuration.")
            UA_IL_Duration := UA_IL_ValidateDuration(data.Get("durationSeconds", 120))
        } catch as err {
            UA_IL_Error := err.Message
            UA_Diag_Record("Input Lock", "Load settings", err)
        }
    }
    UA_IL_Message := DllCall("RegisterWindowMessageW", "Str", "UnifiedAssist.InputLock.v1", "UInt")
    OnMessage(UA_IL_Message, UA_IL_Receive)
    OnExit(UA_IL_Exit)
}

UA_IL_ValidateDuration(value) {
    if !IsInteger(value) || value < 5 || value > 3600
        throw Error("Automatic unlock must be from 5 to 3600 seconds.")
    return value + 0
}

UA_IL_SaveDuration(value) {
    global UA_IL_Duration, UA_IL_Error
    if UA_IL_Error != ""
        throw Error("Fix InputLock.json before saving: " UA_IL_Error)
    value := UA_IL_ValidateDuration(value)
    path := UA_GetConfigPath("InputLock.json"), temporary := path ".tmp"
    try {
        if FileExist(temporary)
            FileDelete(temporary)
        FileAppend(Json.stringify(Map("durationSeconds", value)), temporary, "UTF-8")
        FileMove(temporary, path, true), UA_IL_Duration := value
    } catch as err {
        try FileDelete(temporary)
        throw err
    }
}

UA_IL_IsLocked() => UA_IL_WorkerHandle != 0

UA_IL_Start(mode, *) {
    global UA_IL_WorkerPid, UA_IL_WorkerHandle, UA_IL_WorkerHwnd, UA_IL_Mode, UA_IL_State, UA_IL_StartTime, UA_IL_LockDuration
    if !UA_ModuleEnabled("Input Lock")
        return false
    if !Map("keyboard", 1, "mouse", 1, "both", 1).Has(mode)
        throw Error("Choose keyboard, mouse or both.")
    UA_Auto_Stop()
    UA_IL_Init(), UA_IL_Unlock()
    if UA_IL_Error != "" {
        UA_IL_State := UA_IL_Error
        UA_IL_Refresh()
        return false
    }
    worker := A_ScriptDir "\Modules\inputLockWorker.ahk"
    if !FileExist(worker)
        throw Error("Input Lock worker is missing: " worker)
    try {
        UA_IL_LockDuration := UA_IL_Duration
        command := '"' A_AhkPath '" "' worker '" ' mode ' ' UA_IL_LockDuration ' ' A_ScriptHwnd ' ' DllCall("GetCurrentProcessId", "UInt")
        Run(command,, "Hide", &pid)
        UA_IL_WorkerPid := pid
        UA_IL_WorkerHandle := DllCall("OpenProcess", "UInt", 0x101001, "Int", false, "UInt", pid, "Ptr")
        if !UA_IL_WorkerHandle {
            ; The worker cannot install hooks until the controller grants the
            ; handshake. An unsupervised worker times out without locking.
            throw Error("Could not supervise the Input Lock worker.")
        }
        UA_IL_WorkerHwnd := 0, UA_IL_Mode := mode, UA_IL_State := "Release keys and mouse buttons to start the lock."
        UA_IL_StartTime := A_TickCount
        SetTimer(UA_IL_Poll, 250)
        UA_IL_Refresh()
        return true
    } catch as err {
        UA_IL_Unlock(), UA_IL_State := err.Message
        UA_IL_Refresh(), UA_Diag_Record("Input Lock", "Start input lock", err)
        return false
    }
}

UA_IL_Receive(workerHwnd, state, *) {
    global UA_IL_WorkerHwnd, UA_IL_State, UA_IL_Deadline
    pid := 0
    if !UA_IL_WorkerHandle || !DllCall("GetWindowThreadProcessId", "Ptr", workerHwnd, "UInt*", &pid) || pid != UA_IL_WorkerPid
        return
    UA_IL_WorkerHwnd := workerHwnd
    if state = 5
        DllCall("PostMessageW", "Ptr", workerHwnd, "UInt", UA_IL_Message, "Ptr", A_ScriptHwnd, "Ptr", 1)
    else if state >= 1 && state <= 3 {
        UA_IL_State := state = 1 ? "Keyboard locked" : state = 2 ? "Mouse locked" : "Keyboard and mouse locked"
        UA_IL_Deadline := A_TickCount + UA_IL_LockDuration * 1000
    } else if state = 4
        UA_IL_State := "Lock could not start. Release all keys/buttons and try again."
    else if state = 0 && !InStr(UA_IL_State, "could not")
        UA_IL_State := "Unlocked"
    UA_IL_Refresh()
}

UA_IL_Poll() {
    global UA_IL_State, UA_IL_Deadline
    if !UA_IL_WorkerHandle {
        SetTimer(UA_IL_Poll, 0)
        return
    }
    if DllCall("WaitForSingleObject", "Ptr", UA_IL_WorkerHandle, "UInt", 0, "UInt") != 0x102 {
        state := UA_IL_State
        UA_IL_Unlock()
        if InStr(state, "could not")
            UA_IL_State := state
    } else if (UA_IL_Deadline && A_TickCount > UA_IL_Deadline + 1000) || (!UA_IL_Deadline && A_TickCount - UA_IL_StartTime > 7000) {
        UA_IL_Unlock()
        UA_IL_State := "Unlocked by the controller watchdog."
    }
    UA_IL_Refresh()
}

UA_IL_Unlock(*) {
    global UA_IL_WorkerHandle, UA_IL_WorkerPid, UA_IL_WorkerHwnd, UA_IL_Mode, UA_IL_State, UA_IL_Deadline
    SetTimer(UA_IL_Poll, 0)
    if UA_IL_WorkerHandle {
        ; Terminate only the retained handle of our dedicated worker. Windows
        ; removes its hooks immediately; PID reuse cannot target another app.
        if DllCall("WaitForSingleObject", "Ptr", UA_IL_WorkerHandle, "UInt", 0, "UInt") = 0x102
            DllCall("TerminateProcess", "Ptr", UA_IL_WorkerHandle, "UInt", 0)
        DllCall("CloseHandle", "Ptr", UA_IL_WorkerHandle)
    }
    UA_IL_WorkerHandle := 0, UA_IL_WorkerPid := 0, UA_IL_WorkerHwnd := 0
    UA_IL_Mode := "", UA_IL_State := "Unlocked", UA_IL_Deadline := 0
    UA_IL_Refresh()
    return true
}

UA_IL_Disable(*) => UA_IL_Unlock()
UA_IL_Exit(*) {
    UA_IL_Unlock()
    return 0 ; OnExit must never veto shutdown or reload.
}

UA_IL_Show(*) {
    global UA_IL_Gui, UA_IL_Controls
    UA_IL_Init()
    if IsObject(UA_IL_Gui) {
        UA_IL_Gui.Show()
        return
    }
    g := UA_IL_Gui := Gui("+AlwaysOnTop", "Input Lock")
    Theme.ApplyWindow(g), UA_IL_Controls := Map()
    g.Add("Text", "xm w540 h42", "Temporarily lock the keyboard, mouse, or both. Release the activation keys/buttons first. Active locks never resume after restarting.")
    g.Add("Text", "xm y+12 w360 h28", "Automatic unlock after (seconds, 5-3600)")
    UA_IL_Controls["Duration"] := g.Add("Edit", "x+8 w130 h28 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), UA_IL_Duration)
    g.Add("Button", "xm y+14 w170 h34", "Lock keyboard").OnEvent("Click", UA_IL_StartEditor.Bind("keyboard"))
    g.Add("Button", "x+10 w170 h34", "Lock mouse").OnEvent("Click", UA_IL_StartEditor.Bind("mouse"))
    g.Add("Button", "x+10 w170 h34", "Lock both").OnEvent("Click", UA_IL_StartEditor.Bind("both"))
    g.Add("Button", "xm y+12 w260 h34", "Unlock now — Ctrl+Alt+F12").OnEvent("Click", UA_IL_Unlock)
    g.Add("Button", "x+10 w130 h34", "Save timeout").OnEvent("Click", UA_IL_SaveEditor)
    g.Add("Button", "x+10 w130 h34", "Close").OnEvent("Click", UA_IL_Close)
    g.Add("Text", "xm y+12 w540 h38", "Ctrl+Alt+F12 works in every lock mode, including while Unified Assist shortcuts are suspended. Windows security screens remain available.")
    UA_IL_Controls["Status"] := g.Add("Text", "xm y+8 w540 h44")
    g.OnEvent("Close", UA_IL_Close), g.OnEvent("Escape", UA_IL_Close)
    UA_IL_Refresh(), Theme.ApplyControls(g), g.Show()
}

UA_IL_SaveEditor(*) {
    try UA_IL_SaveDuration(UA_IL_Controls["Duration"].Value)
    catch as err
        UA_IL_Controls["Status"].Value := err.Message
}

UA_IL_StartEditor(mode, *) {
    try {
        UA_IL_SaveDuration(UA_IL_Controls["Duration"].Value)
        UA_IL_Start(mode)
    } catch as err
        UA_IL_Controls["Status"].Value := err.Message
}

UA_IL_Refresh() {
    if !UA_IL_Controls.Has("Status")
        return
    remaining := UA_IL_Deadline ? Max(0, Ceil((UA_IL_Deadline - A_TickCount) / 1000)) : 0
    UA_IL_Controls["Status"].Value := UA_IL_Error != "" ? UA_IL_Error : UA_IL_State (remaining ? " — releases in " remaining " seconds" : "")
}

UA_IL_Close(*) {
    global UA_IL_Gui, UA_IL_Controls
    ; Closing the controller window is also an explicit release.
    UA_IL_Unlock()
    if IsObject(UA_IL_Gui)
        UA_IL_Gui.Destroy()
    UA_IL_Gui := 0, UA_IL_Controls := Map()
}

#SuspendExempt True
^!F12::UA_IL_Unlock()
#SuspendExempt False
