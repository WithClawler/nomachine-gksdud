#Requires AutoHotkey v2.0
#SingleInstance Off
; Presses the Hangul key from another process, as a keyboard would. A long hold repeats after 0.5 s, every 33 ms.
; Right Alt on a 101-key layout (SC138) is released when let go. The 한/영 key of a Korean keyboard (SC072)
; reports down and up together, once per press or repeat.
; Usage: KeySender.ahk <count> <interval ms> <hold ms> [korean]
count := Integer(A_Args[1]), interval := Integer(A_Args[2]), hold := Integer(A_Args[3])
korean := A_Args.Length > 3 && A_Args[4] = "korean"
Loop count {
    started := A_TickCount
    Press()
    DllCall("Sleep", "uint", Min(hold, 500))
    while A_TickCount - started < hold {
        Press()
        DllCall("Sleep", "uint", 33)
    }
    if !korean
        Report(true)
    DllCall("Sleep", "uint", Max(1, interval - (A_TickCount - started)))
}

Press() {
    Report(false)
    if korean
        Report(true)
}

Report(up) => DllCall("keybd_event", "uchar", 0x15, "uchar", korean ? 0x72 : 0x38, "uint", (korean ? 0 : 1) | (up ? 2 : 0), "uptr", 0)
