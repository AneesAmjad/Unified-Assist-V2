; A visual flat rule builder plus an advanced pane preserves arbitrary nested rules.
; Independent launcher drafts with shared item/rule editing. Preview never executes actions.
global UA_LE_Sessions := Map()

UA_QAP_ShowEditor(*) => UA_LE_Open("qap")
UA_Pie_ShowEditor(*) => UA_LE_Open("pie")

UA_LE_Open(surface, show := true, path := "") {
    global UA_LE_Sessions, UA_QAP_Config, UA_Pie_Config, UA_QAP_ConfigFile, UA_QAP_Editor
    if path = ""
        path := surface = "qap" ? UA_QAP_ConfigFile : UA_GetConfigPath("Pie.json")
    context := UA_Context_Capture()
    if UA_LE_Sessions.Has(surface) {
        existing := UA_LE_Sessions[surface]
        if show
            existing["gui"].Show()
        return existing
    }
    draft := UA_Item_Clone(surface = "qap" ? UA_QAP_Config : UA_Pie_Config)
    if surface = "qap" && !draft.Has("menus")
        draft["menus"] := []
    if surface = "pie" {
        rings := []
        for ring in draft.Get("Rings", [draft["Items"]])
            rings.Push(UA_Item_Normalize(ring))
        draft["Rings"] := rings
        if !draft.Has("Options")
            draft["Options"] := Map()
    }
    session := Map("surface", surface, "draft", draft, "context", context, "nodes", Map(), "selected", 0,
        "base", Json.stringify(surface = "qap" ? UA_QAP_Config : UA_Pie_Config, 0))
    session["path"] := path
    session["diskBase"] := FileExist(path) ? FileRead(path, "UTF-8") : ""
    g := Gui("+MinSize1000x700", surface = "qap" ? "Quick Access Popup Editor" : "Pie Menu Editor")
    session["gui"] := g
    if surface = "qap"
        UA_QAP_Editor := g
    UA_LE_Sessions[surface] := session
    g.MarginX := 12, g.MarginY := 12
    Theme.ApplyWindow(g)
    g.SetFont("s9", "Segoe UI")
    g.Add("Text", "x12 y12 w" (surface = "qap" ? 210 : 970),
        surface = "qap" ? "QAP · default and named menus" : "Pie rings, slices and provider submenus")
    if surface = "qap" {
        session["menuIndex"] := 1
        picker := g.AddDropDownList("x232 y8 w275", [])
        session["menuPicker"] := picker
        g.AddButton("x514 y8 w78", "New menu").OnEvent("Click", UA_LE_EditMenu.Bind(session, "add"))
        session["renameMenu"] := g.AddButton("x600 y8 w78", "Rename")
        session["renameMenu"].OnEvent("Click", UA_LE_EditMenu.Bind(session, "rename"))
        g.AddButton("x686 y8 w78", "Duplicate").OnEvent("Click", UA_LE_EditMenu.Bind(session, "duplicate"))
        session["deleteMenu"] := g.AddButton("x772 y8 w78", "Delete")
        session["deleteMenu"].OnEvent("Click", UA_LE_EditMenu.Bind(session, "delete"))
        UA_LE_UpdateMenuPicker(session)
        picker.OnEvent("Change", UA_LE_SwitchMenu.Bind(session))
    }
    tree := g.Add("TreeView", "x12 y40 w280 h480")
    session["tree"] := tree
    tree.OnEvent("ItemSelect", UA_LE_Select.Bind(session))
    fields := session["fields"] := Map()
    session["fieldLabels"] := Map()
    AddField("type", "Type", 42, "DropDownList", surface = "qap"
        ? UA_LE_QAP_TypeChoices()
        : ["ua_action", "provider", "submenu", "app_launch", "app_switch",
            "app_open", "shortcut", "run", "command", "send", "text",
            "function", "workflow", "separator"])
    AddField("label", "Label", 80)
    AddField("target", "Action / source", 118, "ComboBox", [])
    fields["type"].OnEvent("Change", UA_LE_Choices.Bind(session))
    AddField("icon", "Icon", 156)
    AddField("args", "Arguments", 194)
    AddField("workingDir", "Working folder", 232)
    AddField("limit", "Provider limit", 270)
    AddField("favorites", "Favorite folders", 308)
    fields["enabled"] := g.Add("CheckBox", "x440 y346 Checked", "Enabled")
    fields["passContext"] := g.Add("CheckBox", "x550 y346", "Pass context to function")
    fields["confirm"] := g.Add("CheckBox", "x760 y346", "Confirm before running")
    session["rulesButton"] := g.Add("Button", "x312 y384 w120", "Context rules...")
    session["rulesButton"].OnEvent("Click", UA_LE_Rules.Bind(session))
    ; The selected item is committed automatically on selection change, Preview and Save.
    session["previewButton"] := g.Add("Button", "x440 y384 w140", "Preview availability")
    session["previewButton"].OnEvent("Click", UA_LE_Preview.Bind(session))
    session["pickAction"] := g.Add("Button", "x590 y384 w132", "Choose action...")
    session["pickAction"].OnEvent("Click", UA_LE_ChooseBuiltIn.Bind(session))
    session["browse"] := g.Add("Button", "x590 y384 w120", "Browse EXE...")
    session["browse"].OnEvent("Click", (*) => UA_QI_BrowseExe(fields["target"]))
    session["running"] := g.Add("Button", "x718 y384 w132", "Running apps...")
    session["running"].OnEvent("Click", (*) => UA_QI_PickRunning((path) => (fields["target"].Text := path)))
    session["ruleSummary"] := g.Add("Text", "x312 y420 w670 h42", "No context restrictions")
    session["help"] := g.Add("Text", "x312 y468 w670 h46", "")
    for entry in [["Add item...", "add"], ["Duplicate", "duplicate"], ["Delete", "delete"], ["Up", "up"], ["Down", "down"], ["Indent", "indent"], ["Outdent", "outdent"]] {
        x := 12 + (A_Index - 1) * 82
        g.Add("Button", "x" x " y532 w76", entry[1]).OnEvent("Click", UA_LE_Edit.Bind(session, entry[2]))
    }
    if surface = "pie" {
        g.Add("Button", "x600 y532 w100", "Add ring").OnEvent("Click", UA_LE_Edit.Bind(session, "ring"))
        g.Add("Button", "x710 y532 w152", "Add built-in...").OnEvent("Click", UA_LE_QuickAdd.Bind(session))
        g.Add("Text", "x12 y580 w75", "Slice size")
        fields["ItemSize"] := g.Add("Edit", "x88 y576 w55", draft.Get("Options", Map()).Get("itemSize", draft["ItemSize"]))
        g.Add("Text", "x156 y580 w80", "Center size")
        fields["CenterSize"] := g.Add("Edit", "x240 y576 w55", draft.Get("Options", Map()).Get("centerSize", draft["CenterSize"]))
        g.Add("Text", "x310 y580 w70", "Radius scale")
        fields["RadiusScale"] := g.Add("Edit", "x388 y576 w55 r1 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input"), Format("{:.2f}", draft.Get("Options", Map()).Get("radiusScale", draft["RadiusScale"])))
        g.Add("Text", "x460 y580 w35", "Skin")
        skins := []
        for skin in Radify.skins.OwnProps()
            skins.Push(skin)
        fields["skin"] := g.Add("DropDownList", "x500 y576 w130", skins)
        fields["skin"].Choose(draft.Get("Options", Map()).Get("skin", "Minimal"))
        g.Add("Text", "x644 y580 w65", "Text size")
        fields["textSize"] := g.Add("Edit", "x710 y576 w45", draft.Get("Options", Map()).Get("textSize", 10))
        fields["enableTooltip"] := g.Add("CheckBox", "x780 y578", "Tooltips")
        fields["enableTooltip"].Value := draft.Get("Options", Map()).Get("enableTooltip", true)
    }
    if surface = "qap" {
        g.Add("Button", "x600 y532 w152", "Add built-in...").OnEvent("Click", UA_LE_QuickAdd.Bind(session))
        settings := draft.Get("settings", Map())
        fields["showIcons"] := g.Add("CheckBox", "x12 y578", "Show icons")
        fields["showIcons"].Value := settings.Get("showIcons", true)
        x := 150
        for entry in [["iconSize", "Icon size", 28], ["horizontalPadding", "Padding", 2], ["providerLimit", "Provider limit", 12], ["recentLimit", "Recents", 10]] {
            g.Add("Text", "x" x " y580 w85", entry[2])
            fields[entry[1]] := g.Add("Edit", "x" (x + 86) " y576 w50 r1", settings.Get(entry[1], entry[3]))
            x += 195
        }
    }
    session["status"] := g.Add("Text", "x12 y620 w970 h28", "Source: " context["exe"] " | " context["folder"] " | Selection: " context["selectionCount"])
    g.Add("Button", "x12 y658 w197", "Capture preview context (3s)").OnEvent("Click", UA_LE_Capture.Bind(session))
    g.Add("Button", "x754 y658 w120", "Save && Apply").OnEvent("Click", UA_LE_Save.Bind(session))
    g.Add("Button", "x886 y658 w95", "Cancel").OnEvent("Click", UA_LE_Close.Bind(session))
    g.OnEvent("Close", UA_LE_Close.Bind(session))
    UA_LE_Rebuild(session)
    Theme.ApplyControls(g)
    if show
        g.Show("w1000 h700")
    return session

    AddField(key, title, y, kind := "Edit", choices := 0) {
        session["fieldLabels"][key] := g.Add("Text", "x312 y" (y + 4) " w120", title)
        options := "x440 y" y " w540 c" Theme.Get("TextPrimary") " Background" Theme.Get("Input")
        fields[key] := kind = "Edit" ? g.Add("Edit", options " r1 -E0x200", "") : g.Add(kind, options, choices)
    }
}

