#Requires AutoHotkey v2.0
#SingleInstance Off
; Presses the Hangul key from another process, as a keyboard would. A long hold repeats after 0.5 s, every 33 ms.
; Right Alt on a 101-key layout (SC138) is released when let go. The 한/영 key of a Korean keyboard (SC072)
; reports down and up together, once per press or repeat.
; With "chords", each press is Ctrl+C followed by Win+C instead.
; Usage: KeySender.ahk <count> <interval ms> <hold ms> [korean|chords]
count := Integer(A_Args[1]), interval := Integer(A_Args[2]), hold := Integer(A_Args[3])
korean := A_Args.Length > 3 && A_Args[4] = "korean"
if A_Args.Length > 3 && A_Args[4] = "chords" {
    Loop count
        Chord(0xA2, 0x1D, 0), Chord(0x5B, 0x5B, 1)
    ExitApp()
}
Loop count {
    started := A_TickCount
    Press()
    DllCall("Sleep", "uint", Min(hold, 500))
    while hold > 500 && A_TickCount - started < hold {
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

Chord(vk, sc, extended) {
    for event in [[vk, sc, extended], [0x43, 0x2E, 0], [0x43, 0x2E, 2], [vk, sc, extended | 2]] {
        DllCall("keybd_event", "uchar", event[1], "uchar", event[2], "uint", event[3], "uptr", 0)
        DllCall("Sleep", "uint", 40)
    }
    DllCall("Sleep", "uint", 100)
}

Report(up) => DllCall("keybd_event", "uchar", 0x15, "uchar", korean ? 0x72 : 0x38, "uint", (korean ? 0 : 1) | (up ? 2 : 0), "uptr", 0)
