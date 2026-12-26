#Requires AutoHotkey v1.1+
; ===== Smart Reminder Ticker Script =====
; Shows one general reminder every 15 minutes + time-based reminders at exact times

#Persistent
#SingleInstance Force

; --- Settings ---
remindersFile := "ahk-reminder.txt"
intervalMinutes := 15     ; interval in minutes
showDuration := 4         ; TrayTip duration (seconds)
autoCloseDelay := 5000    ; GUI auto-close (milliseconds)
timeReminderDuration := 300000  ; Time reminder stays for 5 minutes (300000 ms)
; -----------------

currentIndex := 1
guiOpen := false
hGui := 0
lastModTime := ""
shownTimeReminders := {}  ; Track which time reminders have been shown today
timeReminderGuiOpen := false
hTimeReminderGui := 0

; Load reminders at startup
GoSub, LoadReminders

; Timer for checking reminders
SetTimer, CheckReminders, % intervalMinutes * 60000

; Timer for checking time-based reminders every minute
SetTimer, CheckTimeReminders, 60000

; Monitor file changes
SetTimer, CheckFileChanges, 1000
return

; ==================== FUNCTIONS ====================

; --- Parse reminder line for date and time ---
ParseReminder(reminder) {
    original := reminder
    date := ""
    time := ""
    text := reminder
    
    ; Check for date-time patterns
    ; Pattern 1: YYYY-MM-DD HH:MM
    if (RegExMatch(reminder, "^(\d{4}-\d{1,2}-\d{1,2})\s+(\d{1,2}:\d{2})\s+(.*)", match)) {
        date := match1
        time := match2
        text := match3
    }
    ; Pattern 2: MM/DD/YYYY HH:MM
    else if (RegExMatch(reminder, "^(\d{1,2}/\d{1,2}/\d{4})\s+(\d{1,2}:\d{2})\s+(.*)", match)) {
        date := match1
        time := match2
        text := match3
    }
    ; Pattern 3: Time only (HH:MM) - assume today
    else if (RegExMatch(reminder, "^(\d{1,2}:\d{2})\s+(.*)", match)) {
        time := match1
        text := match2
        FormatTime, currentDate,, yyyy-MM-dd
        date := currentDate
    }
    ; Pattern 4: Date only
    else if (RegExMatch(reminder, "^(\d{4}-\d{1,2}-\d{1,2}|\d{1,2}/\d{1,2}/\d{4})\s+(.*)", match)) {
        date := match1
        text := match2
    }
    
    return [original, date, time, text]
}

; --- Normalize time to HH:MM format ---
NormalizeTime(timeStr) {
    if (RegExMatch(timeStr, "(\d{1,2}):(\d{2})", match)) {
        hour := match1
        min := match2
        
        ; Add leading zero to hour if needed
        if (StrLen(hour) = 1)
            hour := "0" . hour
        
        return hour . ":" . min
    }
    return timeStr
}

; --- Normalize date to yyyy-MM-dd format ---
NormalizeDate(dateStr) {
    ; YYYY-MM-DD format (already normalized, just pad)
    if (RegExMatch(dateStr, "(\d{4})-(\d{1,2})-(\d{1,2})", match)) {
        month := match2
        day := match3
        if (StrLen(month) = 1)
            month := "0" . month
        if (StrLen(day) = 1)
            day := "0" . day
        return match1 . "-" . month . "-" . day
    }
    ; MM/DD/YYYY format
    else if (RegExMatch(dateStr, "(\d{1,2})/(\d{1,2})/(\d{4})", match)) {
        month := match1
        day := match2
        if (StrLen(month) = 1)
            month := "0" . month
        if (StrLen(day) = 1)
            day := "0" . day
        return match3 . "-" . month . "-" . day
    }
    
    return dateStr
}

