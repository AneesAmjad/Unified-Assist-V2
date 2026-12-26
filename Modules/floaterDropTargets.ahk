; Multi-window OLE adapter. Each registered target has its own COM state.
class UA_CT_State {
    static Targets := Map()
    static Windows := Map()
    static Callbacks := []
    static Vtable := 0
    static Hover := 0
    static Initialized := false
}

UA_CT_Register(hwnd, bubbleId) {
    if !hwnd || A_PtrSize != 8 || UA_CT_State.Windows.Has(hwnd)
        return false
    if !UA_CT_State.Initialized {
        DllCall("ole32\OleInitialize", "Ptr", 0, "HRESULT")
        specs := [[UA_CT_Query, 3], [UA_CT_AddRef, 1], [UA_CT_Release, 1],
            [UA_CT_Enter, 5], [UA_CT_Over, 4], [UA_CT_Leave, 1], [UA_CT_Drop, 5]]
        UA_CT_State.Vtable := Buffer(7 * A_PtrSize, 0)
        for index, spec in specs {
            cb := CallbackCreate(spec[1], , spec[2])
            UA_CT_State.Callbacks.Push(cb)
            NumPut("Ptr", cb, UA_CT_State.Vtable, (index - 1) * A_PtrSize)
        }
        UA_CT_State.Initialized := true
    }
    obj := Buffer(A_PtrSize, 0)
    NumPut("Ptr", UA_CT_State.Vtable.Ptr, obj)
    target := Map("object", obj, "hwnd", hwnd, "bubbleId", bubbleId,
        "refs", 1, "mode", "", "format", 0, "accepted", false)
    UA_CT_State.Targets[obj.Ptr] := target
    result := DllCall("ole32\RegisterDragDrop", "Ptr", hwnd, "Ptr", obj, "HRESULT")
    if result < 0 {
        UA_CT_Release(obj.Ptr)
        return false
    }
    UA_CT_State.Windows[hwnd] := obj.Ptr
    return true
}

UA_CT_Revoke(hwnd) {
    if !UA_CT_State.Windows.Has(hwnd)
        return
    ptr := UA_CT_State.Windows[hwnd]
    UA_CT_State.Windows.Delete(hwnd)
    if UA_CT_State.Hover = ptr
        UA_CT_State.Hover := 0
    ; The window may already have been revoked by native teardown. Still
    ; release our reference without aborting the dock's cleanup transaction.
    DllCall("ole32\RevokeDragDrop", "Ptr", hwnd, "Int")
    UA_CT_Release(ptr)
}

UA_CT_Query(this, iid, result) {
    NumPut("Ptr", 0, result)
    first := NumGet(iid, 0, "UInt"), rest := NumGet(iid, 4, "UInt")
    if (first = 0 || first = 0x122) && rest = 0 && NumGet(iid, 8, "Int64") = 0x46000000000000C0 {
        NumPut("Ptr", this, result)
        UA_CT_AddRef(this)
        return 0
    }
    return 0x80004002
}

UA_CT_AddRef(this) {
    if UA_CT_State.Targets.Has(this)
        return ++UA_CT_State.Targets[this]["refs"]
    return 0
}

UA_CT_Release(this) {
    if !UA_CT_State.Targets.Has(this)
        return 0
    target := UA_CT_State.Targets[this]
    count := --target["refs"]
    if count <= 0
        UA_CT_State.Targets.Delete(this)
    return Max(count, 0)
}

UA_CT_Resolve(target, point) {
    if target["bubbleId"] != -1
        return target["bubbleId"]
    x := point & 0xFFFFFFFF, y := (point >> 32) & 0xFFFFFFFF
    if x >= 0x80000000
        x -= 0x100000000
    if y >= 0x80000000
        y -= 0x100000000
    hwnd := DllCall("WindowFromPoint", "Int64", point, "Ptr")
    entry := UA_Dock_EntryAt(hwnd)
    if !entry.Count
        entry := UA_Dock_EntryFromPoint(x, y)
    return entry.Get("bubbleId", 0)
}

