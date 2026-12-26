;=======================================================================
; ADVANCED MULTI-ROW CALCULATOR
;=======================================================================

UA_ShowAdvancedCalculator() {
    Global UA_AC_RowCount, UA_AC_Hwnd, UA_AC_ExprHwnds, UA_AC_ResultHwnds, UA_AC_TotalText, AdvancedCalc

    if (UA_AC_Hwnd && WinExist("ahk_id " . UA_AC_Hwnd)) {
        WinActivate("ahk_id " UA_AC_Hwnd)
        return
    }

    AdvancedCalc := Gui("+AlwaysOnTop +ToolWindow", "Advanced Calculator"), UA_AC_Hwnd := AdvancedCalc.Hwnd
    AdvancedCalc.OnEvent("Close", AdvancedCalcGuiClose)
    AdvancedCalc.OnEvent("Escape", AdvancedCalcGuiEscape)
    AdvancedCalc.MarginX := 10, AdvancedCalc.MarginY := 10
    Theme.ApplyWindow(AdvancedCalc)
    AdvancedCalc.Add("Text", "x10 y12 w30 Center", "Row")
    AdvancedCalc.Add("Text", "x50 y12 w400", "Formula")
    AdvancedCalc.Add("Text", "x465 y12 w185 Right", "Result")

    UA_AC_ExprHwnds := []
    UA_AC_ResultHwnds := []

    Loop UA_AC_RowCount {
        UA_row := A_Index
        UA_y := 36 + ((UA_row - 1) * 27)

        AdvancedCalc.SetFont("s9 c" Theme.Get("TextSecondary"), "Segoe UI")
        AdvancedCalc.Add("Text", "x10 y" . UA_y . " w30 h23 Center +0x200", "A" . UA_row)
        AdvancedCalc.SetFont("s10 c" Theme.Get("TextPrimary"), "Segoe UI")
        Edit1 := AdvancedCalc.Add("Edit", "x50 y" . UA_y . " w400 h23 -E0x200 Background" Theme.Get("Input")), UA_exprHwnd := Edit1.hwnd
        Theme.Frame(Edit1)
        Edit1.OnEvent("Change", UA_AC_InputChanged.Bind("Normal"))
        UA_AC_ExprHwnds.Push(UA_exprHwnd)
        AdvancedCalc.SetFont("s10 c" Theme.Get("Accent"), "Segoe UI")
        Edit2 := AdvancedCalc.Add("Edit", "x465 y" . UA_y . " w185 h23 ReadOnly -Tabstop Right -E0x200 Background" Theme.Get("Input")), UA_resultHwnd := Edit2.hwnd
        Theme.Frame(Edit2)
        UA_AC_ResultHwnds.Push(UA_resultHwnd)
    }

    UA_helpY := 36 + (UA_AC_RowCount * 27) + 5
    UA_buttonY := UA_helpY + 34
    AdvancedCalc.SetFont("s9 c" Theme.Get("TextSecondary"), "Segoe UI")
    AdvancedCalc.Add("Text", "x10 y" . UA_helpY . " w640 h28", "References: A1 * 2 or A1 + A3   |   Functions: sum(), sum(A1:A5), sqrt, abs, round, min, max")
    AdvancedCalc.SetFont("s9 c" Theme.Get("TextPrimary"), "Segoe UI")
    ogcButtonClearAll := AdvancedCalc.Add("Button", "x10 y" . UA_buttonY . " w90", "Clear All")
    ogcButtonClearAll.OnEvent("Click", UA_AC_ClearAll.Bind("Normal"))
    ogcButtonCopyResults := AdvancedCalc.Add("Button", "x+8 w110", "Copy Results")
    ogcButtonCopyResults.OnEvent("Click", UA_AC_CopyResults.Bind("Normal"))
    ogcButtonClose := AdvancedCalc.Add("Button", "x+8 w80", "Close")
    ogcButtonClose.OnEvent("Click", UA_AC_Close.Bind("Normal"))
    AdvancedCalc.SetFont("s9 c" Theme.Get("Accent"), "Segoe UI")
    UA_AC_TotalText := AdvancedCalc.Add("Text", "x465 y" . UA_buttonY . " w185 h23 Right +0x200", "Total: 0")

    UA_guiHeight := UA_buttonY + 42
    AdvancedCalc.Title := "Advanced Calculator"
    AdvancedCalc.Show("w660 h" . UA_guiHeight)
    Theme.ApplyControls(AdvancedCalc)
    GuiCtrlFromHwnd(UA_AC_ExprHwnds[1]).Focus()
    UA_AC_Recalculate()
}

