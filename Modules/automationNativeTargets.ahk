; Optional native HWND-control anchors. No COM provider calls in low-level hooks.
; Anchors contain no text/value, only executable name, root/control class,
; positive control ID and fractional click position. Resolve uniquely or stop.
UA_ANT_Class(hwnd) {
    buf := Buffer(512,0)
    return DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", buf, "Int", 256, "Int") ? StrGet(buf,"UTF-16") : ""
}
UA_ANT_Rect(hwnd) {
    buf := Buffer(16,0)
    if !DllCall("GetWindowRect","Ptr",hwnd,"Ptr",buf,"Int")
        throw Error("Control rectangle unavailable.")
    return [NumGet(buf,0,"Int"),NumGet(buf,4,"Int"),NumGet(buf,8,"Int"),NumGet(buf,12,"Int")]
}
UA_ANT_Encode(textValue) {
    buf := Buffer(StrPut(textValue,"UTF-8"),0)
    StrPut(textValue,buf,"UTF-8")
    encoded := ""
    loop buf.Size-1
        encoded .= Format("{:02X}",NumGet(buf,A_Index-1,"UChar"))
    return encoded
}
UA_ANT_Decode(encoded) {
    if Mod(StrLen(encoded),2) || !RegExMatch(encoded,"^[0-9A-Fa-f]{2,4096}$")
        throw Error("Invalid native target.")
    buf := Buffer(StrLen(encoded)//2+1,0)
    loop buf.Size-1
        NumPut("UChar",Integer("0x" SubStr(encoded,2*A_Index-1,2)),buf,A_Index-1)
    return StrGet(buf,"UTF-8")
}
UA_ANT_Capture(child, root, sx, sy) {
    if !DllCall("IsWindow","Ptr",child) || DllCall("GetAncestor","Ptr",child,"UInt",2,"Ptr") != root
        return ""
    point := (sy << 32) | (sx & 0xFFFFFFFF)
    if DllCall("WindowFromPoint","Int64",point,"Ptr") != child
        return "" ; target changed between hook capture and deferred inspection
    id := DllCall("GetDlgCtrlID","Ptr",child,"Int")
    if id <= 0
        return ""
    cls := UA_ANT_Class(child), rootClass := UA_ANT_Class(root)
    ; Restrict to ordinary Win32 controls; custom canvas/renderer HWNDs are
    ; not semantic click targets and keep the physical coordinate behavior.
    if !RegExMatch(cls,"i)^(Button|Edit|ComboBox|ListBox|SysTabControl32|msctls_trackbar32)$")
        return ""
    exe := WinGetProcessName("ahk_id " root)
    rect := UA_ANT_Rect(child), w := rect[3]-rect[1], h := rect[4]-rect[2]
    if w < 1 || h < 1 || sx < rect[1] || sx >= rect[3] || sy < rect[2] || sy >= rect[4]
        return ""
    return UA_ANT_Encode(exe "|" rootClass "|" cls "|" id "|" Round((sx-rect[1])*10000/w) "|" Round((sy-rect[2])*10000/h))
}
UA_ANT_Resolve(encoded, originalX, originalY) {
    parts := StrSplit(UA_ANT_Decode(encoded),"|")
    if parts.Length != 6 || !RegExMatch(parts[4],"^\d+$") || !RegExMatch(parts[5],"^\d+$") || !RegExMatch(parts[6],"^\d+$")
        throw Error("Invalid native target anchor.")
    if parts[5] > 10000 || parts[6] > 10000
        throw Error("Invalid native click position.")
    root := WinExist("A")
    if !root || WinGetProcessName("ahk_id " root) != parts[1] || UA_ANT_Class(root) != parts[2] {
        ; A mouse click may activate an inactive window. Accept the original
        ; point only when it still identifies the recorded control.
        point := (originalY << 32) | (originalX & 0xFFFFFFFF)
        child := DllCall("WindowFromPoint","Int64",point,"Ptr")
        root := DllCall("GetAncestor","Ptr",child,"UInt",2,"Ptr")
        if !root || WinGetProcessName("ahk_id " root) != parts[1] || UA_ANT_Class(root) != parts[2]
            throw Error("Recorded native control window is unavailable.")
    }
    matches := []
    for child in WinGetControlsHwnd("ahk_id " root) {
        if UA_ANT_Class(child) = parts[3] && DllCall("GetDlgCtrlID","Ptr",child,"Int") = Integer(parts[4])
            && DllCall("IsWindowVisible","Ptr",child) && DllCall("IsWindowEnabled","Ptr",child)
            matches.Push(child)
    }
    if matches.Length != 1
        throw Error("Recorded native control is missing or ambiguous.")
    rect := UA_ANT_Rect(matches[1]), w := rect[3]-rect[1], h := rect[4]-rect[2]
    if w < 1 || h < 1
        throw Error("Recorded control has no visible area.")
    x := rect[1]+Min(w-1,Round(w*Integer(parts[5])/10000))
    y := rect[2]+Min(h-1,Round(h*Integer(parts[6])/10000))
    point := (y << 32) | (x & 0xFFFFFFFF)
    actual := DllCall("WindowFromPoint","Int64",point,"Ptr")
    if actual != matches[1] && !DllCall("IsChild","Ptr",matches[1],"Ptr",actual)
        throw Error("Recorded native control is obscured.")
    return [x,y]
}
