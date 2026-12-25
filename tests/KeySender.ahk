#Requires AutoHotkey v2.0
#SingleInstance Off
; Presses the Korean keyboard's Hangul key (VK15 SC138) from another process, as a keyboard would.
; A long hold repeats the key-down after 0.5 s, every 33 ms, as Windows does.
; Usage: KeySender.ahk <count> <interval ms> <hold ms>
count := Integer(A_Args[1]), interval := Integer(A_Args[2]), hold := Integer(A_Args[3])
Loop count {
    started := A_TickCount
    DllCall("keybd_event", "uchar", 0x15, "uchar", 0x38, "uint", 1, "uptr", 0)
    DllCall("Sleep", "uint", Min(hold, 500))
    while A_TickCount - started < hold {
        DllCall("keybd_event", "uchar", 0x15, "uchar", 0x38, "uint", 1, "uptr", 0)
        DllCall("Sleep", "uint", 33)
    }
    DllCall("keybd_event", "uchar", 0x15, "uchar", 0x38, "uint", 3, "uptr", 0)
    DllCall("Sleep", "uint", Max(1, interval - (A_TickCount - started)))
}