UA_AC_Recalculate() {
    Global UA_AC_RowCount, UA_AC_Expressions, UA_AC_Results, UA_AC_Errors, UA_AC_States
    Global UA_AC_ExprHwnds, UA_AC_ResultHwnds, UA_AC_TotalText

    UA_AC_Expressions := []
    UA_AC_Results := []
    UA_AC_Errors := []
    UA_AC_States := []

    Loop UA_AC_RowCount {
        UA_row := A_Index
        UA_exprHwnd := UA_AC_ExprHwnds[UA_row]
        UA_expression := GuiCtrlFromHwnd(UA_exprHwnd).Value
        UA_AC_Expressions.Push(Trim(UA_expression))
        UA_AC_Results.Push("")
        UA_AC_Errors.Push("")
        UA_AC_States.Push(0)
    }

    Loop UA_AC_RowCount
        UA_AC_EvaluateRow(A_Index)

    Loop UA_AC_RowCount {
        UA_row := A_Index
        UA_resultHwnd := UA_AC_ResultHwnds[UA_row]

        if (UA_AC_Errors[UA_row] != "") {
            UA_display := UA_AC_Errors[UA_row]
            GuiCtrlFromHwnd(UA_resultHwnd).Opt("+c" Theme.Get("Danger"))
        } else if (UA_AC_Expressions[UA_row] = "") {
            UA_display := ""
            GuiCtrlFromHwnd(UA_resultHwnd).Opt("+c" Theme.Get("Accent"))
        } else {
            UA_display := UA_AC_FormatNumber(UA_AC_Results[UA_row])
            GuiCtrlFromHwnd(UA_resultHwnd).Opt("+c" Theme.Get("Accent"))
        }

        GuiCtrlFromHwnd(UA_resultHwnd).Value := UA_display
    }

    UA_allRowsTotal := 0
    Loop UA_AC_RowCount {
        UA_row := A_Index
        if (UA_AC_Expressions[UA_row] != "" && UA_AC_Errors[UA_row] = "")
            UA_allRowsTotal += UA_AC_Results[UA_row]
    }
    if IsObject(UA_AC_TotalText)
        UA_AC_TotalText.Value := "Total: " . UA_AC_FormatNumber(UA_allRowsTotal)
}

