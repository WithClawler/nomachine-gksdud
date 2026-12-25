#Requires AutoHotkey v2.0
#SingleInstance Off
; Stands in for a NoMachine desktop window: run by a runtime copy named nxplayer.exe, it records the keys that reach it.
; Usage: nxplayer.exe FakePlayer.ahk --session <file.nxs>
keyLog := EnvGet("NMHB_FAKE_LOG")
player := Gui(, EnvGet("NMHB_FAKE_TITLE"))
player.Show("w400 h200")
for message in [0x100, 0x101, 0x104, 0x105]
    OnMessage(message, RecordKey)
other := Gui(, "Other window")
other.Show("w200 h100 NoActivate")
away := false
SetTimer(() => away || WinActive("ahk_id " player.Hwnd) || WinActivate("ahk_id " player.Hwnd), 100)
SetTimer(() => ExitApp(), -90000)
; Keys that arrive while a slow disk holds up the file would go unrecorded.
recorded := ""
SetTimer(WriteKeys, 50)

WriteKeys() {
    global recorded
    text := recorded, recorded := ""
    if text != ""
        FileAppend(text, keyLog)
}

RecordKey(wParam, lParam, message, hwnd) {
    global away, recorded
    if hwnd != player.Hwnd
        return
    ; Optionally take the focus after each shortcut, so the held key is released elsewhere.
    if EnvGet("NMHB_FAKE_AWAY") = "1" && wParam = 0x20 && message = 0x100 {
        SetTimer(() => (away := true, WinActivate("ahk_id " other.Hwnd)), -200)
        SetTimer(() => away := false, -600)
    }
    recorded .= A_TickCount " " (message & 1 ? "up" : "down") " " Format("{:02X}", wParam) "`n"
}
