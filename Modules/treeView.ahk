;=======================================================================
; TREE VIEW FUNCTION
;=======================================================================

UA_ShowTreeStructure(pathOverride := "") {
    Global UA_TreeEdit, UA_TreeBtnCopy, UA_TreeBtnClose
    Global TreeViewGui, ogcUA_TreeEdit, ogcButtonUA_TreeBtnCopy, ogcButtonUA_TreeBtnClose

    folders := IsObject(pathOverride) ? pathOverride
        : [pathOverride != "" ? pathOverride : UA_getCurrentExplorerPath()]
    if !folders.Length || (folders.Length = 1 && folders[1] = "") {
        MsgBox("Could not determine current directory.", "Error", 48)
        return
    }

    ; One combined window for a multi-folder selection. Preserve the
    ; original single-folder output when invoked by a keyboard shortcut.
    UA_treeContent := "", successful := 0, failures := []
    for index, path in folders {
        if !DirExist(path) {
            failures.Push(path ": Folder does not exist.")
            continue
        }
        tempFile := A_Temp "\UA_TreeOutput_" A_TickCount "_" index ".txt"
        try {
            ; Run tree with both files and directories using ASCII tree glyphs.
            code := RunWait(A_ComSpec " /d /c tree /F /A `"" path "`" > `"" tempFile "`"", , "Hide")
            if code != 0
                throw Error("tree returned exit code " code)
            output := FileRead(tempFile)
            if output = ""
                throw Error("No folder tree was produced.")
            if folders.Length > 1
                UA_treeContent .= "=== " path " ===" Chr(13) Chr(10)
            UA_treeContent .= output Chr(13) Chr(10)
            successful++
        } catch as err {
            failures.Push(path ": " err.Message)
            UA_Diag_Record("Tree View", "Build folder tree", err)
        } finally {
            try FileDelete(tempFile)
        }
    }
    if !successful {
        MsgBox("Failed to generate folder trees." Chr(10) UA_UnpackJoin(failures),
            "Folder Structure", 48)
        return
    }
    if failures.Length
        UA_treeContent .= Chr(13) Chr(10) "Skipped folders:" Chr(13) Chr(10)
            . UA_UnpackJoin(failures)

    ; Create GUI
    try TreeViewGui.Destroy()
    TreeViewGui := Gui("+Resize +AlwaysOnTop", folders.Length = 1
        ? "Folder Structure: " folders[1] : "Folder Structures (" successful ")")
    TreeViewGui.OnEvent("Size", TreeViewGuiGuiSize)
    Theme.ApplyWindow(TreeViewGui)
    TreeViewGui.SetFont("s10", "Courier New")  ; Monospace font for alignment
    ogcUA_TreeEdit := TreeViewGui.Add("Edit", "x10 y10 w600 h500 vUA_TreeEdit ReadOnly -Wrap HScroll -E0x200 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"))
    ogcUA_TreeEdit.Value := UA_treeContent
    TreeViewGui.SetFont("s9", "Segoe UI")
    ogcButtonUA_TreeBtnCopy := TreeViewGui.Add("Button", "x180 y520 w150 h30 vUA_TreeBtnCopy", "Copy to Clipboard")
    ogcButtonUA_TreeBtnCopy.OnEvent("Click", UA_TreeCopy.Bind("Normal"))
    ogcButtonUA_TreeBtnClose := TreeViewGui.Add("Button", "x350 y520 w100 h30 vUA_TreeBtnClose", "Close")
    ogcButtonUA_TreeBtnClose.OnEvent("Click", UA_TreeGuiClose.Bind("Normal"))

    TreeViewGui.Show("w620 h560")
    Theme.ApplyControls(TreeViewGui)
    ogcButtonUA_TreeBtnClose.Focus()
}

UA_TreeCopy(*) {
    Global ogcUA_TreeEdit
    A_Clipboard := ogcUA_TreeEdit.Value
    TrayTip("Unified Assist", "Tree structure copied to clipboard.", 1)
}

UA_TreeGuiClose(*) {
    Global TreeViewGui
    Try TreeViewGui.Destroy()
}

TreeViewGuiGuiSize(thisGui := "", MinMax := "", A_GuiWidth := "", A_GuiHeight := "") {
    Global ogcUA_TreeEdit, ogcButtonUA_TreeBtnCopy, ogcButtonUA_TreeBtnClose
    if (MinMax = 1)
        return

    NewEditW := A_GuiWidth - 20
    NewEditH := A_GuiHeight - 50
    ogcUA_TreeEdit.Move(, , NewEditW, NewEditH)

    ButtonY := A_GuiHeight - 40
    Button1X := (A_GuiWidth / 2) - 130
    Button2X := (A_GuiWidth / 2) + 10
    ogcButtonUA_TreeBtnCopy.Move(Button1X, ButtonY)
    ogcButtonUA_TreeBtnClose.Move(Button2X, ButtonY)
}