UA_AC_EvaluateRow(UA_row) {
    Global UA_AC_RowCount, UA_AC_Expressions, UA_AC_Results, UA_AC_Errors, UA_AC_States

    if (UA_AC_States[UA_row] = 2)
        return

    if (UA_AC_States[UA_row] = 1) {
        UA_AC_Errors[UA_row] := "#CYCLE!"
        return
    }

    UA_expression := UA_AC_Expressions[UA_row]
    if (UA_expression = "") {
        UA_AC_States[UA_row] := 2
        return
    }

    UA_AC_States[UA_row] := 1
    UA_resolved := UA_expression

    ; Expand spreadsheet-style ranges before normal A1/R1 reference replacement.
    ; Example: sum(A1:A5) becomes sum(<calculated total>) and then continues
    ; through the ordinary expression parser.
    while (UA_rangePos := RegExMatch(UA_resolved, "i)sum\s*\(\s*(?:A|R)(\d+)\s*:\s*(?:A|R)(\d+)\s*\)", &UA_rangeMatch)) {
        UA_rangeStart := UA_rangeMatch[1] + 0
        UA_rangeEnd := UA_rangeMatch[2] + 0
        if (UA_rangeStart < 1 || UA_rangeEnd < 1 || UA_rangeStart > UA_AC_RowCount || UA_rangeEnd > UA_AC_RowCount) {
            UA_AC_Errors[UA_row] := "#REF!"
            UA_AC_States[UA_row] := 2
            return
        }

        UA_fromRow := Min(UA_rangeStart, UA_rangeEnd)
        UA_toRow := Max(UA_rangeStart, UA_rangeEnd)
        UA_rangeTotal := 0
        Loop UA_toRow - UA_fromRow + 1 {
            UA_sumRow := UA_fromRow + A_Index - 1
            if (UA_AC_Expressions[UA_sumRow] = "")
                continue
            UA_AC_EvaluateRow(UA_sumRow)
            if (UA_AC_Errors[UA_sumRow] != "") {
                UA_AC_Errors[UA_row] := UA_AC_Errors[UA_sumRow]
                UA_AC_States[UA_row] := 2
                return
            }
            UA_rangeTotal += UA_AC_Results[UA_sumRow]
        }

        UA_rangeReplacement := "(" . UA_rangeTotal . ")"
        UA_resolved := SubStr(UA_resolved, 1, UA_rangePos - 1)
            . UA_rangeReplacement
            . SubStr(UA_resolved, UA_rangePos + StrLen(UA_rangeMatch[0]))
    }

    UA_searchPos := 1
    UA_referenceCount := 0

    while (UA_matchPos := RegExMatch(UA_resolved, "i)\b(?:A|R)(\d+)\b", &UA_match, (UA_searchPos)<1 ? (UA_searchPos)-1 : (UA_searchPos))) {
        UA_referenceCount++
        if (UA_referenceCount > 100) {
            UA_AC_Errors[UA_row] := "#ERROR!"
            UA_AC_States[UA_row] := 2
            return
        }

        UA_refRow := UA_match[1] + 0
        if (UA_refRow < 1 || UA_refRow > UA_AC_RowCount) {
            UA_AC_Errors[UA_row] := "#REF!"
            UA_AC_States[UA_row] := 2
            return
        }

        UA_AC_EvaluateRow(UA_refRow)
        if (UA_AC_Errors[UA_refRow] != "") {
            UA_AC_Errors[UA_row] := UA_AC_Errors[UA_refRow]
            UA_AC_States[UA_row] := 2
            return
        }
        if (UA_AC_Expressions[UA_refRow] = "") {
            UA_AC_Errors[UA_row] := "#REF!"
            UA_AC_States[UA_row] := 2
            return
        }

        UA_replacement := "(" . UA_AC_Results[UA_refRow] . ")"
        UA_resolved := SubStr(UA_resolved, 1, UA_matchPos - 1)
            . UA_replacement
            . SubStr(UA_resolved, (UA_matchPos + StrLen((UA_match&&UA_match[0])))<1 ? (UA_matchPos + StrLen((UA_match&&UA_match[0])))-1 : (UA_matchPos + StrLen((UA_match&&UA_match[0]))))
        UA_searchPos := UA_matchPos + StrLen(UA_replacement)
    }

    UA_parser := {text: UA_resolved, pos: 1, error: "", currentRow: UA_row}
    UA_value := UA_AC_ParseExpression(&UA_parser)
    UA_AC_SkipSpaces(&UA_parser)

    if (UA_parser.error != "" || UA_parser.pos <= StrLen(UA_parser.text)) {
        UA_AC_Errors[UA_row] := (UA_parser.error != "") ? UA_parser.error : "#ERROR!"
    } else {
        UA_AC_Results[UA_row] := UA_value + 0
    }
    UA_AC_States[UA_row] := 2
}

UA_AC_ParseExpression(&UA_parser) {
    UA_value := UA_AC_ParseTerm(&UA_parser)

    Loop{
        UA_AC_SkipSpaces(&UA_parser)
        UA_operator := SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1)
        if (UA_operator != "+" && UA_operator != "-")
            break
        UA_parser.pos++
        UA_right := UA_AC_ParseTerm(&UA_parser)
        if (UA_parser.error != "")
            return 0
        UA_value := (UA_operator = "+") ? UA_value + UA_right : UA_value - UA_right
    }
    return UA_value
}

UA_AC_ParseTerm(&UA_parser) {
    UA_value := UA_AC_ParsePower(&UA_parser)

    Loop{
        UA_AC_SkipSpaces(&UA_parser)
        UA_operator := SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1)
        if (UA_operator != "*" && UA_operator != "/" && UA_operator != "%")
            break

        ; A double asterisk is handled as exponentiation by ParsePower.
        if (UA_operator = "*" && SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 2) = "**")
            break

        UA_parser.pos++
        UA_right := UA_AC_ParsePower(&UA_parser)
        if (UA_parser.error != "")
            return 0

        if ((UA_operator = "/" || UA_operator = "%") && UA_right = 0) {
            UA_parser.error := "#DIV/0!"
            return 0
        }

        if (UA_operator = "*")
            UA_value := UA_value * UA_right
        else if (UA_operator = "/")
            UA_value := UA_value / UA_right
        else
            UA_value := Mod(UA_value, UA_right)
    }
    return UA_value
}

UA_AC_ParsePower(&UA_parser) {
    UA_value := UA_AC_ParseUnary(&UA_parser)
    UA_AC_SkipSpaces(&UA_parser)

    UA_operatorLength := 0
    if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 2) = "**")
        UA_operatorLength := 2
    else if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) = "^")
        UA_operatorLength := 1

    if (UA_operatorLength) {
        UA_parser.pos += UA_operatorLength
        UA_right := UA_AC_ParsePower(&UA_parser)
        if (UA_parser.error != "")
            return 0
        UA_value := UA_value ** UA_right
    }
    return UA_value
}