UA_LE_QAP_TypeChoices() {
    return ["Built-in action", "Submenu", "Dynamic provider", "Keyboard shortcut",
        "Type text", "Open program or file", "Launch application",
        "Switch to application", "Open or switch application",
        "Registered function", "Workflow", "Separator", "Advanced command"]
}

UA_LE_QAP_TypeKey(label) {
    choices := Map("Built-in action", "ua_action", "Submenu", "submenu",
        "Dynamic provider", "provider", "Keyboard shortcut", "shortcut",
        "Type text", "text", "Open program or file", "run",
        "Launch application", "app_launch", "Switch to application", "app_switch",
        "Open or switch application", "app_open", "Registered function", "function",
        "Workflow", "workflow", "Separator", "separator",
        "Advanced command", "command")
    return choices.Get(label, label)
}

UA_LE_ItemKind(s) {
    label := s["fields"]["type"].Text
    return s["surface"] = "qap" ? UA_LE_QAP_TypeKey(label) : label
}

UA_LE_QAP_TypeLabel(kind) {
    if kind = "send"
        kind := "shortcut"
    for label in UA_LE_QAP_TypeChoices()
        if UA_LE_QAP_TypeKey(label) = kind
            return label
    return "Built-in action"
}

UA_LE_MenuItems(s) {
    if s["surface"] != "qap"
        return []
    index := s.Get("menuIndex", 1)
    return index = 1 ? s["draft"]["items"] : s["draft"]["menus"][index - 1]["items"]
}

