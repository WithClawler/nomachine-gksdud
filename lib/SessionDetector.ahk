#Requires AutoHotkey v2.0

; NoMachine's logs are an observed compatibility interface, not a public API.
; A cached .nxs platform or a hostname is never sufficient to enable remapping.
class NxEvidence {
    static LastMatch(text, pattern) {
        result := 0, offset := 1
        while RegExMatch(text, pattern, &found, offset) {
            result := found
            offset := found.Pos + Max(found.Len, 1)
        }
        return result
    }

    static SessionPath(commandLine) {
        if !RegExMatch(commandLine, 'i)(?:^|\s)(?:"--session"|--session)(?:\s+|=)(?:"([^"]+)"|([^\s]+))', &found)
            return ""
        return found[1] != "" ? found[1] : found[2]
    }

    static IsMac(platform) {
        return !!RegExMatch(Trim(platform), "i)^(?:macOS|Mac OS X|Darwin)(?:\s|$)")
    }

    static IsDesktopWindow(title, owner) {
        ; The process is already proven to be one live Mac session, and its title
        ; can be the file name, its full path or "<server>, <OS version>". Only
        ; tell the desktop apart from dialogs, settings and unnamed panels.
        return owner = 0 && !!RegExMatch(title, "^.+ - NoMachine$")
    }

    static Check(connectionText, sessionText, pid, created, sessionPath, folderCreated := "") {
        result := {ok: false, reason: "unrecognized-log", platform: "Unknown"}
        ; Tie this folder to the CURRENT process, including its creation time.
        pattern := "m)^" pid "\s+\d+\s+(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})[^\r\n]*ClientSession: Going to start session '([^']+)'\."
        start := this.LastMatch(sessionText, pattern)
        if !start || !RegExMatch(created, "^\d{14}") {
            result.reason := "process-not-linked"
            return result
        }
        logStamp := RegExReplace(start[1], "\D")
        try {
            processStamp := SubStr(created, 1, 14)
            age := DateDiff(logStamp, processStamp, "Seconds")
            ; Reconnecting starts a new session hours later in the same process and
            ; folder. The folder is made when the process starts, so it is the proof
            ; that this log does not belong to an older process with the same PID.
            if age > 15 && folderCreated != ""
                age := DateDiff(folderCreated, processStamp, "Seconds")
        } catch {
            result.reason := "invalid-process-time"
            return result
        }
        if Abs(age) > 15 || StrLower(StrReplace(start[2], "/", "\")) != StrLower(StrReplace(sessionPath, "/", "\")) {
            result.reason := "stale-or-other-process"
            return result
        }
        state := this.LastMatch(sessionText, "im)^Session:\s+Session\s+(started|resumed|terminated|closed|suspended|suspending|resuming|failed|disconnected)\b")
        if !state || state.Pos < start.Pos || !RegExMatch(state[1], "i)^(started|resumed)$") {
            result.reason := "desktop-not-running"
            return result
        }
        banner := this.LastMatch(connectionText, "im)^NX>\s+106\s+[^\r\n]*?\bOS:\s*(.+?)(?:\s+HW:|\r?$)")
        agent := this.LastMatch(connectionText, "im)^NX>\s+884\s+Agent mode:\s*([^\r\n]+)")
        if !banner || !agent || agent.Pos < banner.Pos {
            result.reason := "platform-not-confirmed"
            return result
        }
        result.platform := Trim(banner[1])
        if !this.IsMac(result.platform) || !this.IsMac(agent[1]) {
            result.reason := "non-mac-desktop"
            return result
        }
        result.ok := true
        result.reason := "live-mac-evidence"
        ; Offsets distinguish a resume/reconnect appended to the same log folder.
        ; The value stays in memory and is never written to diagnostics.
        result.generation := start.Pos "|" state.Pos "|" banner.Pos "|" agent.Pos
        return result
    }

    static SameTarget(first, second) {
        return first && second && first.hwnd = second.hwnd
            && first.pid = second.pid && first.token = second.token
    }
}

class NxDetector {
    __New(logRoot) {
        this.logRoot := RTrim(logRoot, "\/")
        this.records := Map()
        this.updatedAt := 0
        this.error := ""
        this.processes := Map()
        this.wmi := ComObjGet("winmgmts:")
    }

    static PlayerPids() {
        pids := Map()
        hidden := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        for name in ["nxplayer.bin", "nxplayer.exe"] {
            for hwnd in WinGetList("ahk_exe " name)
                try pids[WinGetPID("ahk_id " hwnd)] := true
        }
        DetectHiddenWindows(hidden)
        return pids
    }

    static StartStamp(pid) {
        handle := DllCall("OpenProcess", "uint", 0x1000, "int", false, "uint", pid, "ptr")
        if !handle
            return 0
        started := 0, unused := Buffer(24)
        ok := DllCall("GetProcessTimes", "ptr", handle, "int64*", &started,
            "ptr", unused, "ptr", unused.Ptr + 8, "ptr", unused.Ptr + 16)
        DllCall("CloseHandle", "ptr", handle)
        return ok ? started : 0
    }