UA_AC_ParseUnary(&UA_parser) {
    UA_AC_SkipSpaces(&UA_parser)
    UA_operator := SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1)
    if (UA_operator = "+" || UA_operator = "-") {
        UA_parser.pos++
        UA_value := UA_AC_ParseUnary(&UA_parser)
        return (UA_operator = "-") ? -UA_value : UA_value
    }
    return UA_AC_ParsePrimary(&UA_parser)
}

UA_AC_ParsePrimary(&UA_parser) {
    UA_AC_SkipSpaces(&UA_parser)
    UA_character := SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1)

    if (UA_character = "(") {
        UA_parser.pos++
        UA_value := UA_AC_ParseExpression(&UA_parser)
        UA_AC_SkipSpaces(&UA_parser)
        if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) != ")") {
            UA_parser.error := "#ERROR!"
            return 0
        }
        UA_parser.pos++
        return UA_value
    }

    UA_remaining := SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos))
    if RegExMatch(UA_remaining, "^(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?", &UA_number) {
        UA_parser.pos += StrLen((UA_number&&UA_number[0]))
        return (UA_number&&UA_number[0]) + 0
    }

    if RegExMatch(UA_remaining, "i)^([a-z_]+)", &UA_identifier) {
        UA_name := UA_ToLower(UA_identifier[1])
        UA_parser.pos += StrLen(UA_identifier[1])

        if (UA_name = "pi")
            return 3.141592653589793
        if (UA_name = "e")
            return 2.718281828459045

        UA_AC_SkipSpaces(&UA_parser)
        if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) != "(") {
            UA_parser.error := "#NAME?"
            return 0
        }
        UA_parser.pos++

        UA_arguments := []
        UA_AC_SkipSpaces(&UA_parser)
        if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) != ")") {
            Loop{
                UA_arguments.Push(UA_AC_ParseExpression(&UA_parser))
                if (UA_parser.error != "")
                    return 0
                UA_AC_SkipSpaces(&UA_parser)
                if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) != ",")
                    break
                UA_parser.pos++
            }
        }

        if (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) != ")") {
            UA_parser.error := "#ERROR!"
            return 0
        }
        UA_parser.pos++
        return UA_AC_ApplyFunction(UA_name, UA_arguments, &UA_parser)
    }

    UA_parser.error := "#ERROR!"
    return 0
}

UA_AC_ApplyFunction(UA_name, UA_arguments, &UA_parser) {
    UA_count := UA_arguments.Length

    if (UA_name = "sum") {
        ; sum() totals every populated row above the current row. Any explicit
        ; arguments retain ordinary function behaviour: sum(2, A1, 5).
        if (UA_count > 0) {
            UA_total := 0
            for , UA_argument in UA_arguments
                UA_total += UA_argument
            return UA_total
        }

        Global UA_AC_Expressions, UA_AC_Results, UA_AC_Errors
        UA_total := 0
        Loop UA_parser.currentRow - 1 {
            UA_sumRow := A_Index
            if (UA_AC_Expressions[UA_sumRow] = "")
                continue
            UA_AC_EvaluateRow(UA_sumRow)
            if (UA_AC_Errors[UA_sumRow] != "") {
                UA_parser.error := UA_AC_Errors[UA_sumRow]
                return 0
            }
            UA_total += UA_AC_Results[UA_sumRow]
        }
        return UA_total
    }

    if (UA_name = "sqrt" && UA_count = 1) {
        if (UA_arguments[1] < 0) {
            UA_parser.error := "#NUM!"
            return 0
        }
        return Sqrt(UA_arguments[1])
    }
    if (UA_name = "abs" && UA_count = 1)
        return Abs(UA_arguments[1])
    if (UA_name = "round" && (UA_count = 1 || UA_count = 2))
        return (UA_count = 2) ? Round(UA_arguments[1], UA_arguments[2]) : Round(UA_arguments[1])
    if ((UA_name = "min" || UA_name = "max") && UA_count >= 1) {
        UA_value := UA_arguments[1]
        Loop UA_count - 1 {
            UA_next := UA_arguments[A_Index + 1]
            if (UA_name = "min" && UA_next < UA_value)
                UA_value := UA_next
            else if (UA_name = "max" && UA_next > UA_value)
                UA_value := UA_next
        }
        return UA_value
    }

    UA_parser.error := "#NAME?"
    return 0
}

