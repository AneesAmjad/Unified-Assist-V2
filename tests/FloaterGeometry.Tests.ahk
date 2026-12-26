#Requires AutoHotkey v2.0
#Include ..\Modules\floaterLayout.ahk
global UA_Floater_Config := Map()

try {
    CheckDashboard()
    FileAppend("Dashboard placement checks passed.`n", "*")
    ExitApp(0)
} catch as failure {
    FileAppend(failure.Message "`n", "**")
    ExitApp(1)
}

CheckDashboard() {
    work := Map("left", 0, "top", 0, "right", 1024, "bottom", 536)
    for coordinates in [[770, 296], [902, 336], [440, 116]] {
        for scale in [1, 1.25, 1.5, 2] {
            x := coordinates[1], y := coordinates[2]
            duck := Map("left", x, "top", y, "right", x + 96, "bottom", y + 95)
            place := UA_FL_DashboardLayout(duck, work, 336, 6, scale)
            if place["x"] < work["left"] || place["x"] + Round(336 * scale) > work["right"]
                throw Error("Dashboard exceeds work area horizontally at " x "," y " scale " scale)
            if place["y"] < work["top"] || place["y"] + Round(place["height"] * scale) > work["bottom"]
                throw Error("Dashboard exceeds work area vertically at " x "," y " scale " scale)
            lastActionBottom := 164 + 5 * place["rowPitch"] + place["rowPitch"] - 5
            if lastActionBottom > place["height"] + place["scrollMax"]
                throw Error("Last action is unreachable at " x "," y " scale " scale)
            if scale <= 1.5 && place["scrollMax"]
                throw Error("Dashboard should fit without scrolling at " x "," y " scale " scale)
        }
    }
}

; The geometry tests do not install display hooks or create surface windows.
UA_Floater_Reposition() => 0
UA_FS_RepositionAll() => 0
UA_HD_Reposition() => 0
UA_FB_Reflow(*) => 0
UA_WD_RequestFollow() => 0