UA_LE_UpdateMenuPicker(s) {
    if s["surface"] != "qap"
        return
    options := ["Default menu · context-aware"]
    for named in s["draft"].Get("menus", [])
        options.Push(named["label"])
    s["switchingMenus"] := true
    try {
        picker := s["menuPicker"]
        picker.Delete()
        picker.Add(options)
        index := Min(s.Get("menuIndex", 1), options.Length)
        s["menuIndex"] := Max(1, index)
        picker.Choose(s["menuIndex"])
        s["renameMenu"].Enabled := s["menuIndex"] > 1
        s["deleteMenu"].Enabled := s["menuIndex"] > 1
    } finally s["switchingMenus"] := false
}

UA_LE_SwitchMenu(s, *) {
    if s.Get("switchingMenus", false)
        return
    nextIndex := s["menuPicker"].Value
    if nextIndex = s["menuIndex"]
        return
    previous := s["menuIndex"]
    if !UA_LE_Apply(s) {
        s["menuPicker"].Choose(previous)
        return
    }
    s["menuIndex"] := nextIndex
    s["renameMenu"].Enabled := nextIndex > 1
    s["deleteMenu"].Enabled := nextIndex > 1
    UA_LE_Rebuild(s)
}

UA_LE_UniqueMenuId(s, title) {
    stem := Trim(RegExReplace(StrLower(title), "[^a-z0-9]+", "-"), "-")
    if stem = ""
        stem := "menu"
    stem := SubStr(stem, 1, 40)
    id := stem, suffix := 2
    Loop {
        used := false
        for named in s["draft"]["menus"]
            if named["id"] = id {
                used := true
                break
            }
        if !used
            return id
        id := stem "-" suffix++
    }
}

UA_LE_EditMenu(s, operation, *) {
    if s["surface"] != "qap" || !UA_LE_Apply(s)
        return
    menus := s["draft"]["menus"], index := s["menuIndex"]
    if operation = "delete" {
        if index = 1
            return
        if MsgBox("Delete menu '" menus[index - 1]["label"] "'? Its items will be removed from this QAP draft.",
            "Delete named menu", "YesNo Icon!") != "Yes"
            return
        menus.RemoveAt(index - 1)
        s["menuIndex"] := 1
    } else if operation = "rename" {
        if index = 1
            return
        response := InputBox("Menu name:", "Rename QAP menu", "w360",
            menus[index - 1]["label"])
        if response.Result != "OK" || Trim(response.Value) = ""
            return
        menus[index - 1]["label"] := Trim(response.Value)
    } else if operation = "add" || operation = "duplicate" {
        initial := operation = "add" ? "My actions"
            : (index = 1 ? "Default copy" : menus[index - 1]["label"] " copy")
        response := InputBox("Menu name:", operation = "add" ? "New QAP menu" : "Duplicate QAP menu",
            "w360", initial)
        if response.Result != "OK" || Trim(response.Value) = ""
            return
        title := Trim(response.Value)
        items := operation = "duplicate" ? UA_Item_Clone(UA_LE_MenuItems(s)) : []
        menus.Push(Map("id", UA_LE_UniqueMenuId(s, title), "label", title, "items", items))
        s["menuIndex"] := menus.Length + 1
    }
    UA_LE_UpdateMenuPicker(s)
    UA_LE_Rebuild(s)
    s["status"].Text := "Draft updated. Save & Apply to publish named menus."
}

