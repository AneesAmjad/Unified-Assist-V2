#Requires AutoHotkey v2.0
#SingleInstance Force

; Keep the existing export destination and Report.txt placeholder.
destFolder := "D:\Incoming\Desktop Scratch\Exports Previews"
nameInput := InputBox("Enter the name for the RAR file:", "Create RAR File")
if nameInput.Result != "OK"
    ExitApp()

fileName := Trim(nameInput.Value)
fileName := RegExReplace(fileName, "i)\.rar$")
if fileName = ""
    ExitApp()
if RegExMatch(fileName, '[<>:"/\\|?*\x00-\x1F]|[. ]$')
    || RegExMatch(fileName, "i)^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)") {
    MsgBox("Enter a valid Windows file name.", "Create RAR File", "Icon!")
    ExitApp()
}

rarPath := destFolder "\" fileName ".rar"
if FileExist(rarPath) || DirExist(rarPath) {
    MsgBox("An item with that name already exists. Choose another name.", "Create RAR File", "Icon!")
    ExitApp()
}

winrarPath := ""
for candidate in [A_ProgramFiles "\WinRAR\WinRAR.exe",
    EnvGet("ProgramFiles(x86)") "\WinRAR\WinRAR.exe",
    "C:\Program Files\WinRAR\WinRAR.exe"] {
    if FileExist(candidate) {
        winrarPath := candidate
        break
    }
}
if winrarPath = "" {
    MsgBox("WinRAR was not found. Install WinRAR and try again.", "Create RAR File", "Icon!")
    ExitApp()
}

tempFolder := "", created := false
try {
    DirCreate(destFolder)
    ; Stage on the destination drive in an isolated folder. Do not update
    ; an existing archive or leave a partial final archive on failure.
    tempFolder := destFolder "\.ua-rar-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(100000, 999999)
    DirCreate(tempFolder)
    dummyFile := tempFolder "\Report.txt"
    stagedRar := tempFolder "\Report.rar"
    dummyHandle := FileOpen(dummyFile, "w")
    dummyHandle.Close()

    command := '"' winrarPath '" a -ep1 -ibck -inul "' stagedRar '" "' dummyFile '"'
    exitCode := RunWait(command, tempFolder, "Hide")
    if exitCode != 0 || !FileExist(stagedRar)
        throw Error("WinRAR could not create the archive (exit code " exitCode ").")

    FileMove(stagedRar, rarPath, false)
    created := true
} catch as err {
    MsgBox(err.Message, "Create RAR File", "Icon!")
} finally {
    if tempFolder != "" && DirExist(tempFolder)
        try DirDelete(tempFolder, true)
}

if !created
    ExitApp()
try Run('"' rarPath '"')
catch
    MsgBox("Archive created successfully, but Windows could not open it.", "Create RAR File", "Icon!")
