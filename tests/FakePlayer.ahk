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
SetTimer(() => WinActive("ahk_id " player.Hwnd) || WinActivate("ahk_id " player.Hwnd), 200)
SetTimer(() => ExitApp(), -90000)

RecordKey(wParam, lParam, message, *) {
    static start := A_TickCount
    FileAppend(A_TickCount " " (message & 1 ? "up" : "down") " " Format("{:02X}", wParam) "`n", keyLog)
}