UA_CT_Enter(this, data, keys, point, effect) {
    if !UA_CT_State.Targets.Has(this) {
        NumPut("UInt", 0, effect)
        return 0
    }
    target := UA_CT_State.Targets[this]
    target["mode"] := "", target["format"] := 0
    if UA_DT_HasFormat(data, 15)
        target["mode"] := "files"
    else if UA_DT_HasFormat(data, 13)
        target["mode"] := "text", target["format"] := 13
    else if UA_DT_HasFormat(data, 1)
        target["mode"] := "text", target["format"] := 1
    target["activeId"] := UA_CT_Resolve(target, point)
    target["accepted"] := target["mode"] != "" && target["activeId"] > 0 && (NumGet(effect, "UInt") & 1)
    NumPut("UInt", target["accepted"] ? 1 : 0, effect)
    UA_CT_State.Hover := this
    if target["accepted"]
        SetTimer(UA_BC_Expand.Bind(target["activeId"], true), -1)
    return 0
}

UA_CT_Over(this, keys, point, effect) {
    if !UA_CT_State.Targets.Has(this) {
        NumPut("UInt", 0, effect)
        return 0
    }
    target := UA_CT_State.Targets[this]
    id := UA_CT_Resolve(target, point)
    if id > 0 && id != target.Get("activeId", 0) {
        target["activeId"] := id
        SetTimer(UA_BC_Expand.Bind(id, true), -1)
    }
    accepted := target["mode"] != "" && id > 0 && (NumGet(effect, "UInt") & 1)
    target["accepted"] := accepted
    NumPut("UInt", accepted ? 1 : 0, effect)
    return 0
}

UA_CT_Leave(this) {
    if UA_CT_State.Targets.Has(this) {
        target := UA_CT_State.Targets[this]
        if target.Get("activeId", 0)
            SetTimer(UA_BC_ClosePreview.Bind(target["activeId"]), -400)
    }
    if UA_CT_State.Hover = this
        UA_CT_State.Hover := 0
    UA_Dock_ScheduleDrain()
    return 0
}

UA_CT_IsHovering(id := 0) {
    ptr := UA_CT_State.Hover
    return ptr && UA_CT_State.Targets.Has(ptr)
        && (!id || UA_CT_State.Targets[ptr].Get("activeId", 0) = id)
}

UA_CT_Drop(this, data, keys, point, effect) {
    if !UA_CT_State.Targets.Has(this) {
        NumPut("UInt", 0, effect)
        return 0
    }
    target := UA_CT_State.Targets[this]
    id := UA_CT_Resolve(target, point)
    paths := [], text := ""
    try {
        if id > 0 && target["accepted"] {
            if target["mode"] = "files"
                paths := UA_CT_ReadFiles(data)
            else
                text := UA_DT_ReadText(data, target["format"])
        }
        accepted := paths.Length || text != ""
        NumPut("UInt", accepted ? 1 : 0, effect)
        if accepted
            SetTimer(UA_BC_Drop.Bind(id, paths, text), -1)
    } catch as err {
        NumPut("UInt", 0, effect)
        UA_Diag_Record("Floater containers", "Read drop", err)
    }
    UA_CT_Leave(this)
    return 0
}

UA_CT_ReadFiles(data) {
    paths := [], medium := Buffer(24, 0), dataFormat := UA_DT_FormatEtc()
    getData := NumGet(NumGet(data, "Ptr"), 3 * A_PtrSize, "Ptr")
    if DllCall(getData, "Ptr", data, "Ptr", dataFormat, "Ptr", medium, "HRESULT") != 0
        return paths
    try {
        hdrop := NumGet(medium, 8, "Ptr")
        count := DllCall("shell32\DragQueryFileW", "Ptr", hdrop, "UInt", 0xFFFFFFFF,
            "Ptr", 0, "UInt", 0, "UInt")
        Loop count {
            index := A_Index - 1
            length := DllCall("shell32\DragQueryFileW", "Ptr", hdrop, "UInt", index,
                "Ptr", 0, "UInt", 0, "UInt")
            text := Buffer((length + 1) * 2, 0)
            DllCall("shell32\DragQueryFileW", "Ptr", hdrop, "UInt", index,
                "Ptr", text, "UInt", length + 1)
            paths.Push(StrGet(text, "UTF-16"))
        }
    } finally DllCall("ole32\ReleaseStgMedium", "Ptr", medium)
    return paths
}
