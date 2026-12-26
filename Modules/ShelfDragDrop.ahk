;=======================================================================
; SHARED OLE DRAG-OUT
; Native, synchronous OLE drag data. No helper-process startup delay and
; no clipboard changes. Windows owns the data object's storage after
; SetData. Floater surfaces and bubbles start drags through UA_Drag_Start
; from any of their own windows; Shelf stays closed.
;=======================================================================
global UA_Drag_Active := false

UA_Drag_InProgress() {
    global UA_Drag_Active
    return UA_Drag_Active
}

UA_Drag_StartFiles(Paths, OwnerHwnd) => UA_Drag_Start(Paths, [], OwnerHwnd)

UA_Drag_StartText(TextValue, OwnerHwnd) => UA_Drag_Start([], [TextValue], OwnerHwnd)

; Runs the modal OLE drag loop; returns true when the payload was dropped.
; Copy/reference semantics only: the data object never moves originals.
UA_Drag_Start(Paths, Texts, OwnerHwnd) {
    global UA_Drag_Active
    data := 0, initialized := false, dropped := false
    try {
        DllCall("ole32\OleInitialize", "Ptr", 0, "HRESULT")
        initialized := true
        data := UA_Drag_CreateData(Paths, Texts)
        if !data
            return false
        effect := 0
        UA_Drag_Active := true
        result := DllCall("shell32\SHDoDragDrop", "Ptr", OwnerHwnd, "Ptr", data
            , "Ptr", 0, "UInt", 1, "UInt*", &effect, "HRESULT")
        dropped := (result = 0x40100 && effect) ; DRAGDROP_S_DROP
    } catch as err
        UA_Diag_Record("Floater drag-out", "Start drag", err)
    finally {
        if data
            ObjRelease(data)
        if initialized
            DllCall("ole32\OleUninitialize")
        UA_Drag_Active := false
    }
    return dropped
}

UA_Shelf_CreateDragData(Items, TextOnly := false) {
    paths := [], texts := []
    for item in Items {
        if item.type = "text"
            texts.Push(item.value)
        else if FileExist(item.value)
            paths.Push(item.value)
    }
    return UA_Drag_CreateData(paths, texts, TextOnly)
}

