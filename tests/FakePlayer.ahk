#Requires AutoHotkey v2.0
#SingleInstance Off
; Stands in for a NoMachine desktop window: run by a runtime copy named nxplayer.exe, it records the keys that reach it.
; Usage: nxplayer.exe FakePlayer.ahk --session <file.nxs>
SplitPath(A_Args[2], , , , &stem)
keyLog := EnvGet("NMHB_FAKE_LOG")
player := Gui(, stem " - NoMachine")
player.Show("w400 h200")
for message in [0x100, 0x101, 0x104, 0x105]
    OnMessage(message, RecordKey)
other := Gui(, "Other window")
other.Show("w200 h100 NoActivate")
away := false
SetTimer(() => away || WinActive("ahk_id " player.Hwnd) || WinActivate("ahk_id " player.Hwnd), 100)
SetTimer(() => ExitApp(), -90000)

RecordKey(wParam, lParam, message, hwnd) {
    global away
    if hwnd != player.Hwnd
        return
    ; Optionally take the focus after each shortcut, so the held key is released elsewhere.
    if EnvGet("NMHB_FAKE_AWAY") = "1" && wParam = 0x20 && message = 0x100 {
        SetTimer(() => (away := true, WinActivate("ahk_id " other.Hwnd)), -200)
        SetTimer(() => away := false, -600)
    }
    FileAppend(A_TickCount " " (message & 1 ? "up" : "down") " " Format("{:02X}", wParam) "`n", keyLog)
}