UA_LE_UpdateFields(s) {
    info := UA_LE_Info(s)
    if !IsObject(info)
        return
    c := s["fields"], labelControls := s["fieldLabels"]
    if info["ring"] {
        for key in ["type", "label", "target", "icon", "args", "workingDir", "limit", "favorites",
            "enabled", "passContext", "confirm"] {
            c[key].Visible := false
            if labelControls.Has(key)
                labelControls[key].Visible := false
        }
        for key in ["rulesButton", "previewButton", "pickAction", "browse", "running"]
            s[key].Visible := false
        s["ruleSummary"].Text := "Ring " info["index"] " selected"
        s["help"].Text := "Add or select slices in this ring. Select a slice to edit its properties."
        return
    }
    for key in ["rulesButton", "previewButton"]
        s[key].Visible := true
    for key in ["type", "label"] {
        c[key].Visible := true
        labelControls[key].Visible := true
    }
    for key in ["enabled", "passContext", "confirm"]
        c[key].Visible := true
    kind := UA_LE_ItemKind(s)
    relevant := Map("target", false, "icon", true, "args", false,
        "workingDir", false, "limit", false, "favorites", false)
    if InStr("|ua_action|provider|app_launch|app_switch|app_open|shortcut|send|text|run|command|function|",
        "|" kind "|")
        relevant["target"] := true
    if InStr("|function|run|command|", "|" kind "|")
        relevant["args"] := true
    if kind = "run" || kind = "command"
        relevant["workingDir"] := true
    if kind = "provider"
        relevant["limit"] := true, relevant["favorites"] := true
    if kind = "separator"
        relevant["icon"] := false
    y := 118
    for key in ["target", "icon", "args", "workingDir", "limit", "favorites"] {
        visible := relevant[key]
        c[key].Visible := visible
        labelControls[key].Visible := visible
        if visible {
            labelControls[key].Move(, y + 4)
            c[key].Move(, y)
            y += 42
        }
    }
    labelControls["target"].Text := (kind = "send" || kind = "shortcut")
        ? "Keyboard shortcut" : kind = "text" ? "Literal text"
        : kind = "provider" ? "Provider" : kind = "ua_action" ? "Built-in action"
        : kind = "function" ? "Registered function" : "Action / source"
    c["passContext"].Visible := kind = "function"
    c["confirm"].Visible := kind != "separator" && kind != "submenu"
        && kind != "provider"
    for key in ["enabled", "passContext", "confirm"]
        c[key].Enabled := true
    app := InStr("|app_launch|app_switch|app_open|", "|" kind "|") > 0
    s["browse"].Visible := app
    s["running"].Visible := app
    s["pickAction"].Visible := kind = "ua_action"
    switch kind {
        case "send", "shortcut":
            s["help"].Text := "Use Ctrl+H, Ctrl+Shift+T or AutoHotkey ^h syntax. Keys go to the original focused window; use Literal text for typing words."
        case "text":
            s["help"].Text := "Types exact text into the original active window. Does not interpret Ctrl, Alt or AutoHotkey modifiers."
        case "provider":
            s["help"].Text := "Provider contents are generated when the menu opens. Limit = maximum results. Favorite folders can be separated by semicolons."
        case "submenu":
            s["help"].Text := "Add child items using Add or Indent. Context rules on this submenu govern visibility of all its children."
        case "workflow":
            s["help"].Text := "Add child steps under this workflow. Workflows run in sequence and require confirmation."
        case "function":
            s["help"].Text := "Select a registered function. Arguments use a JSON array. Enable Pass context only when the function expects it."
        default:
            s["help"].Text := "Only relevant properties are shown. Preview checks context and availability without running the action."
    }
}

UA_LE_Close(s, *) {
    global UA_LE_Sessions, UA_QAP_Editor
    if s["surface"] = "qap"
        UA_QAP_Editor := 0
    if s.Has("captureTimer")
        SetTimer(s["captureTimer"], 0)
    for key in ["rulesGui", "previewGui"]
        if s.Has(key)
            try s[key].Destroy()
    s["gui"].Destroy()
    if UA_LE_Sessions.Has(s["surface"])
        UA_LE_Sessions.Delete(s["surface"])
}

UA_LE_Rebuild(s, selectItem := 0) {
    tree := s["tree"]
    s["loading"] := true
    if s.Has("loadedInfo")
        s.Delete("loadedInfo")
    tree.Delete()
    s["nodes"] := Map(), s["selected"] := 0
    if s["surface"] = "pie" {
        for index, ring in s["draft"]["Rings"] {
            id := tree.Add("Ring " index, 0, "Expand")
            s["nodes"][id] := Map("ring", true, "array", s["draft"]["Rings"], "index", index, "children", ring, "parent", 0)
            AddItems(ring, id, s["nodes"][id])
        }
    } else
        AddItems(UA_LE_MenuItems(s), 0, 0)
    if !s["selected"] {
        s["selected"] := tree.GetChild(0)
        if s["surface"] = "pie" && tree.GetChild(s["selected"])
            s["selected"] := tree.GetChild(s["selected"])
    }
    s["loading"] := false
    if s["selected"] {
        tree.Modify(s["selected"], "Select Vis")
        UA_LE_Select(s, tree)
    }

    AddItems(items, parentId, parent) {
        for index, item in items {
            name := Trim(item.Get("label", ""))
            if name = ""
                name := item.Get("type", "") = "provider"
                    ? "Dynamic: " item.Get("provider", "unconfigured")
                    : "[" item.Get("type", "item") "]"
            id := tree.Add(name, parentId, "Expand")
            s["nodes"][id] := Map("ring", false, "item", item, "array", items, "index", index, "parent", parent)
            if IsObject(selectItem) && ObjPtr(item) = ObjPtr(selectItem)
                s["selected"] := id
            kind := item.Get("type", "")
            if kind = "submenu" || kind = "workflow"
                AddItems(item.Get(kind = "workflow" ? "steps" : "items", []), id, s["nodes"][id])
        }
    }
}

UA_LE_Info(s) {
    id := s["tree"].GetSelection()
    return s["nodes"].Get(id, 0)
}