; --- Show time reminder in a custom GUI window ---
ShowTimeReminderGui(time, text) {
    global timeReminderGuiOpen, hTimeReminderGui, timeReminderDuration
    
    ; Close existing time reminder if open
    if (timeReminderGuiOpen) {
        Gui, TimeReminder:Destroy
    }
    
    ; Create GUI
    Gui, TimeReminder:New, +AlwaysOnTop +ToolWindow +HwndhTimeReminderGui
    Gui, TimeReminder:Color, 0x2C3E50
    Gui, TimeReminder:Margin, 20, 15
    
    ; Title
    Gui, TimeReminder:Font, s12 bold cWhite, Segoe UI
    Gui, TimeReminder:Add, Text, Center w400, ⏰ TIME REMINDER
    
    ; Time
    Gui, TimeReminder:Font, s16 bold cYellow, Segoe UI
    Gui, TimeReminder:Add, Text, Center w400 y+10, %time%
    
    ; Message
    Gui, TimeReminder:Font, s11 norm cWhite, Segoe UI
    Gui, TimeReminder:Add, Text, Center w400 y+15, %text%
    
    ; Dismiss button
    Gui, TimeReminder:Font, s10 bold cWhite, Segoe UI
    Gui, TimeReminder:Add, Button, Center w120 x140 y+20 gDismissTimeReminder, Dismiss
    
    ; Auto-dismiss info
    Gui, TimeReminder:Font, s8 norm c0xBDC3C7, Segoe UI
    Gui, TimeReminder:Add, Text, Center w400 y+10, (Auto-dismiss in 5 minutes)
    
    ; Show GUI at top-right of screen
    SysGet, MonitorWorkArea, MonitorWorkArea
    guiX := MonitorWorkAreaRight - 460
    guiY := MonitorWorkAreaTop + 50

    Gui, TimeReminder:Show, Center AutoSize, Time Reminder

    ;Gui, TimeReminder:Show, x%guiX% y%guiY% AutoSize, Time Reminder
    
    timeReminderGuiOpen := true
    
    ; Play alert sound
    SoundBeep, 750, 300
    Sleep, 100
    SoundBeep, 750, 300
    
    ; Set auto-dismiss timer (5 minutes)
    SetTimer, AutoDismissTimeReminder, -%timeReminderDuration%
}

; ==================== LABELS/HOTKEYS ====================

; --- Load reminders from file ---
LoadReminders:
    global reminders, remindersFile
    
    reminders := []
    
    ; Create file if it doesn't exist with some default reminders
    IfNotExist, %remindersFile%
    {
        FileAppend,
        (
; Add your reminders below (one per line)
; Format examples:
; Drink water
; Stretch your body
; 14:30 Meeting at 2:30 PM
; 09:00 Morning standup
; 2024-12-25 10:00 Christmas Party
        ), %remindersFile%
    }
    
    ; Read reminders from file
    FileRead, content, %remindersFile%
    if (ErrorLevel) {
        MsgBox, Could not read reminders file: %remindersFile%
        return
    }
    
    ; Parse reminders
    reminders := []
    Loop, Parse, content, `n, `r
    {
        reminder := Trim(A_LoopField)
        if (reminder != "" && SubStr(reminder, 1, 1) != ";") {
            reminders.Insert(reminder)
        }
    }
    
    ; If no valid reminders, add a default one
    if (reminders.MaxIndex() = "") {
        reminders.Insert("Add your reminders to " . remindersFile)
    }
return

