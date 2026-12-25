#Requires AutoHotkey v2.0
#Include ..\lib\SingleInstance.ahk
#Include ..\lib\SessionDetector.ahk
#Include ..\lib\BridgeApp.ahk
OnError(FailError)
FailError(error, *) {
    FileAppend("ERROR: " error.Message " at line " error.Line "`n", "*")
    ExitApp(1)
}
checks := 0
Assert(condition, label) {
    global checks
    if !condition
        throw Error("FAIL: " label)
    checks += 1
}

; Fake only the external target and output. The real latch/timer/recheck runs.
class TargetStub {
    __New() {
        this.target := {hwnd: 123, pid: 456, token: "test-mac-session"}
    }
    Current() => this.target
    MacWindows() => []
    StillCurrent(origin) => NxEvidence.SameTarget(origin, this.target)
}
class ObservedBridge extends HangulBridge {
    ; Tests call the handlers directly, so no window message carries the time.
    clock := 0
    EventTime() => this.clock ? this.clock : A_TickCount
    Report(times*) {
        for at in times
            this.clock := at, this.KeyDown()
        Critical("Off") ; a real report has a thread of its own; this one must let timers run
    }
    Release(at) => (this.clock := at, this.KeyUp())
    ; A press exactly one repeat pause after the last: it waits to see whether the key is held.
    Undecided() {
        this.armed := true, this.lifts := false
        this.lastDown := A_TickCount - this.repeatDelay
        this.Report(A_TickCount)
    }
    EmitSwitch(keys) {
        this.sent.Push({keys: keys, tick: A_TickCount})
    }
}