UA_LE_Select(s, ctrl, *) {
    if s.Get("loading", false)
        return
    info := UA_LE_Info(s)
    if !IsObject(info)
        return
    previous := s.Get("loadedInfo", 0)
    if IsObject(previous) && !previous["ring"] && ObjPtr(previous) != ObjPtr(info) {
        try {
            candidate := UA_LE_ReadItem(s, previous)
            previous["array"][previous["index"]] := candidate
            previous["item"] := candidate
            s["tree"].Modify(s["loadedId"], "", candidate["label"])
        } catch as err {
            s["status"].Text := err.Message
            s["loading"] := true
            s["tree"].Modify(s["loadedId"], "Select")
            s["loading"] := false
            return
        }
    }
    s["loadedInfo"] := info
    s["loadedId"] := s["tree"].GetSelection()
    c := s["fields"]
    for key in ["type", "label", "target", "icon", "args", "workingDir", "limit", "favorites", "enabled", "passContext", "confirm"]
        c[key].Enabled := !info["ring"]
    if info["ring"] {
        UA_LE_UpdateFields(s)
        return
    }
    item := info["item"]
    kind := item.Get("type", "run")
    c["type"].Choose(s["surface"] = "qap"
        ? UA_LE_QAP_TypeLabel(kind) : kind)
    UA_LE_Choices(s)
    for key in ["label", "icon", "workingDir"]
        c[key].Value := item.Get(key, "")
    key := UA_Item_ValueKey(item.Get("type", ""))
    c["target"].Text := key = "" ? "" : item.Get(key, "")
    args := item.Get("args", "")
    c["args"].Value := args is Array ? Json.stringify(args, 0) : args
    c["limit"].Value := item.Get("limit", "")
    favorites := item.Get("favorites", [])
    c["favorites"].Value := UA_QAP_Join(favorites, "; ")
    for key in ["enabled", "passContext", "confirm"]
        c[key].Value := item.Get(key, key = "enabled")
    s["ruleSummary"].Text := item.Has("when") ? Json.stringify(item["when"], 0) : "No context restrictions"
    UA_LE_UpdateFields(s)
}

UA_LE_Choices(s, *) {
    global UA_Providers, UA_Item_Functions
    c := s["fields"], choices := []
    c["target"].Delete()
    switch UA_LE_ItemKind(s) {
        case "ua_action":
            for action in UA_Action_ListForPicker()
                choices.Push(action["key"] " | " action["name"])
        case "provider":
            for name in UA_Providers
                choices.Push(name)
        case "function":
            for name in UA_Item_Functions
                choices.Push(name)
    }
    if choices.Length
        c["target"].Add(choices)
    UA_LE_UpdateFields(s)
}

; The simple searchable picker and advanced free-form action field use one
; catalog. Selecting here only changes the current QAP/Pie draft.
UA_LE_ChooseBuiltIn(s, *) {
    if UA_LE_ItemKind(s) != "ua_action"
        return
    raw := s["fields"]["target"].Text
    currentKey := Trim(StrSplit(raw, "|")[1])
    UA_QI_SelectBuiltIn((key, name) => UA_LE_SetBuiltIn(s, key, name),
        s["gui"].Hwnd, currentKey)
}

UA_LE_SetBuiltIn(s, key, name) {
    if !IsObject(s["gui"]) || !DllCall("user32\IsWindow", "Ptr", s["gui"].Hwnd, "Int")
        return
    fields := s["fields"]
    fields["target"].Text := key " | " name
    if Trim(fields["label"].Value) = "" || fields["label"].Value = "New Action"
        fields["label"].Value := name
    s["status"].Text := "Selected " name ". Save && Apply publishes this draft."
}

; Build a candidate before changing the draft, so bad input cannot partially apply.
UA_LE_ReadItem(s, info := 0) {
    if !IsObject(info)
        info := UA_LE_Info(s)
    if !IsObject(info) || info["ring"]
        return 0
    item := UA_Item_Clone(info["item"]), c := s["fields"]
    kind := UA_LE_ItemKind(s)
    item["type"] := kind
    for key in ["label", "icon", "workingDir"]
        item[key] := c[key].Value
    for key in ["enabled", "passContext", "confirm"]
        item[key] := !!c[key].Value
    for key in ["action", "target", "keys", "text", "function", "provider"]
        if item.Has(key)
            item.Delete(key)
    valueKey := UA_Item_ValueKey(kind)
    if valueKey != "" {
        value := c["target"].Text
        item[valueKey] := kind = "ua_action" ? Trim(StrSplit(value, "|")[1]) : value
        if kind = "shortcut" || kind = "send"
            UA_Shortcut_Normalize(item[valueKey])
    }
    if kind != "run" && kind != "command" && item.Has("workingDir")
        item.Delete("workingDir")
    args := Trim(c["args"].Value)
    if kind = "function" {
        item["args"] := args = "" ? [] : Json.parse(args, false, true)
        if !(item["args"] is Array)
            throw ValueError("Function arguments must be a JSON array.")
    } else if kind = "run" || kind = "command"
        item["args"] := args
    else if item.Has("args")
        item.Delete("args")
    if kind != "function" && item.Has("passContext")
        item.Delete("passContext")
    limit := kind = "provider" ? Trim(c["limit"].Value) : ""
    if limit != "" {
        if !IsInteger(limit) || Integer(limit) < 0
            throw ValueError("Provider limit must be a nonnegative integer.")
        item["limit"] := Integer(limit)
    } else if item.Has("limit")
        item.Delete("limit")
    if kind = "provider" {
        favorites := []
        for path in StrSplit(StrReplace(c["favorites"].Value, "`n", ";"), ";")
            if Trim(path) != ""
                favorites.Push(Trim(path))
        if favorites.Length
            item["favorites"] := favorites
        else if item.Has("favorites")
            item.Delete("favorites")
    }
    if kind = "submenu" && !item.Has("items")
        item["items"] := []
    if kind = "workflow" && !item.Has("steps")
        item["steps"] := []
    return item
}