; --- Check time-based reminders (runs every minute) ---
CheckTimeReminders:
    global reminders, shownTimeReminders
    
    ; Get current date and time
    FormatTime, currentDate,, yyyy-MM-dd
    FormatTime, currentTime,, HH:mm
    
    ; Reset shown reminders at midnight
    FormatTime, currentHourMin,, HHmm
    if (currentHourMin = "0000") {
        shownTimeReminders := {}
    }
    
    for index, reminder in reminders {
        parsed := ParseReminder(reminder)
        date := parsed[2]
        time := parsed[3]
        text := parsed[4]
        
        ; Skip if no time specified (it's a general reminder)
        if (time = "")
            continue
        
        ; Normalize the time format to HH:MM
        normalizedTime := NormalizeTime(time)
        
        ; Check if this is a time-based reminder for today
        reminderDate := ""
        if (date != "") {
            reminderDate := NormalizeDate(date)
        } else {
            reminderDate := currentDate
        }
        
        ; Check if the date and time match exactly
        if (reminderDate = currentDate && normalizedTime = currentTime) {
            ; Create unique key for this reminder
            reminderKey := currentDate . "_" . normalizedTime . "_" . text
            
            ; Check if we've already shown this reminder today
            if (!shownTimeReminders.HasKey(reminderKey)) {
                ; Show the reminder in GUI
                ShowTimeReminderGui(time, text)
                
                ; Mark as shown
                shownTimeReminders[reminderKey] := true
                
                ; Only show one time reminder at a time
                break
            }
        }
    }
return

; --- Check general reminders (runs every 15 minutes) ---
CheckReminders:
    global currentIndex, reminders, showDuration
    
    ; Get only general reminders (no time specified)
    generalReminders := []
    
    for index, reminder in reminders {
        parsed := ParseReminder(reminder)
        time := parsed[3]
        text := parsed[4]
        
        ; If no time specified, it's a general reminder
        if (time = "") {
            generalReminders.Insert(text)
        }
    }
    
    ; Show one general reminder
    if (generalReminders.MaxIndex() != "") {
        if (currentIndex > generalReminders.MaxIndex())
            currentIndex := 1
        
        text := generalReminders[currentIndex]
        
        TrayTip, Reminder, %text%, %showDuration%, 1
        
        ; Move to next general reminder for next cycle
        currentIndex++
        if (currentIndex > generalReminders.MaxIndex())
            currentIndex := 1
    }
return

DismissTimeReminder:
    Gosub, CloseTimeReminderGui
return

AutoDismissTimeReminder:
    Gosub, CloseTimeReminderGui
return

CloseTimeReminderGui:
    global timeReminderGuiOpen, hTimeReminderGui
    
    if (timeReminderGuiOpen) {
        Gui, TimeReminder:Destroy
        timeReminderGuiOpen := false
        hTimeReminderGui := 0
        SetTimer, AutoDismissTimeReminder, Off
    }
return

TimeReminderGuiEscape:
TimeReminderGuiClose:
    Gosub, CloseTimeReminderGui
return

; --- Manual reminder window (toggle) ---
#+XButton2::   ; Win + Shift + XButton2
    ; Reload reminders from file
    GoSub, LoadReminders
    
    if (guiOpen) {
        Gosub, CloseGui
        return
    }
    
    Gui, Reminder:New, +AlwaysOnTop +ToolWindow -Caption +Border +HwndhGui
    Gui, Reminder:Margin, 10, 10
    Gui, Reminder:Font, s10, Segoe UI
    
    ; Get current reminders
    generalReminders := []
    timeReminders := []
    
    for index, reminder in reminders {
        parsed := ParseReminder(reminder)
        date := parsed[2]
        time := parsed[3]
        text := parsed[4]
        
        if (time = "") {
            generalReminders.Insert(text)
        } else {
            timeReminders.Insert([date, time, text])
        }
    }
    
    text := "Current Reminders:`n`n"
    
    ; Show general reminders
    if (generalReminders.MaxIndex() != "") {
        text .= "General (every " . intervalMinutes . " min):`n"
        for index, reminderText in generalReminders {
            line := "--> " . reminderText . "`n"
            text .= line
        }
        text .= "`n"
    }
    
    ; Show time-based reminders
    if (timeReminders.MaxIndex() != "") {
        text .= "Time-based:`n"
        for index, reminderArray in timeReminders {
            date := reminderArray[1]
            time := reminderArray[2]
            textVal := reminderArray[3]
            
            if (date = "") {
                FormatTime, date,, yyyy-MM-dd
                line := "--> " . time . " (today) - " . textVal . "`n"
            } else {
                line := "--> " . date . " " . time . " - " . textVal . "`n"
            }
            text .= line
        }
    }
    
    text .= "`nFile: " . remindersFile
    FormatTime, currentTime,, HH:mm
    text .= "`nCurrent time: " . currentTime
    
    Gui, Reminder:Add, Text,, %text%
    Gui, Reminder:Show, AutoSize Center, Reminders
    
    guiOpen := true
    
    ; Start monitoring timers
    SetTimer, CheckClickOutside, 50
    SetTimer, AutoClose, -%autoCloseDelay%
return

; --- Check if clicked outside window ---
CheckClickOutside:
    if (!guiOpen)
        return
    
    ; Get mouse position and check if clicked
    if (GetKeyState("LButton", "P")) {
        MouseGetPos, , , winUnderMouse
        if (winUnderMouse != hGui && winUnderMouse != 0) {
            Sleep, 50
            Gosub, CloseGui
        }
    }
return

AutoClose:
    Gosub, CloseGui
return

CloseGui:
    if (guiOpen) {
        Gui, Reminder:Destroy
        guiOpen := false
        hGui := 0
        SetTimer, CheckClickOutside, Off
        SetTimer, AutoClose, Off
    }
return

; Close on Escape key when GUI is open
~Esc::
    if (guiOpen)
        Gosub, CloseGui
return

GuiEscape:
GuiClose:
    Gosub, CloseGui
return

CheckFileChanges:
    global lastModTime, remindersFile
    
    if (lastModTime = "") {
        FileGetTime, lastModTime, %remindersFile%
        return
    }
    
    FileGetTime, currentModTime, %remindersFile%
    if (currentModTime != lastModTime) {
        lastModTime := currentModTime
        GoSub, LoadReminders
    }
return

ExitScript:
    ExitApp
return