root := A_Temp "\nmhb-lifecycle-" DllCall("GetCurrentProcessId")
DirCreate(root)
try {
    bridge := ObservedBridge(root)
    bridge.sent := [], bridge.repeatDelay := 500
    bridge.detector := TargetStub()
    bridge.RememberKey("vkF2sc070")
    Assert(IniRead(root "\settings.ini", "Mapping", "Key") = "vkF2sc070", "non-VK15 measurement persists immediately")
    bridge.RegisterKey("")
    reloaded := HangulBridge(root)
    Assert(reloaded.key = "vkF2sc070", "different measured keyboard restores")
    bridge.RememberKey("vk15sc138")
    bridge.RegisterKey("")
    Assert(HangulBridge(root).key = "vk15sc138", "recapture replaces saved key")
    bridge.KeyDown()
    Assert(bridge.sent.Length = 1, "a press is sent at once")
    Assert(bridge.sent[1].keys = "^{Space}", "verified Control+Space output")
    Loop 20
        bridge.KeyDown()
    Sleep(100)
    bridge.KeyUp()
    Sleep(120)
    Assert(bridge.sent.Length = 1, "repeats and the release do not send")
    now := A_TickCount
    Loop 3
        bridge.Report(now + A_Index * 200), bridge.Release(now + A_Index * 200 + 60)
    Assert(bridge.sent.Length = 4, "presses queued behind a slow check each send once")

    bridge.sent := []
    bridge.Undecided()
    Assert(bridge.sent.Length = 0, "a press that could be a repeat waits")
    Sleep(130)
    Assert(bridge.sent.Length = 1, "and is sent when no repeat follows")
    bridge.Undecided(), bridge.detector.target := false
    Sleep(130)
    Assert(bridge.sent.Length = 1, "focus loss cancels a waiting press")
    bridge.Report(A_TickCount + 700)
    Assert(!bridge.armed && bridge.sent.Length = 1, "unknown target remains native")
    bridge.detector := TargetStub()
    bridge.Undecided(), bridge.detector.target := {hwnd: 123, pid: 456, token: "reconnected-session"}
    Sleep(130)
    Assert(bridge.sent.Length = 1, "reconnection cancels a waiting press")
    bridge.Undecided(), bridge.enabled := false
    Sleep(130)
    Assert(bridge.sent.Length = 1, "pause cancels a waiting press")
    bridge.armed := false, bridge.Report(A_TickCount + 700)
    Assert(!bridge.armed, "paused bridge does not arm")
    bridge.enabled := true

    ; The 한/영 key of a Korean keyboard: presses only, and repeats if it is held.
    bridge.sent := [], bridge.repeatDelay := 250, bridge.lastDown := 0, bridge.lifts := false
    now := A_TickCount
    bridge.Report(now, now + 700, now + 1000, now + 1150)
    Assert(bridge.sent.Length = 4, "presses without a release each switch at once")
    bridge.Report(now + 1402, now + 1435, now + 1468, now + 1501)
    Sleep(130)
    Assert(bridge.sent.Length = 4, "repeats while held never switch back")
    bridge.Release(now + 70000), bridge.Report(now + 70700, now + 71400)
    Assert(bridge.sent.Length = 6, "a stray release does not turn presses into repeats")
    for at in [72100, 72352, 72385, 72418]
        bridge.Report(now + at), bridge.Release(now + at)
    Sleep(130)
    Assert(bridge.sent.Length = 7, "a release added to every report ends no hold")

    ; Right Alt on a 101-key layout: a release when the finger lifts.
    bridge.Report(now + 73000), bridge.Release(now + 73080)
    bridge.Report(now + 74000, now + 74250, now + 74283, now + 74400), bridge.Release(now + 74405)
    Sleep(130)
    Assert(bridge.sent.Length = 9, "a late repeat of a key that lifts does not switch back")
    bridge.Report(now + 74600)
    Assert(bridge.sent.Length = 10, "the next press after a hold switches")
    bridge.Report(now + 75800)
    Assert(bridge.sent.Length = 11, "a lost release does not block the next press")
    bridge.clock := 0, bridge.lastDown := 0, bridge.armed := false
    bridge.sent := [bridge.sent[1], bridge.sent[2]]

    bridge.output := "Control+Option+Space"
    bridge.KeyDown()
    Sleep(100)
    Assert(bridge.sent.Length = 3 && bridge.sent[3].keys = "^!{vkE8sc039}", "optional output routes correctly in unit test")
    bridge.KeyUp()

    mutexName := BridgeInstance.Name "-test-" DllCall("GetCurrentProcessId")
    first := BridgeInstance(mutexName)
    second := BridgeInstance(mutexName)
    Assert(first.acquired && !second.acquired, "single instance name rejects duplicate")
    second := false
    first := false
    next := BridgeInstance(mutexName)
    Assert(next.acquired, "exit releases singleton")
    next := false

    link := root "\startup.lnk"
    scriptA := root "\portable\NoMachineHangulBridge.ahk"
    scriptB := root "\installed\NoMachineHangulBridge.ahk"
    BridgeStartup.Repair(link, scriptA)
    Assert(!FileExist(link), "repair never opts in")
    BridgeStartup.Set(true, link, scriptA)
    Assert(BridgeStartup.Read(link).script = scriptA, "explicit opt-in creates link")
    BridgeStartup.Repair(link, scriptB)
    Assert(BridgeStartup.Read(link).script = scriptB, "upgrade repairs existing link")
    BridgeStartup.RemoveOwned(link, scriptA)
    Assert(!!FileExist(link), "old copy cannot remove newer copy's startup")
    BridgeStartup.RemoveOwned(link, scriptB)
    Assert(!FileExist(link), "uninstall removes its own link")
    FileCreateShortcut(A_AhkPath, link, , "another-script.ahk", "Unrelated AHK")
    BridgeStartup.Repair(link, scriptB)
    Assert(!BridgeStartup.Read(link), "unrelated link is not adopted")
    BridgeStartup.Set(false, link)
    Assert(!!FileExist(link), "unrelated startup link is preserved")
} finally {
    DirDelete(root, true)
}
FileAppend("PASS " checks " lifecycle/routing checks`n", "*")
ExitApp(0)