    ProcessInfo(pid) {
        ; WMI can take seconds on a busy PC, and a process never changes its
        ; command line. Ask once per process; the start time catches a reused PID.
        stamp := NxDetector.StartStamp(pid)
        if stamp && this.processes.Has(pid) && this.processes[pid].stamp = stamp
            return this.processes[pid]
        for process in this.wmi.ExecQuery("SELECT CommandLine,CreationDate FROM Win32_Process WHERE ProcessId=" pid)
            return this.processes[pid] := {stamp: stamp, path: NxEvidence.SessionPath(process.CommandLine ""),
                created: process.CreationDate ""}
        return false
    }

    static ReadBounded(path) {
        ; Connection logs can contain credentials: never return them to callers
        ; other than the evidence parser, and never copy them into diagnostics.
        if !FileExist(path) || FileGetSize(path) > 4 * 1024 * 1024
            throw Error("Missing or oversized session log")
        return FileRead(path, "UTF-8")
    }

    Refresh() {
        next := Map()
        this.error := ""
        try {
            for pid in NxDetector.PlayerPids() {
                process := this.ProcessInfo(pid)
                if !process || process.path = ""
                    continue
                path := process.path, created := process.created
                record := {pid: pid, created: created, path: path, ok: false,
                    reason: "no-current-session-log", platform: "Unknown", folder: "", windows: []}
                SplitPath(StrReplace(path, "/", "\"), , , , &stem)
                record.title := stem
                matches := []
                Loop Files this.logRoot "\R-*", "D" {
                    if !RegExMatch(A_LoopFileName, "i)^R-.+-" pid "-[0-9a-f]{32}$")
                        continue
                    try {
                        check := NxEvidence.Check(
                            NxDetector.ReadBounded(A_LoopFileFullPath "\connection"),
                            NxDetector.ReadBounded(A_LoopFileFullPath "\session"),
                            pid, created, path, FileGetTime(A_LoopFileFullPath, "C"))
                        if check.reason = "stale-or-other-process" || check.reason = "process-not-linked"
                            continue
                        matches.Push({folder: A_LoopFileFullPath, evidence: check})
                    }
                }
                if matches.Length = 1 {
                    selected := matches[1]
                    record.folder := selected.folder
                    record.ok := selected.evidence.ok
                    record.reason := selected.evidence.reason
                    record.platform := selected.evidence.platform
                    if record.ok
                        record.generation := selected.evidence.generation
                } else if matches.Length > 1
                    record.reason := "ambiguous-session-logs"
                record.token := created "|" path "|" record.folder
                if record.ok {
                    record.token .= "|" record.generation
                    for hwnd in WinGetList("ahk_pid " pid) {
                        if NxDetector.IsDesktop(hwnd)
                            record.windows.Push(hwnd)
                    }
                    if record.windows.Length
                        try record.title := RegExReplace(WinGetTitle("ahk_id " record.windows[1]), " - NoMachine$", "")
                }
                next[pid] := record
            }
        } catch {
            ; Fail closed if process enumeration is unavailable.
            this.error := "NoMachine process information unavailable"
            next := Map()
        }
        this.records := next
        this.updatedAt := A_TickCount
    }

    Current() {
        ; Presses wait for a running check, so allow for a slow one. StillCurrent
        ; reads the logs again before anything is sent.
        if A_TickCount - this.updatedAt > 15000
            return false
        return this.TargetFor(WinExist("A"))
    }

    MacWindows() {
        windows := []
        for pid, record in this.records {
            windows.Push(record.windows*)
        }
        return windows
    }

    static IsDesktop(hwnd) {
        try {
            exe := StrLower(WinGetProcessName("ahk_id " hwnd))
            owner := DllCall("GetWindow", "ptr", hwnd, "uint", 4, "ptr")
            return (exe = "nxplayer.bin" || exe = "nxplayer.exe")
                && NxEvidence.IsDesktopWindow(WinGetTitle("ahk_id " hwnd), owner)
        }
        return false
    }

    TargetFor(hwnd) {
        if !hwnd
            return false
        try {
            pid := WinGetPID("ahk_id " hwnd)
            if !this.records.Has(pid)
                return false
            record := this.records[pid]
            if !record.ok || !NxDetector.IsDesktop(hwnd)
                return false
            return {hwnd: hwnd, pid: pid, token: record.token, record: record}
        }
        return false
    }

    StillCurrent(target) {
        current := this.Current()
        if !NxEvidence.SameTarget(target, current)
            return false
        try {
            record := current.record
            evidence := NxEvidence.Check(
                NxDetector.ReadBounded(record.folder "\connection"),
                NxDetector.ReadBounded(record.folder "\session"),
                record.pid, record.created, record.path, FileGetTime(record.folder, "C"))
            return evidence.ok && evidence.generation = record.generation
        }
        return false
    }

    Diagnostics() {
        version := FileExist(A_ScriptDir "\VERSION") ? Trim(FileRead(A_ScriptDir "\VERSION", "UTF-8")) : "development"
        text := "NoMachine Hangul Bridge " version "`n"
        text .= "Live processes with --session: " this.records.Count "`n"
        for pid, record in this.records
            text .= "PID=" pid " platform=" record.platform " eligible=" record.ok " windows=" record.windows.Length " reason=" record.reason "`n"
        if this.error != ""
            text .= this.error "`n"
        return text
    }
}
