#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Dedicated message loop: no other module, dialog or long action can starve
; these hooks. Every lock expires, and dies with its owning parent process.
if A_Args.Length != 4
    ExitApp(2)
global ILW_Mode := A_Args[1]
global ILW_Duration := A_Args[2] + 0
global ILW_ParentHwnd := A_Args[3] + 0
global ILW_ParentPid := A_Args[4] + 0
if !Map("keyboard", 1, "mouse", 1, "both", 1).Has(ILW_Mode) || ILW_Duration < 1 || ILW_Duration > 3600
    ExitApp(2)
global ILW_Message := DllCall("RegisterWindowMessageW", "Str", "UnifiedAssist.InputLock.v1", "UInt")
global ILW_ParentHandle := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", ILW_ParentPid, "Ptr")
if !ILW_ParentHandle
    ExitApp(2)
global ILW_KeyboardHook := 0, ILW_MouseHook := 0
global ILW_KeyboardCallback := CallbackCreate(ILW_Keyboard, "Fast", 3)
global ILW_MouseCallback := CallbackCreate(ILW_Mouse, "Fast", 3)
global ILW_Active := false, ILW_Started := A_TickCount, ILW_Deadline := 0
global ILW_Authorized := false
global ILW_ControlDown := Map(0xA2, false, 0xA3, false, 0xA4, false, 0xA5, false)
OnExit(ILW_Cleanup)
OnMessage(ILW_Message, ILW_Command)
ILW_Notify(5) ; Ready, waiting for the activation keys/buttons to be released.
SetTimer(ILW_Watch, 50)

ILW_Notify(state) => DllCall("PostMessageW", "Ptr", ILW_ParentHwnd, "UInt", ILW_Message, "Ptr", A_ScriptHwnd, "Ptr", state)

ILW_Command(wParam, lParam, *) {
    global ILW_Authorized
    if wParam = ILW_ParentHwnd {
        if lParam = 0
            ExitApp()
        if lParam = 1
            ILW_Authorized := true
    }
}

ILW_AnyKeyDown() {
    loop 254
        if DllCall("GetAsyncKeyState", "Int", A_Index, "Short") & 0x8000
            return true
    return false
}

ILW_Watch() {
    global ILW_Active, ILW_Deadline, ILW_KeyboardHook, ILW_MouseHook
    if DllCall("WaitForSingleObject", "Ptr", ILW_ParentHandle, "UInt", 0, "UInt") != 0x102
        ExitApp()
    ; Security desktops and Windows session locking must never leave a lock
    ; waiting to surprise the user when they return to the normal desktop.
    desktop := DllCall("OpenInputDesktop", "UInt", 0, "Int", false, "UInt", 1, "Ptr")
    if !desktop
        ExitApp()
    name := Buffer(256, 0), needed := 0
    isDefault := DllCall("GetUserObjectInformationW", "Ptr", desktop, "Int", 2, "Ptr", name,
        "UInt", name.Size, "UInt*", &needed) && StrLower(StrGet(name, "UTF-16")) = "default"
    DllCall("CloseDesktop", "Ptr", desktop)
    if !isDefault
        ExitApp()
    if ILW_Active {
        if A_TickCount >= ILW_Deadline
            ExitApp()
        return
    }
    if ILW_Deadline
        ExitApp()
    if A_TickCount - ILW_Started > 5000 {
        ILW_Notify(4), ExitApp()
    }
    if !ILW_Authorized || ILW_AnyKeyDown()
        return
    module := DllCall("GetModuleHandleW", "Ptr", 0, "Ptr")
    ILW_KeyboardHook := DllCall("SetWindowsHookExW", "Int", 13, "Ptr", ILW_KeyboardCallback, "Ptr", module, "UInt", 0, "Ptr")
    if ILW_Mode != "keyboard"
        ILW_MouseHook := DllCall("SetWindowsHookExW", "Int", 14, "Ptr", ILW_MouseCallback, "Ptr", module, "UInt", 0, "Ptr")
    if !ILW_KeyboardHook || (ILW_Mode != "keyboard" && !ILW_MouseHook) {
        ILW_Notify(4), ExitApp()
    }
    ILW_Deadline := A_TickCount + ILW_Duration * 1000, ILW_Active := true
    ILW_Notify(ILW_Mode = "keyboard" ? 1 : ILW_Mode = "mouse" ? 2 : 3)
}

ILW_Keyboard(code, message, data) {
    global ILW_Active, ILW_ControlDown
    if code = 0 && ILW_Active {
        vk := NumGet(data, 0, "UInt"), flags := NumGet(data, 8, "UInt"), injected := flags & 0x10
        if vk = 0x11 ; Some drivers report the generic Ctrl/Alt virtual keys.
            vk := flags & 1 ? 0xA3 : 0xA2
        else if vk = 0x12
            vk := flags & 1 ? 0xA5 : 0xA4
        down := message = 0x100 || message = 0x104
        ; Track physical modifier events here; async key state is not updated
        ; yet when Windows calls a low-level keyboard hook.
        if !injected && ILW_ControlDown.Has(vk)
            ILW_ControlDown[vk] := down
        if !injected && down && vk = 0x7B && (ILW_ControlDown[0xA2] || ILW_ControlDown[0xA3]) && (ILW_ControlDown[0xA4] || ILW_ControlDown[0xA5]) {
            ILW_Active := false
            SetTimer(ILW_Release, -1)
            return 1 ; Consume the recovery chord without sending F12 to an app.
        }
        if ILW_Mode != "mouse"
            return 1
    }
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", code, "Ptr", message, "Ptr", data, "Ptr")
}

ILW_Mouse(code, message, data) {
    if code = 0 && ILW_Active
        return 1 ; Movement, clicks, all buttons, wheel and horizontal wheel.
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", code, "Ptr", message, "Ptr", data, "Ptr")
}

ILW_Release() => ExitApp()

ILW_Cleanup(*) {
    global ILW_Active, ILW_KeyboardHook, ILW_MouseHook
    ILW_Active := false
    if ILW_KeyboardHook
        DllCall("UnhookWindowsHookEx", "Ptr", ILW_KeyboardHook)
    if ILW_MouseHook
        DllCall("UnhookWindowsHookEx", "Ptr", ILW_MouseHook)
    CallbackFree(ILW_KeyboardCallback), CallbackFree(ILW_MouseCallback)
    DllCall("CloseHandle", "Ptr", ILW_ParentHandle)
    ILW_Notify(0)
}