UA_AC_SkipSpaces(&UA_parser) {
    while (SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) = " " || SubStr(UA_parser.text, (UA_parser.pos)<1 ? (UA_parser.pos)-1 : (UA_parser.pos), 1) = "`t")
        UA_parser.pos++
}

UA_AC_FormatNumber(UA_value) {
    ; Keep calculation precision separate from display formatting.
    UA_text := Format("{:.12g}", UA_value + 0)
    UA_exponent := ""

    ; Preserve scientific notation while formatting its mantissa.
    if RegExMatch(UA_text, "i)^(.+?)(e[+-]?\d+)$", &UA_scientific) {
        UA_text := UA_scientific[1]
        UA_exponent := UA_scientific[2]
    }

    UA_sign := ""
    if (SubStr(UA_text, 1, 1) = "-" || SubStr(UA_text, 1, 1) = "+") {
        UA_sign := SubStr(UA_text, 1, 1)
        UA_text := SubStr(UA_text, 2)
    }

    UA_dotPos := InStr(UA_text, ".")
    if (UA_dotPos) {
        UA_integer := SubStr(UA_text, 1, UA_dotPos - 1)
        UA_fraction := SubStr(UA_text, (UA_dotPos)<1 ? (UA_dotPos)-1 : (UA_dotPos))
    } else {
        UA_integer := UA_text
        UA_fraction := ""
    }

    UA_grouped := ""
    while (StrLen(UA_integer) > 3) {
        UA_length := StrLen(UA_integer)
        UA_grouped := "," . SubStr(UA_integer, (UA_length - 2)<1 ? (UA_length - 2)-1 : (UA_length - 2), 3) . UA_grouped
        UA_integer := SubStr(UA_integer, 1, UA_length - 3)
    }

    return UA_sign . UA_integer . UA_grouped . UA_fraction . UA_exponent
}

UA_AC_ClearAllRows() {
    Global UA_AC_RowCount, UA_AC_ExprHwnds
    Loop UA_AC_RowCount {
        UA_exprHwnd := UA_AC_ExprHwnds[A_Index]
        GuiCtrlFromHwnd(UA_exprHwnd).Value := ""
    }
    UA_AC_Recalculate()
    GuiCtrlFromHwnd(UA_AC_ExprHwnds[1]).Focus()
}

UA_AC_CopyAllResults() {
    Global UA_AC_RowCount, UA_AC_Expressions, UA_AC_Results, UA_AC_Errors
    UA_text := ""

    Loop UA_AC_RowCount {
        UA_row := A_Index
        if (UA_AC_Expressions[UA_row] = "")
            continue
        UA_display := (UA_AC_Errors[UA_row] != "")
            ? UA_AC_Errors[UA_row]
            : UA_AC_FormatNumber(UA_AC_Results[UA_row])
        UA_text .= "A" . UA_row . ": " . UA_AC_Expressions[UA_row] . " = " . UA_display . "`r`n"
    }

    A_Clipboard := RTrim(UA_text, "`r`n")
    ToolTip("Calculator results copied.")
    SetTimer(UA_RemoveToolTip,1800)
}
;=======================================================================
; CALCULATOR LAUNCHER AND EVENT HANDLERS
;=======================================================================

UA_LaunchCalculator() {
    if !WinExist("ahk_exe calculator.exe") {
        Run("calculator://")
        ErrorLevel := !WinWait("Calculator", , 3)
    }
    WinActivate("Calculator")
}
UA_AC_InputChanged(A_GuiEvent:="", A_GuiControl:="", Info:="", *) {
    global
    SetTimer(UA_AC_DoRecalculate,-35)
return
}
UA_AC_DoRecalculate() {
    global
    UA_AC_Recalculate()
return
}
UA_AC_ClearAll(A_GuiEvent:="", A_GuiControl:="", Info:="", *) {
    global
    UA_AC_ClearAllRows()
return
}
UA_AC_CopyResults(A_GuiEvent:="", A_GuiControl:="", Info:="", *) {
    global
    UA_AC_CopyAllResults()
return
}
UA_AC_Close(A_GuiEvent:="", A_GuiControl:="", Info:="", *) {
global
AdvancedCalcGuiEscape()
}
AdvancedCalcGuiClose(*) {
global
AdvancedCalcGuiEscape()
}
AdvancedCalcGuiEscape(*) {
    global
    AdvancedCalc.Hide()
return
}
