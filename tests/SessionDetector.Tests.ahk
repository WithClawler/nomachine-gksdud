#Requires AutoHotkey v2.0
#Include ..\lib\SessionDetector.ahk
OnError(FailError)
FailError(error, *) {
    FileAppend("ERROR: " error.Message " at line " error.Line "`n", "*")
    ExitApp(1)
}
tests := 0
Assert(condition, label) {
    global tests
    if !condition {
        FileAppend("FAIL: " label "`n", "*")
        ExitApp(1)
    }
    tests += 1
}

path := "C:\Connections\내 Mac.nxs"
created := "20261016160535.000000+540"
session := "15300 16940 2026-10-16 16:05:37 588.918 ClientSession: Going to start session '" path "'.`n"
session .= "Session: Session started at Fri Oct 16 16:05:39 2026.`n"
mac := "NX> 106 NXSERVER-9.10.3 MS OS: macOS 27.0.1 HW: Mac mini`nNX> 884 Agent mode: macOS`n"
Assert(NxEvidence.SessionPath('nxplayer.exe --session "' path '"') = path, "quoted Unicode session path")
Assert(NxEvidence.SessionPath('nxplayer.exe "--session" "' path '"') = path, "quoted session option from NoMachine launcher")
Assert(NxEvidence.SessionPath('nxplayer.exe --session=C:\a.nxs') = "C:\a.nxs", "unquoted session path")
Assert(NxEvidence.SessionPath('nxplayer.exe') = "", "launcher has no session")
Assert(NxEvidence.Check(mac, session, 15300, created, path).ok, "current Mac allowed")
slashPath := StrReplace(path, "\", "/")
Assert(NxEvidence.Check(mac, session, 15300, created, slashPath).ok, "canonical and slash-style paths identify the same connection")
Assert(!NxEvidence.Check(StrReplace(mac, "macOS", "Windows"), session, 15300, created, path).ok, "Windows blocked")
Assert(!NxEvidence.Check(StrReplace(mac, "macOS", "Linux"), session, 15300, created, path).ok, "Linux blocked")
Assert(!NxEvidence.Check("", session, 15300, created, path).ok, "missing platform blocked")
Assert(!NxEvidence.Check("NX> 106 NXSERVER OS: macOS 27 HW: Mac`n", session, 15300, created, path).ok, "login without desktop agent blocked")
Assert(!NxEvidence.Check(mac "NX> 106 NXSERVER OS: macOS 27 HW: Mac`n", session, 15300, created, path).ok, "stale agent after new handshake blocked")
Assert(!NxEvidence.Check(mac, session, 15300, "20261017160535", path).ok, "reused PID with old logs blocked")
Assert(!NxEvidence.Check(mac, session, 15300, created, "C:\other.nxs").ok, "other connection path blocked")
Assert(!NxEvidence.Check(mac, session, 100, created, path).ok, "other process blocked")
; NoMachine reconnects hours later in the same process and log folder.
reconnected := session "Session: Session terminated at now.`n" StrReplace(session, "16:05:37", "22:40:51")
Assert(NxEvidence.Check(mac mac, reconnected, 15300, created, path, "20261016160535").ok, "reconnection in the same process allowed")
Assert(!NxEvidence.Check(mac mac, reconnected, 15300, "20261016224000.000000+540", path, "20261016160535").ok, "folder of an older process with the same PID blocked")
Assert(!NxEvidence.Check(mac, session, 15300, "20261017160535", path, "20261017160535").ok, "log older than the process blocked")
Assert(!NxEvidence.Check(mac, session "Session: Session terminated at now.`n", 15300, created, path).ok, "terminated session blocked")
Assert(!NxEvidence.Check(mac, session "Session: Session suspended at now.`n", 15300, created, path).ok, "suspended session blocked")
Assert(!NxEvidence.Check(StrReplace(mac, "Agent mode: macOS", "Agent mode: Windows"), session, 15300, created, path).ok, "Mac server with Windows agent rejected")
Assert(!NxEvidence.Check(mac, "Session: Session started at old time.`n15300 16940 2026-10-16 16:05:37 588.918 ClientSession: Going to start session '" path "'.`n", 15300, created, path).ok, "old active state before new session start rejected")
Assert(!NxEvidence.Check(mac, session "Session: Session disconnected at now.`n", 15300, created, path).ok, "disconnected session rejected")
Assert(!NxEvidence.Check(mac, session, 15300, "invalid", path).ok, "unreadable process creation time rejected")
beforeResume := NxEvidence.Check(mac, session, 15300, created, path)
afterResume := NxEvidence.Check(mac, session "Session: Session resumed at later time.`n", 15300, created, path)
Assert(afterResume.ok && beforeResume.generation != afterResume.generation, "same-folder resume changes evidence generation")
for title in ["내 Mac - NoMachine", "C:/Connections/내 Mac - NoMachine", "studio, macOS 27.2.1 - NoMachine"]
    Assert(NxEvidence.IsDesktopWindow(title, 0), "desktop title: " title)
Assert(!NxEvidence.IsDesktopWindow("Mac - NoMachine settings", 0), "settings title blocked")
Assert(!NxEvidence.IsDesktopWindow("NoMachine", 0), "launcher title blocked")
Assert(!NxEvidence.IsDesktopWindow("", 0), "unnamed panel blocked")
Assert(!NxEvidence.IsDesktopWindow("Mac - NoMachine", 123), "owned dialog blocked")
first := {hwnd: 123, pid: 45, token: "session-A"}
Assert(NxEvidence.SameTarget(first, {hwnd: 123, pid: 45, token: "session-A"}), "same target allowed")
Assert(!NxEvidence.SameTarget(first, {hwnd: 124, pid: 45, token: "session-A"}), "focus switch cancels queued send")
Assert(!NxEvidence.SameTarget(first, {hwnd: 123, pid: 45, token: "session-B"}), "reconnect cancels queued send")
Assert(!NxEvidence.SameTarget(first, false), "focus outside cancels queued send")
FileAppend("PASS " tests " routing/evidence checks`n", "*")
ExitApp(0)
