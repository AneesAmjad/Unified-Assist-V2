#Requires AutoHotkey v2.0
#Warn
#Include ..\Unified-Inbox-Viewer.ahk

try {
    RunInboxChecks()
    FileAppend("Inbox native control regression checks passed.`n", "*")
    ExitApp(0)
} catch as failure {
    FileAppend(failure.Message " (line " failure.Line ")`n", "**")
    ExitApp(1)
}

RunInboxChecks() {
    global IV_Entries
    IV_Show()
    SetTimer(IV_InitialLoad, 0)
    IV_Entries := []
    Loop 8
        IV_Entries.Push({source: "Fixture", when: "2026-01-01", title: "Testing " A_Index,
            preview: "Testing", content: "Testing", tags: A_Index <= 3 ? "Sticky Note" : "Capture"})
    IV_RefreshCards()

    originalWindow := IV_MainGui.Hwnd
    originalEdit := IV_SearchControl.Hwnd
    originalCard := IV_Cards[1].Hwnd
    IV_MainGui.GetPos(&startX, &startY, &startW, &startH)
    IV_SearchControl.Focus()
    Loop Parse "testing" {
        SendMessage(0x0102, Ord(A_LoopField), 1, , "ahk_id " originalEdit)
        Sleep(A_Index = 2 ? 200 : 10)
    }
    Check(IV_SearchControl.Value = "testing", "Typing across refreshes should preserve the full query")
    Check(IV_MainGui.FocusedCtrl.Hwnd = originalEdit, "Search should retain focus")
    SendMessage(0xB1, 1, 4, , "ahk_id " originalEdit)
    IV_RefreshCards()
    Check(SendMessage(0xB0, 0, 0, , "ahk_id " originalEdit) = 0x40001, "Refresh should retain the selection")

    IV_SetTag("Sticky Note")
    Check(IV_FilteredEntries.Length = 3 && !IV_Pager[2].Visible, "Sticky Note filter")
    IV_SetTag("All")
    IV_NextPage()
    Check(IV_Page = 2 && IV_CardEntries[1] = 7 && IV_CardEntries.Length = 2, "Page 2 card bindings")
    Check(!IV_Cards[3].Visible && IV_Pager[2].Text = "Page 2 of 2", "Page 2 controls")
    IV_MainGui.GetPos(&x, &y, &w, &h)
    Check(IV_MainGui.Hwnd = originalWindow && IV_Cards[1].Hwnd = originalCard, "Window and cards should be reused")
    Check(x = startX && y = startY && w = startW && h = startH, "Filters and paging should preserve geometry")
}

Check(condition, message) {
    if !condition
        throw Error(message)
}