UA_LE_Apply(s, *) {
    try {
        item := UA_LE_ReadItem(s)
        if IsObject(item) {
            info := UA_LE_Info(s)
            info["array"][info["index"]] := item
            UA_LE_Rebuild(s, item)
        }
        s["status"].Text := "Draft updated. Save to apply to the launcher."
        return true
    } catch as err {
        s["status"].Text := err.Message
        return false
    }
}

UA_LE_Edit(s, operation, *) {
    if !UA_LE_Apply(s)
        return
    info := UA_LE_Info(s)
    if operation = "ring" {
        s["draft"]["Rings"].Push([])
        UA_LE_Rebuild(s)
        ringId := s["tree"].GetChild(0)
        Loop s["draft"]["Rings"].Length - 1
            ringId := s["tree"].GetNext(ringId)
        s["tree"].Modify(ringId, "Select Vis")
        UA_LE_Select(s, s["tree"])
        return
    }
    if operation = "add" {
        item := Map("type", "ua_action", "label", "New Action", "action", "calc")
        if IsObject(info) && info["ring"]
            info["children"].Push(item)
        else if IsObject(info) && (info["item"].Get("type", "") = "submenu" || info["item"].Get("type", "") = "workflow") {
            parent := info["item"]
            parent[parent["type"] = "workflow" ? "steps" : "items"].Push(item)
        } else if IsObject(info)
            info["array"].InsertAt(info["index"] + 1, item)
        else if s["surface"] = "qap"
            UA_LE_MenuItems(s).Push(item)
        UA_LE_Rebuild(s, item)
        return item
    }
    if !IsObject(info)
        return
    siblings := info["array"], index := info["index"]
    switch operation {
        case "delete":
            if info["ring"] && siblings.Length = 1
                return
            siblings.RemoveAt(index)
        case "duplicate":
            clone := UA_Item_Clone(siblings[index])
            if !info["ring"]
                clone["label"] := clone.Get("label", "Item") " Copy"
            siblings.InsertAt(index + 1, clone)
        case "up", "down":
            next := index + (operation = "up" ? -1 : 1)
            if next >= 1 && next <= siblings.Length
                siblings.InsertAt(next, siblings.RemoveAt(index))
        case "indent":
            if !info["ring"] && index > 1 && siblings[index - 1].Get("type", "") = "submenu"
                siblings[index - 1]["items"].Push(siblings.RemoveAt(index))
        case "outdent":
            parent := info["parent"]
            if !info["ring"] && IsObject(parent) && !parent["ring"]
                parent["array"].InsertAt(parent["index"] + 1, siblings.RemoveAt(index))
    }
    UA_LE_Rebuild(s)
}

; Fast path for the common built-in action, without changing the advanced
; Add workflow for providers, submenus, workflows, and custom commands.
UA_LE_QuickAdd(s, *) {
    if !UA_LE_Apply(s)
        return
    UA_QI_SelectBuiltIn((key, name) => UA_LE_QuickAddSelected(s, key, name),
        s["gui"].Hwnd)
}

UA_LE_QuickAddSelected(s, key, name) {
    global UA_LE_Sessions
    surface := s["surface"]
    if !UA_LE_Sessions.Has(surface)
        || ObjPtr(UA_LE_Sessions[surface]) != ObjPtr(s)
        return
    item := UA_LE_Edit(s, "add")
    if !IsObject(item)
        return
    item["type"] := "ua_action"
    item["action"] := key
    item["label"] := name
    UA_LE_Rebuild(s, item)
    s["status"].Text := "Added " name " to draft. Save && Apply to publish."
}

UA_LE_Capture(s, *) {
    global UA_LE_Sessions
    if !UA_LE_Sessions.Has(s["surface"])
        || ObjPtr(UA_LE_Sessions[s["surface"]]) != ObjPtr(s)
        return
    ; Timer-based, never block the window switch or editor message loop.
    if s.Has("captureTimer")
        SetTimer(s["captureTimer"], 0)
    s["status"].Text := "Switch to the source window. Capturing a preview in 3 seconds; context rules are edited separately."
    s["gui"].Hide()
    timer := (*) => Capture()
    s["captureTimer"] := timer
    SetTimer(timer, -3000)
    Capture() {
        if !UA_LE_Sessions.Has(s["surface"])
            || ObjPtr(UA_LE_Sessions[s["surface"]]) != ObjPtr(s)
            return
        s.Delete("captureTimer")
        try {
            s["context"] := UA_Context_Capture()
            s["status"].Text := "Preview source: " s["context"]["exe"] " | " s["context"]["folder"]
                . " | Selection: " s["context"]["selectionCount"]
        } catch as err {
            s["status"].Text := "Could not capture context: " err.Message
            UA_Diag_Record("Launcher Editor", "Capture preview context", err)
        } finally {
            if WinExist("ahk_id " s["gui"].Hwnd)
                s["gui"].Show()
        }
    }
}

