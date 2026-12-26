; ===== Reminder Ticker Script (Toggle + Auto-Close) =====
; Shows reminders automatically and with manual popup

#Persistent
#SingleInstance Force

; --- Settings ---
reminders := ["Drink water", "Stretch your body", "Save your energy from arguments","Check posture", "Focus on task", "Don't Waste your energy"]
intervalMinutes := 15     ; interval in minutes
showDuration := 4         ; TrayTip duration (seconds)
autoCloseDelay := 5000    ; GUI auto-close (milliseconds)
; -----------------

currentIndex := 1
guiOpen := false
hGui := 0

; Timer setup
SetTimer, ShowReminder, % intervalMinutes * 60000
return

; --- Periodic TrayTip reminder ---
ShowReminder:
    reminder := reminders[currentIndex]
    TrayTip, Reminder, %reminder%, %showDuration%, 1
    currentIndex++
    if (currentIndex > reminders.Length())
        currentIndex := 1
return

; --- Manual reminder window (toggle) ---
#+XButton2::   ; Win + Shift + XButton2
    if (guiOpen) {
        Gosub, CloseGui
        return
    }
    
    Gui, Reminder:New, +AlwaysOnTop +ToolWindow -Caption +Border +HwndhGui
    Gui, Reminder:Margin, 10, 10
    Gui, Reminder:Font, s10, Segoe UI
    
    text := ""
    for index, reminder in reminders
        text .= "-  " reminder "`n"
    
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

ExitScript:
    ExitApp
return