UA_Drag_CreateData(Paths, Texts, TextOnly := false) {
    if !Paths.Length && !Texts.Length
        return 0
    if Paths.Length && Texts.Length
        throw ValueError("Select files or text separately to drag.")
    paths := Paths, texts := Texts
    iid := Buffer(16, 0)
    DllCall("ole32\CLSIDFromString", "WStr", "{0000010E-0000-0000-C000-000000000046}", "Ptr", iid, "HRESULT")
    data := 0, pidls := [], pidlArray := Buffer(Max(1, paths.Length) * A_PtrSize, 0), shellIds := 0
    try {
        for index, path in paths {
            pidl := DllCall("shell32\ILCreateFromPathW", "WStr", path, "Ptr")
            if !pidl
                throw Error("Unable to prepare file for dragging: " path)
            pidls.Push(pidl)
            NumPut("Ptr", pidl, pidlArray, (index - 1) * A_PtrSize)
        }
        if paths.Length {
            ; CIDA uses the Desktop's empty PIDL as its parent, so absolute
            ; child PIDLs support a selection spanning different folders.
            offset := 4 + (paths.Length + 1) * 4
            size := offset + 2
            for pidl in pidls
                size += DllCall("shell32\ILGetSize", "Ptr", pidl, "UInt")
            shellIds := Buffer(size, 0)
            NumPut("UInt", paths.Length, shellIds, 0)
            NumPut("UInt", offset, shellIds, 4)
            offset += 2
            for index, pidl in pidls {
                bytes := DllCall("shell32\ILGetSize", "Ptr", pidl, "UInt")
                NumPut("UInt", offset, shellIds, 4 + index * 4)
                DllCall("RtlMoveMemory", "Ptr", shellIds.Ptr + offset, "Ptr", pidl, "UPtr", bytes)
                offset += bytes
            }
        }
        DllCall("shell32\SHCreateDataObject", "Ptr", 0, "UInt", paths.Length,
            "Ptr", paths.Length ? pidlArray : 0, "Ptr", 0, "Ptr", iid, "Ptr*", &data, "HRESULT")
    } finally {
        for pidl in pidls
            DllCall("shell32\ILFree", "Ptr", pidl)
    }
    try {
        if paths.Length {
            chars := 1
            for path in paths
                chars += StrLen(path) + 1
            drop := Buffer(20 + chars * 2, 0)
            NumPut("UInt", 20, drop, 0), NumPut("UInt", 1, drop, 16)
            offset := 20
            for path in paths {
                StrPut(path, drop.Ptr + offset, "UTF-16")
                offset += (StrLen(path) + 1) * 2
            }
            UA_Shelf_DragSetData(data, 15, drop) ; CF_HDROP
            UA_Shelf_DragSetData(data, DllCall("RegisterClipboardFormatW", "WStr", "Shell IDList Array", "UInt"), shellIds)
        } else {
            text := UA_Shelf_Join(texts)
            unicode := Buffer(StrPut(text, "UTF-16") * 2, 0)
            StrPut(text, unicode, "UTF-16")
            UA_Shelf_DragSetData(data, 13, unicode) ; CF_UNICODETEXT for editors
            if !TextOnly {
                ; Explorer accepts virtual files rather than a plain text string.
                ; FILEDESCRIPTORW includes a UTF-8 byte size and a neutral filename.
            bytes := StrPut(text, "UTF-8") - 1
            utf8 := Buffer(bytes + 1, 0)
            StrPut(text, utf8, "UTF-8")
            contents := Buffer(bytes)
            DllCall("RtlMoveMemory", "Ptr", contents, "Ptr", utf8, "UPtr", bytes)
            descriptor := Buffer(4 + 592, 0)
            NumPut("UInt", 1, descriptor, 0) ; FILEGROUPDESCRIPTORW.cItems
            NumPut("UInt", 0x80000044, descriptor, 4) ; FD_UNICODE | FD_FILESIZE | FD_ATTRIBUTES
            NumPut("UInt", 0x80, descriptor, 4 + 36) ; FILE_ATTRIBUTE_NORMAL
            NumPut("UInt", bytes, descriptor, 4 + 68)
            StrPut("Shelf text.txt", descriptor.Ptr + 4 + 72, 260, "UTF-16")
            UA_Shelf_DragSetData(data, DllCall("RegisterClipboardFormatW", "WStr", "FileGroupDescriptorW", "UInt"), descriptor)
            UA_Shelf_DragSetData(data, DllCall("RegisterClipboardFormatW", "WStr", "FileContents", "UInt"), contents, 0)
            preferred := Buffer(4, 0)
            NumPut("UInt", 1, preferred) ; Copy by default; Shift can request move.
            UA_Shelf_DragSetData(data, DllCall("RegisterClipboardFormatW", "WStr", "Preferred DropEffect", "UInt"), preferred)
            }
        }
        return data
    } catch as err {
        ObjRelease(data)
        throw err
    }
}

UA_Shelf_DragFormat(Format, Index := -1) {
    formatEtc := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
    NumPut("UShort", Format, formatEtc, 0)
    NumPut("UInt", 1, formatEtc, A_PtrSize = 8 ? 16 : 8) ; DVASPECT_CONTENT
    NumPut("Int", Index, formatEtc, A_PtrSize = 8 ? 20 : 12)
    NumPut("UInt", 1, formatEtc, A_PtrSize = 8 ? 24 : 16) ; TYMED_HGLOBAL
    return formatEtc
}

UA_Shelf_DragSetData(Data, Format, Bytes, Index := -1) {
    handle := DllCall("GlobalAlloc", "UInt", 0x42, "UPtr", Bytes.Size, "Ptr")
    if !handle
        throw MemoryError()
    address := DllCall("GlobalLock", "Ptr", handle, "Ptr")
    if !address {
        DllCall("GlobalFree", "Ptr", handle)
        throw MemoryError()
    }
    DllCall("RtlMoveMemory", "Ptr", address, "Ptr", Bytes, "UPtr", Bytes.Size)
    DllCall("GlobalUnlock", "Ptr", handle)
    medium := Buffer(A_PtrSize = 8 ? 24 : 12, 0)
    NumPut("UInt", 1, medium, 0)
    NumPut("Ptr", handle, medium, A_PtrSize)
    try {
        setData := NumGet(NumGet(Data, "Ptr"), 7 * A_PtrSize, "Ptr")
        DllCall(setData, "Ptr", Data, "Ptr", UA_Shelf_DragFormat(Format, Index), "Ptr", medium, "Int", 1, "HRESULT")
    } catch as err {
        DllCall("GlobalFree", "Ptr", handle)
        throw err
    }
}