UA_LE_Preview(s, show := true, *) {
    if !UA_LE_Apply(s)
        return
    if s.Has("previewGui")
        try s["previewGui"].Destroy()
    g := Gui("+Owner" s["gui"].Hwnd, "Availability Preview")
    s["previewGui"] := g
    Theme.ApplyWindow(g)
    ctx := s["context"]
    g.Add("Text", "w840 h42", "Captured source: " ctx["exe"] " | " ctx["folder"] " | Selected: " ctx["selectionCount"] "`nThis preview does not run actions.")
    list := g.Add("ListView", "w840 h380", ["Item", "Availability / reason"])
    rings := s["surface"] = "pie" ? s["draft"]["Rings"] : [UA_LE_MenuItems(s)]
    for index, items in rings
        AddRows(items, s["surface"] = "pie" ? "Ring " index " / " : "")
    list.ModifyCol(1, 310), list.ModifyCol(2, 500)
    Theme.ApplyControls(g)
    if show
        g.Show()
    AddRows(items, prefix, ancestorReason := "", depth := 0) {
        if depth > 8
            return
        for item in items {
            reason := ancestorReason != "" ? ancestorReason : UA_Item_Reason(item, ctx)
            kind := item.Get("type", "")
            if reason = "" && kind = "provider" {
                request := item.Clone()
                if s["surface"] = "qap" {
                    settings := s["draft"].Get("settings", Map())
                    for key, fallback in Map("limit", settings.Get("providerLimit", 12), "recentLimit", settings.Get("recentLimit", 10), "favorites", settings.Get("favorites", []))
                        if !request.Has(key)
                            request[key] := fallback
                } else if !request.Has("limit")
                    request["limit"] := 8
                entries := UA_Provider_Get(request, ctx)
                reason := entries.Length " provider entries available"
            }
            list.Add("", prefix item.Get("label", "[" kind "]"), reason = "" ? "Available" : reason)
            if kind = "submenu" || kind = "workflow"
                AddRows(item.Get(kind = "workflow" ? "steps" : "items", []), prefix item.Get("label", "") " / ", ancestorReason != "" ? ancestorReason : UA_Item_Reason(item, ctx), depth + 1)
        }
    }
}

UA_LE_Save(s, *) {
    global UA_QAP_Config, UA_QAP_LastGoodConfig, UA_Pie_Config
    if !UA_LE_Apply(s)
        return false
    try {
        disk := FileExist(s["path"]) ? FileRead(s["path"], "UTF-8") : ""
        if disk != s["diskBase"]
            throw ValueError("The file changed outside this editor. Cancel and reopen to load the latest version.")
        current := s["surface"] = "qap" ? UA_QAP_Config : UA_Pie_Config
        if Json.stringify(current, 0) != s["base"]
            throw ValueError("The configuration changed since this editor opened. Cancel and reopen to avoid overwriting newer changes.")
        if s["surface"] = "qap" {
            candidate := UA_Item_Clone(s["draft"])
            settings := candidate.Get("settings", Map())
            for key, maximum in Map("iconSize", 64, "horizontalPadding", 12, "providerLimit", 200, "recentLimit", 200) {
                value := s["fields"][key].Value
                minimum := key = "iconSize" ? 16 : 0
                if !IsInteger(value) || value < minimum || value > maximum
                    throw ValueError(key " must be between " minimum " and " maximum ".")
                settings[key] := Integer(value)
            }
            settings["showIcons"] := !!s["fields"]["showIcons"].Value
            candidate["settings"] := settings
            UA_QAP_ValidateConfig(candidate)
            UA_Settings_CheckQAP(candidate)
            UA_Config_Write(s["path"], candidate)
            UA_QAP_Config := UA_Item_Clone(candidate)
            UA_QAP_LastGoodConfig := UA_Item_Clone(candidate)
            UA_Provider_Invalidate()
            UA_Settings_SyncQAP()  ; also refresh named-menu shortcut entries
        } else {
            candidate := UA_Item_Clone(s["draft"]), c := s["fields"]
            for key in ["ItemSize", "CenterSize", "textSize"] {
                value := c[key].Value
                if !IsInteger(value)
                    throw ValueError(key " must be an integer.")
                if key = "textSize"
                    candidate["Options"][key] := Integer(value)
                else
                    candidate[key] := Integer(value)
            }
            candidate["RadiusScale"] := Number(c["RadiusScale"].Value)
            candidate["Options"]["skin"] := c["skin"].Text
            candidate["Options"]["enableTooltip"] := !!c["enableTooltip"].Value
            for key in ["itemSize", "centerSize", "radiusScale"]
                if candidate["Options"].Has(key)
                    candidate["Options"].Delete(key)
            UA_Pie_SaveConfig(candidate, s["path"])
        }
        UA_LE_Close(s)
        return true
    } catch as err {
        s["status"].Text := "Cannot save: " err.Message
        return false
    }
}

