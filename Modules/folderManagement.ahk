;=======================================================================
; FOLDER MANAGEMENT
; Explorer operations: one-level unpacking, single-child simplification,
; depth-limited nested ungrouping, and selected-file moves.
;=======================================================================


; Reject filesystem aliases before changing a folder structure. Keep this
; self-contained so the existing focused folder-operation tests still load.
UA_FM_AssertPlain(path) {
    current := RTrim(path, "\")
    while current != "" {
        ; A drive root needs its trailing slash for GetFileAttributes.
        if RegExMatch(current, "i)^[a-z]:$")
            break
        attr := DllCall("Kernel32\GetFileAttributesW", "wstr", current, "uint")
        if attr = 0xFFFFFFFF
            throw Error("Missing or inaccessible path: " current)
        if attr & 0x400
            throw Error("Linked or reparse-point path is not supported by this operation: " current)
        if RegExMatch(current, "^\\\\[^\\]+\\[^\\]+$")
            break
        SplitPath(current, , &parent)
        parent := RTrim(parent, "\")
        if parent = "" || StrLen(parent) >= StrLen(current)
            break
        current := parent
    }
}

UA_FM_AssertTree(path) {
    UA_FM_AssertPlain(path)
    if !DirExist(path)
        return
    pending := [path]
    while pending.Length {
        current := pending.Pop()
        Loop Files, current "\*", "FD" {
            attr := DllCall("Kernel32\GetFileAttributesW", "wstr", A_LoopFileFullPath, "uint")
            if attr = 0xFFFFFFFF || (attr & 0x400)
                throw Error("Linked or inaccessible item: " A_LoopFileFullPath)
            if attr & 0x10
                pending.Push(A_LoopFileFullPath)
        }
    }
}

UA_FM_Exists(path) => DllCall("Kernel32\GetFileAttributesW", "wstr", path, "uint") != 0xFFFFFFFF

; Unpack exactly one level: A\Child\Nested\file.txt -> Child\Nested\file.txt
; next to A, never flatten or recurse the selected children.
UA_UnpackFolderPlan(folderPath) {
    UA_FM_AssertTree(folderPath)
    if !InStr(FileExist(folderPath), "D")
        throw Error("Selected item is not a folder: " folderPath)
    SplitPath(folderPath, , &parentDir)
    if parentDir = "" || !DirExist(parentDir)
        throw Error("Cannot unpack a filesystem root.")

    moves := []
    Loop Files, folderPath "\*", "FD" {
        sourcePath := A_LoopFileFullPath
        destinationPath := parentDir "\" A_LoopFileName
        if UA_FM_Exists(destinationPath)
            throw Error("Name conflict in parent folder: " destinationPath)
        moves.Push(Map("source", sourcePath, "destination", destinationPath,
            "directory", InStr(A_LoopFileAttrib, "D") != 0))
    }
    return Map("source", folderPath, "moves", moves)
}

UA_UnpackFolderApply(plan) {
    UA_FM_AssertTree(plan["source"])
    ; Validate every top-level name again before moving anything.
    for move in plan["moves"]
        if UA_FM_Exists(move["destination"])
            throw Error("Destination appeared after preview: " move["destination"])

    moved := 0
    batch := UA_FileUndo_Begin("Folder Management", "Unpack Folder")
    for move in plan["moves"] {
        if move["directory"]
            DirMove(move["source"], move["destination"])
        else
            FileMove(move["source"], move["destination"], false)
        moved++
        UA_FileUndo_Record(batch, "move", move["source"], move["destination"], move["directory"])
    }
    ; Never recurse-delete the source. An unexpected remaining child or
    ; inaccessible file causes this to fail, preserving the source folder.
    try DirDelete(plan["source"])
    catch as err {
        ; The moves already happened; keep them undoable even without the rmdir.
        UA_FileUndo_Commit(batch)
        throw err
    }
    UA_FileUndo_Record(batch, "rmdir", plan["source"])
    UA_FileUndo_Commit(batch)
    return moved
}

UA_unpackFolder(selectedOverride := 0) {
    selected := IsObject(selectedOverride) ? selectedOverride : GetSelectedFilesUniversal()
    if !selected.Length {
        MsgBox("Select one or more folders in Explorer or a supported file picker.", "Unpack Folder", 48)
        return
    }

    plans := [], problems := [], reserved := Map()
    for folderPath in selected {
        try {
            plan := UA_UnpackFolderPlan(folderPath)
            for move in plan["moves"] {
                key := StrLower(move["destination"])
                if reserved.Has(key)
                    throw Error("Another selected folder also contains: " move["destination"])
                reserved[key] := true
            }
            plans.Push(plan)
        } catch as err
            problems.Push(folderPath ": " err.Message)
    }
    ; A collision or invalid selection must not cause an unexpected partial
    ; batch. Check every requested folder before moving any content.
    if problems.Length {
        MsgBox("Nothing was moved. Resolve these issues before unpacking:"
            Chr(10) Chr(10) UA_UnpackJoin(problems), "Unpack Folder", 48)
        return
    }

    completed := 0, movedTotal := 0, errors := []
    for plan in plans {
        try {
            movedTotal += UA_UnpackFolderApply(plan)
            completed++
        } catch as err {
            errors.Push(plan["source"] ": " err.Message)
            UA_Diag_Record("Folder Management", "Unpack " plan["source"], err)
        }
    }
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    summary := "Unpacked " completed " of " plans.Length " folder(s), moving "
        . movedTotal " immediate item(s)."
    if errors.Length
        MsgBox(summary Chr(10) "Some operations could not complete. Remaining data was not deleted."
            Chr(10) Chr(10) UA_UnpackJoin(errors), "Unpack Folder — partial result", 48)
    else
        TrayTip("Unpack Folder", summary)
}

UA_UnpackJoin(lines) {
    result := ""
    for line in lines
        result .= (result = "" ? "" : Chr(10)) line
    return result
}

; Simplify a wrapper only when it contains exactly one real child folder
; (including hidden/system entries in the count). Never merge or rename files.
UA_SimplifyFolderPlan(folderPath) {
    folderPath := RTrim(folderPath, "\")
    if !InStr(FileExist(folderPath), "D")
        throw Error("Selected item is not a folder: " folderPath)
    UA_FM_AssertPlain(folderPath)
    SplitPath(folderPath, , &parentDir)
    if parentDir = "" || !DirExist(parentDir)
        throw Error("Cannot simplify a filesystem root.")

    count := 0, childPath := "", childName := ""
    Loop Files, folderPath "\*", "FD" {
        count++
        if count > 1
            return 0
        if !InStr(A_LoopFileAttrib, "D") || InStr(A_LoopFileAttrib, "L")
            return 0
        childPath := A_LoopFileFullPath
        childName := A_LoopFileName
    }
    if count != 1
        return 0

    UA_FM_AssertTree(childPath)
    destination := parentDir "\" childName
    if UA_FM_Exists(destination)
        throw Error("Destination already exists: " destination)
    return Map("source", folderPath, "child", childPath, "destination", destination)
}

UA_SimplifyFolderApply(plan) {
    ; Revalidate immediately before moving: no extra file may have appeared
    ; inside the wrapper and the destination must still be empty.
    current := UA_SimplifyFolderPlan(plan["source"])
    if !IsObject(current) || StrLower(current["child"]) != StrLower(plan["child"])
        || StrLower(current["destination"]) != StrLower(plan["destination"])
        throw Error("Folder contents changed after preview: " plan["source"])
    batch := UA_FileUndo_Begin("Folder Management", "Simplify Structure")
    DirMove(current["child"], current["destination"])
    UA_FileUndo_Record(batch, "move", current["child"], current["destination"], true)
    ; Nonrecursive removal. If it fails, preserve any unexpected remaining
    ; content and leave a harmless empty wrapper behind.
    try DirDelete(current["source"])
    catch as err {
        UA_FileUndo_Commit(batch)
        throw err
    }
    UA_FileUndo_Record(batch, "rmdir", current["source"])
    UA_FileUndo_Commit(batch)
    return true
}

UA_SimplifyStructure(sourceHwnd := 0, selectedOverride := 0) {
    ; Capture the originating Explorer selection before showing the modal GUI.
    selected := IsObject(selectedOverride) ? selectedOverride : GetSelectedFilesUniversal(sourceHwnd)
    if !selected.Length {
        MsgBox("Select one or more folders in Explorer.", "Simplify Structure", 48)
        return
    }
    g := Gui(, "Simplify Structure")
    Theme.ApplyWindow(g)
    g.MarginX := 16, g.MarginY := 14
    g.SetFont("s9", "Segoe UI")
    g.Add("Text", "x16 y15 w430", "Choose how to simplify the selected folder structure.")
    g.Add("Text", "x16 y49 w430", "Operation")
    simple := g.Add("Radio", "x16 y78 w420 h24 Checked Group", "Simplify single-child wrappers")
    ungroup := g.Add("Radio", "x16 y111 w420 h24", "Ungroup nested folders")
    g.Add("Text", "x16 y153 w430", "Ungroup depth (0 = all levels)")
    depth := g.Add("Edit", "x16 y179 w116 h28 Number c" Theme.Get("TextPrimary")
        " Background" Theme.Get("Input"), "1")
    depth.Enabled := false
    g.Add("Text", "x146 y183 w285", "Enter 0 or a positive number (max 999).")
    simple.OnEvent("Click", (*) => (depth.Enabled := false))
    ungroup.OnEvent("Click", (*) => (depth.Enabled := true))
    g.Add("Text", "x16 y220 w425 h55",
        "Simplify promotes only-child folders. Ungroup removes the chosen nesting"
        . " depth inside selected roots; the roots remain.")
    g.Add("Button", "x16 y286 w140 h32 Default", "Preview...").OnEvent("Click", (*) => Preview())
    g.Add("Button", "x170 y286 w110 h32", "Cancel").OnEvent("Click", (*) => Close())
    g.OnEvent("Close", (*) => Close())
    g.OnEvent("Escape", (*) => Close())
    g.Show("w460 h335")
    Theme.ApplyControls(g)

    Preview() {
        mode := ungroup.Value ? 2 : 1
        levels := 0
        if mode = 2 {
            rawDepth := Trim(depth.Value)
            if !RegExMatch(rawDepth, "^\d+$") || StrLen(rawDepth) > 3 {
                MsgBox("Enter a whole number from 0 to 999. Zero means all levels.",
                    "Ungroup depth", 48)
                depth.Focus()
                return
            }
            levels := Integer(rawDepth)
        }
        batch := mode = 1 ? UA_SimplifySingleChild(selected, true)
            : UA_FlattenFolders(selected, levels, true)
        if !IsObject(batch)
            return
        g.Hide()
        try UA_Simplify_ShowTreePreview(batch, g)
        catch as err {
            g.Show()
            UA_Diag_Record("Folder Management", "Build before/after tree preview", err)
            MsgBox("Could not display the tree preview: " err.Message,
                "Simplify Structure", 48)
        }
    }
    Close() {
        try g.Destroy()
    }
}

; The legacy single-child promotion remains unchanged aside from being called
; by the shared Simplify Structure dialog.
UA_SimplifySingleChild(selected, previewOnly := false) {
    plans := [], errors := [], skipped := 0, reserved := Map()
    for folderPath in selected {
        try {
            plan := UA_SimplifyFolderPlan(folderPath)
            if !IsObject(plan) {
                skipped++
                continue
            }
            targetKey := StrLower(plan["destination"])
            if reserved.Has(targetKey)
                throw Error("Multiple folders would be moved to " plan["destination"])
            reserved[targetKey] := true
            plans.Push(plan)
        } catch as err
            errors.Push(folderPath ": " err.Message)
    }
    ; Avoid changing a selected ancestor before a nested selected folder.
    for a, first in plans {
        for b, second in plans {
            if a >= b
                continue
            firstPath := StrLower(first["source"]) "\"
            secondPath := StrLower(second["source"]) "\"
            if InStr(firstPath, secondPath) = 1 || InStr(secondPath, firstPath) = 1
                errors.Push("Select only one level at a time: " first["source"] " / " second["source"])
        }
    }
    if errors.Length {
        MsgBox("Nothing was moved. Resolve these issues:" Chr(10) Chr(10)
            UA_UnpackJoin(errors), "Simplify Structure", 48)
        return
    }
    if !plans.Length {
        TrayTip("Simplify Structure", "No eligible single-child wrapper folders were found.")
        return
    }
    if previewOnly
        return Map("mode", 1, "plans", plans, "skipped", skipped, "depth", 0)

    preview := "Promote each only child folder and remove its empty parent:" Chr(10) Chr(10)
    for index, plan in plans {
        if index > 8 {
            preview .= "…and " plans.Length - 8 " more." Chr(10)
            break
        }
        preview .= plan["child"] Chr(10) "  →  " plan["destination"] Chr(10) Chr(10)
    }
    if skipped
        preview .= skipped " other selected item(s) will be skipped." Chr(10) Chr(10)
    if MsgBox(preview "Proceed?", "Simplify Structure", "YesNo") != "Yes"
        return

    moved := 0, failed := []
    for plan in plans {
        try {
            UA_SimplifyFolderApply(plan)
            moved++
        } catch as err {
            failed.Push(plan["source"] ": " err.Message)
            UA_Diag_Record("Folder Management", "Simplify " plan["source"], err)
        }
    }
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    summary := "Simplified " moved " folder(s); skipped " skipped "."
    if failed.Length
        MsgBox(summary Chr(10) "Remaining content was not recursively deleted."
            Chr(10) Chr(10) UA_UnpackJoin(failed), "Simplify Structure — partial result", 48)
    else
        TrayTip("Simplify Structure", summary)
}

; Ungroup any nonnegative number of directory levels (0 = all) inside the root.
; Every output is planned from the original tree before any file moves.
UA_Flatten_Target(root, path, depth, isFolder := false) {
    relative := SubStr(path, StrLen(root) + 2)
    segments := StrSplit(relative, "\")
    removable := isFolder ? segments.Length : segments.Length - 1
    removeCount := depth = 0 ? removable : Min(depth, removable)
    result := root
    Loop segments.Length - removeCount
        result .= "\" segments[removeCount + A_Index]
    return result
}

UA_Flatten_Collect(plan, folder) {
    count := 0
    Loop Files, folder "\*", "FD" {
        count++
        source := A_LoopFileFullPath
        if InStr(A_LoopFileAttrib, "L")
            throw Error("Symbolic links and junctions are not supported: " source)
        if InStr(A_LoopFileAttrib, "D") {
            UA_Flatten_Collect(plan, source)
            ; Post-order: remove empty source directories from deepest first.
            plan["directories"].Push(source)
        } else {
            destination := UA_Flatten_Target(plan["source"], source, plan["depth"])
            if StrLower(destination) != StrLower(source)
                plan["moves"].Push(Map("source", source, "destination", destination))
        }
    }
    if !count && StrLower(folder) != StrLower(plan["source"]) {
        destination := UA_Flatten_Target(plan["source"], folder, plan["depth"], true)
        if StrLower(destination) != StrLower(folder)
            plan["empty"].Push(Map("source", folder, "destination", destination))
    }
}

UA_Flatten_CheckDirectory(root, destination) {
    target := destination
    rootKey := StrLower(root)
    while StrLower(target) != rootKey {
        if UA_FM_Exists(target) {
            attributes := FileGetAttrib(target)
            if !InStr(attributes, "D") || InStr(attributes, "L")
                throw Error("A destination folder is blocked: " target)
        }
        SplitPath(target, , &parent)
        if parent = "" || StrLen(parent) >= StrLen(target)
            throw Error("Destination escapes selected folder: " destination)
        target := parent
    }
}

UA_Flatten_Validate(plan) {
    fileTargets := Map(), requiredDirs := Map(), root := plan["source"]
    for move in plan["moves"] {
        destination := move["destination"], key := StrLower(destination)
        if fileTargets.Has(key)
            throw Error("Two files would share a destination: " destination)
        if FileExist(destination)
            throw Error("Destination already exists: " destination)
        fileTargets[key] := true
        SplitPath(destination, , &parent)
        UA_Flatten_CheckDirectory(root, parent)
        while StrLower(parent) != StrLower(root) {
            requiredDirs[StrLower(parent)] := true
            SplitPath(parent, , &parent)
        }
    }
    for empty in plan["empty"] {
        destination := empty["destination"]
        UA_Flatten_CheckDirectory(root, destination)
        if StrLower(destination) != StrLower(root) {
            requiredDirs[StrLower(destination)] := true
            SplitPath(destination, , &parent)
            while StrLower(parent) != StrLower(root) {
                requiredDirs[StrLower(parent)] := true
                SplitPath(parent, , &parent)
            }
        }
    }
    for key in fileTargets {
        if requiredDirs.Has(key)
            throw Error("Flattening would make both a file and a folder at " key)
    }
    return plan
}

UA_FlattenFolderPlan(folderPath, depth := 0) {
    folderPath := RTrim(folderPath, "\")
    ; Never allow a volume/share root to be used as an ungroup target.
    if RegExMatch(folderPath, "i)^[a-z]:$") || RegExMatch(folderPath, "^\\\\[^\\]+\\[^\\]+$")
        throw Error("Cannot flatten a filesystem root.")
    if !DirExist(folderPath)
        throw Error("Selected item is not a folder: " folderPath)
    UA_FM_AssertPlain(folderPath)
    if !IsInteger(depth) || depth < 0 || depth > 999
        throw ValueError("Depth must be a whole number from 0 to 999.")
    plan := Map("source", folderPath, "depth", depth, "moves", [],
        "directories", [], "empty", [])
    UA_Flatten_Collect(plan, folderPath)
    return UA_Flatten_Validate(plan)
}

UA_Flatten_AssertUnchanged(plan) {
    fresh := UA_FlattenFolderPlan(plan["source"], plan["depth"])
    if fresh["moves"].Length != plan["moves"].Length
        || fresh["empty"].Length != plan["empty"].Length
        || fresh["directories"].Length != plan["directories"].Length
        throw Error("Folder contents changed since preview.")
    savedMoves := Map(), savedEmpty := Map()
    for entry in plan["moves"]
        savedMoves[StrLower(entry["source"])] := StrLower(entry["destination"])
    for entry in plan["empty"]
        savedEmpty[StrLower(entry["source"])] := StrLower(entry["destination"])
    for entry in fresh["moves"]
        if !savedMoves.Has(StrLower(entry["source"]))
            || savedMoves[StrLower(entry["source"])] != StrLower(entry["destination"])
            throw Error("Folder contents changed since preview.")
    for entry in fresh["empty"]
        if !savedEmpty.Has(StrLower(entry["source"]))
            || savedEmpty[StrLower(entry["source"])] != StrLower(entry["destination"])
            throw Error("Folder contents changed since preview.")
}

UA_FlattenFolderApply(plan) {
    UA_Flatten_AssertUnchanged(plan)
    ; The root is never deleted. Move files without overwriting any destination.
    moved := 0
    batch := UA_FileUndo_Begin("Folder Management", "Flatten Folders")
    for entry in plan["moves"] {
        SplitPath(entry["destination"], , &parent)
        if !DirExist(parent) {
            DirCreate(parent)
            UA_FileUndo_Record(batch, "mkdir", parent)
        }
        FileMove(entry["source"], entry["destination"], false)
        moved++
        UA_FileUndo_Record(batch, "move", entry["source"], entry["destination"], false)
    }
    for entry in plan["empty"] {
        if DirExist(entry["destination"])
            continue
        DirCreate(entry["destination"])
        UA_FileUndo_Record(batch, "mkdir", entry["destination"])
    }
    for path in plan["directories"] {
        ; Delete only when empty. New destination folders may intentionally reuse
        ; a source name; those are preserved instead of recursively deleted.
        if !DirExist(path)
            continue
        try DirDelete(path)
        if !DirExist(path)
            UA_FileUndo_Record(batch, "rmdir", path)
    }
    UA_FileUndo_Commit(batch)
    return moved
}

UA_FlattenFolders(selected, depth, previewOnly := false) {
    plans := [], errors := [], count := 0, reserved := Map()
    for folderPath in selected {
        try {
            plan := UA_FlattenFolderPlan(folderPath, depth)
            if !plan["moves"].Length && !plan["empty"].Length
                continue
            key := StrLower(plan["source"])
            if reserved.Has(key)
                throw Error("Folder selected more than once: " folderPath)
            reserved[key] := true
            for prior in plans {
                a := key "\", b := StrLower(prior["source"]) "\"
                if InStr(a, b) = 1 || InStr(b, a) = 1
                    throw Error("Select non-overlapping root folders only.")
            }
            plans.Push(plan)
            count += plan["moves"].Length
        } catch as err
            errors.Push(folderPath ": " err.Message)
    }
    if errors.Length {
        MsgBox("No changes made. Resolve these conflicts:" Chr(10) Chr(10)
            UA_UnpackJoin(errors), "Ungroup Levels", 48)
        return
    }
    if !plans.Length {
        TrayTip("Ungroup Levels", "No nested items were eligible for ungrouping.")
        return
    }
    if previewOnly
        return Map("mode", 2, "plans", plans, "skipped", 0, "depth", depth)
    depthLabel := depth = 0 ? "all levels" : depth " level(s)"
    preview := "Ungroup " depthLabel " inside " plans.Length " selected root(s)."
        . Chr(10) count " file(s) will move; filenames will not be changed."
        . Chr(10) "Empty folders are preserved at their new depth when possible."
        . Chr(10) Chr(10)
    shown := 0
    for plan in plans {
        for move in plan["moves"] {
            if shown >= 6
                break
            preview .= move["source"] Chr(10) "  →  " move["destination"] Chr(10)
            shown++
        }
        if shown >= 6
            break
    }
    if MsgBox(preview Chr(10) "Proceed?", "Ungroup Levels", "YesNo Icon!") != "Yes"
        return

    moved := 0, successes := 0, failed := []
    for plan in plans {
        try {
            moved += UA_FlattenFolderApply(plan)
            successes++
        } catch as err {
            failed.Push(plan["source"] ": " err.Message)
            UA_Diag_Record("Folder Management", "Ungroup " plan["source"], err)
        }
    }
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    summary := "Ungrouped " successes " of " plans.Length " roots, moving " moved " file(s)."
    if failed.Length
        MsgBox(summary Chr(10) "Some files may have moved; remaining source files were not deleted."
            Chr(10) Chr(10) UA_UnpackJoin(failed), "Ungroup Levels — partial result", 48)
    else
        TrayTip("Ungroup Levels", summary)
}

; Native before/after TreeViews render the same validated plans as Apply.
UA_Simplify_TreeAdd(tree, rootId, nodes, relative) {
    if relative = ""
        return
    parent := rootId, key := ""
    for segment in StrSplit(relative, "\") {
        if segment = ""
            continue
        key .= (key = "" ? "" : "\") segment
        if !nodes.Has(key) {
            if nodes.Count >= 700
                return
            nodes[key] := tree.Add(segment, parent)
            if !InStr(key, "\")
                tree.Modify(parent, "Expand")
        }
        parent := nodes[key]
    }
}

UA_Simplify_Scan(folder, entries, limit := 700) {
    if entries.Length >= limit
        return
    Loop Files, folder "\*", "FD" {
        if entries.Length >= limit
            break
        isFolder := InStr(A_LoopFileAttrib, "D") != 0
        entries.Push(Map("path", A_LoopFileFullPath, "directory", isFolder))
        if isFolder && !InStr(A_LoopFileAttrib, "L")
            UA_Simplify_Scan(A_LoopFileFullPath, entries, limit)
    }
}

UA_Simplify_PopulateTree(before, after, batch) {
    for plan in batch["plans"] {
        source := plan["source"]
        targetRoot := batch["mode"] = 1 ? plan["destination"] : source
        beforeRoot := before.Add(source)
        afterRoot := after.Add(targetRoot)
        before.Modify(beforeRoot, "Expand")
        after.Modify(afterRoot, "Expand")
        bNodes := Map(), aNodes := Map(), entries := []
        UA_Simplify_Scan(source, entries)
        for entry in entries {
            relative := SubStr(entry["path"], StrLen(source) + 2)
            UA_Simplify_TreeAdd(before, beforeRoot, bNodes, relative)
            if batch["mode"] = 1 {
                ; The only-child directory itself becomes the new root.
                child := plan["child"]
                if StrLower(entry["path"]) = StrLower(child)
                    continue
                if InStr(StrLower(entry["path"]), StrLower(child) "\") = 1
                    UA_Simplify_TreeAdd(after, afterRoot, aNodes,
                        SubStr(entry["path"], StrLen(child) + 2))
            } else if !entry["directory"] {
                target := UA_Flatten_Target(source, entry["path"], batch["depth"])
                UA_Simplify_TreeAdd(after, afterRoot, aNodes,
                    SubStr(target, StrLen(source) + 2))
            }
        }
        if batch["mode"] = 2 {
            ; Empty leaf directories have no files to derive their destination.
            for empty in plan["empty"] {
                target := empty["destination"]
                if StrLower(target) != StrLower(source)
                    UA_Simplify_TreeAdd(after, afterRoot, aNodes,
                        SubStr(target, StrLen(source) + 2))
            }
        }
    }
}

UA_Simplify_ShowTreePreview(batch, ownerGui) {
    ; The configuration window is hidden while preview is open, so use a
    ; standalone preview window rather than one owned by a hidden GUI.
    previewGui := Gui(, "Simplify Structure — Before / After")
    Theme.ApplyWindow(previewGui)
    previewGui.MarginX := 16, previewGui.MarginY := 14
    previewGui.SetFont("s9", "Segoe UI")
    detail := batch["mode"] = 1 ? "Promote single-child folders"
        : "Ungroup " (batch["depth"] = 0 ? "all" : batch["depth"]) " level(s)"
    previewGui.Add("Text", "x18 y15 w900", detail " — " batch["plans"].Length " folder(s); "
        batch["skipped"] " skipped.")
    previewGui.Add("Text", "x18 y47 w442", "Before")
    previewGui.Add("Text", "x476 y47 w442", "After (planned)")
    before := previewGui.Add("TreeView", "x18 y71 w440 h445")
    after := previewGui.Add("TreeView", "x476 y71 w440 h445")
    UA_Simplify_PopulateTree(before, after, batch)
    previewGui.Add("Text", "x18 y524 w900 h28",
        "Up to 700 items per selected folder are shown. No files have moved.")
    previewGui.Add("Button", "x638 y561 w130 h32", "Back").OnEvent("Click", (*) => Back())
    previewGui.Add("Button", "x780 y561 w136 h32 Default", "Apply changes")
        .OnEvent("Click", (*) => Apply())
    previewGui.OnEvent("Close", (*) => Back())
    previewGui.OnEvent("Escape", (*) => Back())
    previewGui.Show("w936 h608")
    Theme.ApplyControls(previewGui)

    Back() {
        try previewGui.Destroy()
        try ownerGui.Show()
    }
    Apply() {
        try previewGui.Destroy()
        try ownerGui.Destroy()
        UA_Simplify_ApplyPreviewBatch(batch)
    }
}

UA_Simplify_ApplyPreviewBatch(batch) {
    completed := 0, moved := 0, failures := []
    for plan in batch["plans"] {
        try {
            if batch["mode"] = 1 {
                UA_SimplifyFolderApply(plan)
                completed++
            } else {
                moved += UA_FlattenFolderApply(plan)
                completed++
            }
        } catch as err {
            failures.Push(plan["source"] ": " err.Message)
            UA_Diag_Record("Folder Management", "Apply simplified tree", err)
        }
    }
    if batch["mode"] = 1
        summary := "Simplified " completed " of " batch["plans"].Length " folder(s)."
    else
        summary := "Ungrouped " completed " of " batch["plans"].Length " roots, moving " moved " file(s)."
    if failures.Length
        MsgBox(summary Chr(10) "Some operations failed; no recursive deletion was used."
            Chr(10) Chr(10) UA_UnpackJoin(failures),
            "Simplify Structure — partial result", 48)
    else
        TrayTip("Simplify Structure", summary)
}

;=======================================================================
; Selected-file move actions (keyboard and Explorer shell)
;=======================================================================

UA_FolderMove_Selected(selectedOverride := 0) {
    if IsObject(selectedOverride)
        sourceItems := selectedOverride
    else {
        selectionText := UA_getSelectedFiles()
        sourceItems := selectionText = "" ? [] : StrSplit(selectionText, "`n")
    }

    paths := [], seen := Map()
    for itemPath in sourceItems {
        itemPath := RTrim(itemPath, "`r")
        if itemPath = ""
            continue
        normalized := StrLower(RTrim(itemPath, "\"))
        if !seen.Has(normalized) {
            seen[normalized] := true
            paths.Push(itemPath)
        }
    }
    return paths
}

UA_FolderMove_Plan(paths, destinationDir, requireDestination := true) {
    if requireDestination {
        if !DirExist(destinationDir)
            throw Error("The destination folder does not exist: " destinationDir)
        UA_FM_AssertPlain(destinationDir)
    } else {
        SplitPath(destinationDir, , &parentDir)
        if !DirExist(parentDir)
            throw Error("The destination parent folder does not exist.")
        UA_FM_AssertPlain(parentDir)
    }

    plans := [], problems := [], reserved := Map()
    normalizedDir := StrLower(RTrim(destinationDir, "\"))
    for itemPath in paths {
        if !FileExist(itemPath) {
            problems.Push("Missing item: " itemPath)
            continue
        }
        try UA_FM_AssertTree(itemPath)
        catch as err {
            problems.Push(err.Message)
            continue
        }
        SplitPath(itemPath, &itemName)
        if itemName = "" {
            problems.Push("Cannot move the filesystem root: " itemPath)
            continue
        }

        destinationPath := RTrim(destinationDir, "\") "\" itemName
        sourceKey := StrLower(RTrim(itemPath, "\"))
        targetKey := StrLower(RTrim(destinationPath, "\"))
        isFolder := !!DirExist(itemPath)
        if sourceKey = targetKey {
            problems.Push("Source and destination are the same: " itemPath)
            continue
        }
        if UA_FM_Exists(destinationPath) || reserved.Has(targetKey) {
            problems.Push("Destination already exists or is repeated: " destinationPath)
            continue
        }
        if isFolder && InStr(normalizedDir "\", sourceKey "\") = 1 {
            problems.Push("Cannot move a folder into itself: " itemPath)
            continue
        }
        reserved[targetKey] := true
        plans.Push(Map("source", itemPath, "destination", destinationPath,
            "directory", isFolder))
    }

    ; Moving both an ancestor and its nested child in one batch is ambiguous.
    for i, first in plans {
        if !first["directory"]
            continue
        sourcePrefix := StrLower(RTrim(first["source"], "\")) "\"
        for j, second in plans {
            if i != j && InStr(StrLower(second["source"]), sourcePrefix) = 1 {
                problems.Push("Nested selected folders cannot be moved together: "
                    first["source"] " / " second["source"])
                break
            }
        }
    }
    if problems.Length
        throw Error("Nothing was moved. Resolve these issues:" Chr(10)
            . UA_UnpackJoin(problems))
    return plans
}

UA_FolderMove_Apply(plans, title, quiet := false, createdFolder := "") {
    succeeded := 0, failed := []
    batch := UA_FileUndo_Begin("Folder Management", title)
    if createdFolder != ""
        UA_FileUndo_Record(batch, "mkdir", createdFolder)
    for item in plans {
        try {
            UA_FM_AssertTree(item["source"])
            SplitPath(item["destination"], , &parentDir)
            UA_FM_AssertPlain(parentDir)
            if UA_FM_Exists(item["destination"])
                throw Error("Destination appeared: " item["destination"])
            ; The preflight check avoids normal collisions; the file move also
            ; refuses overwriting at execution time.
            if item["directory"]
                DirMove(item["source"], item["destination"], "R")
            else
                FileMove(item["source"], item["destination"], false)
            succeeded++
            UA_FileUndo_Record(batch, "move", item["source"], item["destination"], item["directory"])
        } catch as err {
            failed.Push(item["source"] ": " err.Message)
            UA_Diag_Record("Folder Management", title " " item["source"], err)
        }
    }
    UA_FileUndo_Commit(batch)
    if quiet
        return Map("ok", !failed.Length, "succeeded", succeeded, "failed", failed)
    if WinActive("ahk_class CabinetWClass")
        Send("{F5}")
    if failed.Length
        MsgBox("Moved " succeeded " of " plans.Length " item(s)." Chr(10)
            . "Some items could not be moved:" Chr(10) UA_UnpackJoin(failed),
            title " - partial result", 48)
    else
        TrayTip(title, "Moved " succeeded " item(s).")
}

UA_createAndMove(selectedOverride := 0) {
    paths := UA_FolderMove_Selected(selectedOverride)
    if !paths.Length {
        MsgBox("Select one or more files or folders first.", "Create New Folder", 48)
        return
    }

    if IsObject(selectedOverride) {
        ; Creating a sibling folder needs an unambiguous parent directory.
        SplitPath(paths[1], , &currentDir)
        for itemPath in paths {
            SplitPath(itemPath, , &parentDir)
            if StrLower(parentDir) != StrLower(currentDir) {
                MsgBox("Select items from the same folder for Create Folder & Move."
                    Chr(10) "Use Move to Existing Folder for different locations.",
                    "Create New Folder", 48)
                return
            }
        }
    } else
        currentDir := UA_getCurrentExplorerPath()

    if !DirExist(currentDir) {
        MsgBox("Could not determine the parent folder.", "Create New Folder", 48)
        return
    }
    answer := InputBox("Enter folder name:", "Create New Folder", "w300 h130")
    if answer.Result != "OK"
        return
    folderName := StrReplace(answer.Value, Chr(34), "_")
    folderName := Trim(RegExReplace(folderName, "[<>:/\\|?*]", "_"), " .")
    if folderName = "" {
        MsgBox("Enter a valid folder name.", "Create New Folder", 48)
        return
    }
    newFolder := RTrim(currentDir, "\") "\" folderName
    if FileExist(newFolder) {
        MsgBox("A file or folder with that name already exists.", "Create New Folder", 48)
        return
    }
    try
        plans := UA_FolderMove_Plan(paths, newFolder, false)
    catch as err {
        MsgBox(err.Message, "Create New Folder", 48)
        return
    }

    try DirCreate(newFolder)
    catch as err {
        MsgBox("Could not create folder: " err.Message, "Create New Folder", 48)
        return
    }
    UA_FolderMove_Apply(plans, "Create Folder & Move", false, newFolder)
}

UA_moveToExistingFolder(selectedOverride := 0) {
    paths := UA_FolderMove_Selected(selectedOverride)
    if !paths.Length {
        MsgBox("Select one or more files or folders first.", "Move to Existing Folder", 48)
        return
    }

    if IsObject(selectedOverride)
        SplitPath(paths[1], , &initialDir)
    else
        initialDir := UA_getCurrentExplorerPath()

    if !DirExist(initialDir)
        initialDir := A_Desktop
    destinationDir := DirSelect("*" initialDir, 3, "Select destination folder:")
    if destinationDir = ""
        return

    try
        plans := UA_FolderMove_Plan(paths, destinationDir)
    catch as err {
        MsgBox(err.Message, "Move to Existing Folder", 48)
        return
    }
    UA_FolderMove_Apply(plans, "Move to Existing Folder")
}