UA_LE_Rules(s, show := true, *) {
    if !UA_LE_Apply(s)
        return
    info := UA_LE_Info(s)
    if !IsObject(info) || info["ring"]
        return
    item := info["item"]
    if s.Has("rulesGui")
        try s["rulesGui"].Destroy()
    g := Gui("+Owner" s["gui"].Hwnd, "Context Rules")
    s["rulesGui"] := g
    Theme.ApplyWindow(g)
    g.Add("Text", "w760", "Add conditions, choose how they combine, then Build Visual Rules. Existing nested rules remain intact until you replace them.")
    mode := g.Add("DropDownList", "w220 Choose1", ["All conditions (AND)", "Any condition (OR)", "No condition (NOT)"])
    rows := g.Add("ListView", "w760 h160", ["Field", "Value"])
    field := g.Add("DropDownList", "w180 Choose1", ["context", "exe", "class", "title", "folder", "invocation", "extensions", "selectionMin", "selectionMax"])
    value := g.Add("Edit", "x+10 w410")
    g.Add("Button", "x+10 w80", "Add").OnEvent("Click", Add)
    g.Add("Button", "xm w130", "Remove selected").OnEvent("Click", Remove)
    g.Add("Button", "x+10 w150", "Build Visual Rules").OnEvent("Click", Build)
    g.Add("Text", "xm w760", "Extensions omit the dot; comma separates alternatives. Title/folder use contains; other text uses exact matching. Counts are nonnegative integers.")
    visual := UA_LE_VisualRules(item.Get("when", Map()))
    if IsObject(visual) {
        mode.Choose(visual["mode"])
        for row in visual["rows"]
            rows.Add("", row[1], row[2])
    }
    raw := g.Add("Edit", "w760 h155 Multi WantTab", Json.stringify(item.Get("when", Map())))
    note := g.Add("Text", "w760 h36", "Advanced rules can also be edited here. Apply validates before changing the draft.")
    g.Add("Button", "w120", "Apply Rules").OnEvent("Click", Apply)
    g.Add("Button", "x+10 w100", "Cancel").OnEvent("Click", (*) => g.Destroy())
    g.OnEvent("Close", (*) => g.Destroy())
    rows.ModifyCol(1, 160), rows.ModifyCol(2, 560)
    Theme.ApplyControls(g)
    s["rulesState"] := Map("rows", rows, "field", field, "value", value, "mode", mode, "raw", raw, "build", Build, "apply", Apply, "add", Add)
    if show
        g.Show()
    Add(*) {
        if Trim(value.Value) != ""
            rows.Add("", field.Text, value.Value)
        value.Value := ""
    }
    Remove(*) {
        index := rows.GetNext()
        if index
            rows.Delete(index)
    }
    Build(*) {
        try {
            clauses := []
            Loop rows.GetCount() {
                key := rows.GetText(A_Index, 1), text := Trim(rows.GetText(A_Index, 2))
                if key = "selectionMin" || key = "selectionMax" {
                    if !IsInteger(text) || Integer(text) < 0
                        throw ValueError("Selection counts must be nonnegative integers.")
                    expected := Integer(text)
                } else {
                    values := []
                    for part in StrSplit(text, ",")
                        if Trim(part) != ""
                            values.Push(Trim(part))
                    expected := values.Length = 1 ? values[1] : values
                }
                clauses.Push(Map(key, expected))
            }
            rule := clauses.Length = 0 ? Map() : mode.Value = 2 ? Map("any", clauses) : mode.Value = 3 ? Map("not", Map("any", clauses)) : Map("all", clauses)
            UA_Context_Validate(rule)
            raw.Value := Json.stringify(rule)
            note.Text := "Visual rules built. Apply Rules to keep them in this draft."
        } catch as err
            note.Text := err.Message
    }
    Apply(*) {
        try {
            rule := Json.parse(raw.Value, false, true)
            UA_Context_Validate(rule)
            if rule.Count
                item["when"] := rule
            else if item.Has("when")
                item.Delete("when")
            UA_LE_Rebuild(s, item)
            g.Destroy()
        } catch as err
            note.Text := err.Message
    }
}

UA_LE_IsEditing() {
    global UA_LE_Sessions
    for surface, session in UA_LE_Sessions
        for key in ["gui", "rulesGui", "previewGui"]
            if session.Has(key) {
                try {
                    if WinActive("ahk_id " session[key].Hwnd)
                        return true
                }
            }
    return false
}

UA_LE_VisualRules(rule) {
    clauses := [], mode := 1
    if rule.Count = 1 && rule.Has("all")
        clauses := rule["all"]
    else if rule.Count = 1 && rule.Has("any") {
        clauses := rule["any"]
        mode := 2
    } else if rule.Count = 1 && rule.Has("not") && rule["not"].Count = 1 && rule["not"].Has("any") {
        clauses := rule["not"]["any"]
        mode := 3
    } else
        clauses := [rule]
    rows := []
    for clause in clauses
        for key, value in clause {
            if key = "all" || key = "any" || key = "not"
                return 0
            rows.Push([key, value is Array ? UA_QAP_Join(value, ", ") : value])
        }
    return Map("mode", mode, "rows", rows)
}
