#Include StartupLink.ahk
#Include SettingsView.ahk

class HangulBridge {
    ; NoMachine sends the Windows key to a Mac as Command.
    static Swaps := Map("LCtrl", "LWin", "RCtrl", "RWin", "LWin", "LCtrl", "RWin", "RCtrl")

    __New(dataDir := "") {
        this.dataDir := dataDir != "" ? dataDir : EnvGet("LOCALAPPDATA") "\NoMachineHangulBridge"
        this.debug := EnvGet("NMHB_DEBUG") = "1"
        this.configFile := this.dataDir "\settings.ini"
        this.key := IniRead(this.configFile, "Mapping", "Key", "")
        if !RegExMatch(this.key, "i)^vk[0-9a-f]{2}sc[0-9a-f]{3}$")
            this.key := ""
        this.output := IniRead(this.configFile, "Mapping", "Output", "Control+Space")
        if this.output != "Control+Space" && this.output != "Control+Option+Space"
            this.output := "Control+Space"
        this.swap := IniRead(this.configFile, "Mapping", "SwapCtrlCmd", "0") = "1"
        this.swapped := Map()
        this.releasedAway := Map()
        this.grabbed := true
        logRoot := IniRead(this.configFile, "Detection", "LogRoot", EnvGet("USERPROFILE") "\.nx")
        this.detector := NxDetector(logRoot)
        this.enabled := true
        this.armed := false
        this.capturing := false
        this.registeredKey := ""
        this.boundWindows := Map()
        this.pendingTargets := []
        this.lastDown := 0
        this.lifts := false
        this.repeatDelay := HangulBridge.RepeatDelay()
        this.window := false
        SplitPath(A_LineFile, , &sourceDir)
        this.assetsDir := sourceDir "\..\assets"
        this.version := Trim(FileRead(sourceDir "\..\VERSION"), " `t`r`n")
        this.trayReady := false
        this.lastTrayState := ""
        this.hiddenNoticeShown := IniRead(this.configFile, "Interface", "TrayNoticeShown", "0") = "1"
        this.pendingKey := this.key
        this.downCallback := this.InOrder("KeyDown")
        this.upCallback := this.InOrder("KeyUp")
        this.sendTimer := ObjBindMethod(this, "SendPending")
        this.refreshTimer := ObjBindMethod(this, "RefreshLoop")
        this.hookTimer := ObjBindMethod(this, "TakeKeysFirst")
        this.startupLink := BridgeStartup.Path
    }

    Start(quiet := false) {
        this.Refresh()
        this.RegisterKey(this.key)
        A_TrayMenu.Delete()
        A_TrayMenu.Add("설정", (*) => this.ShowSettings())
        A_TrayMenu.Add("일시 중지", (*) => this.TogglePause())
        A_TrayMenu.Add()
        A_TrayMenu.Add("종료", (*) => ExitApp())
        A_TrayMenu.Default := "설정"
        A_TrayMenu.ClickCount := 2
        this.trayReady := true
        this.UpdateStatus()
        SetTimer(this.refreshTimer, -1500)
        this.WatchForeground()
        if !quiet || this.key = ""
            this.ShowSettings()
    }

    ; Key reports wait for the one before them. Without Critical, a report that
    ; takes over 17 ms is interrupted by the release, and AutoHotkey drops the
    ; next press of that key.
    InOrder(method, args*) => (*) => (Critical(), this.%method%(args*))

    RegisterKey(key) {
        for hwnd in this.boundWindows
            this.SetHotkeys(hwnd, "Off")
        this.boundWindows := Map()
        if this.registeredKey != ""
            Hotkey("~$" this.registeredKey " up", this.upCallback, "Off")
        ; AutoHotkey's Hotkey() accepts VK or SC, not the combined Send() form.
        ; Use the measured VK; retain the measured SC in settings for diagnostics.
        this.registeredKey := key = "" ? "" : SubStr(key, 1, 4)
        this.lifts := false
        ; Watch the release in every window, without consuming it: a key pressed in
        ; the Mac window can be let go elsewhere, and only the release ends a press.
        if this.registeredKey != ""
            Hotkey("~$" this.registeredKey " up", this.upCallback, "On")
        this.BindWindows()
    }

    BindWindows() {
        ; Windows answers HotIfWinActive inside the keyboard hook. A HotIf function
        ; has to wait for the main thread, and presses made while a connection
        ; check kept that thread busy for a second went to NoMachine unmapped.
        windows := Map()
        if this.enabled && (this.registeredKey != "" || this.swap) {
            for hwnd in this.detector.MacWindows()
                windows[hwnd] := true
        }
        for hwnd in this.boundWindows {
            if !windows.Has(hwnd)
                this.SetHotkeys(hwnd, "Off")
        }
        for hwnd in windows {
            if !this.boundWindows.Has(hwnd) {
                this.SetHotkeys(hwnd, "On")
                SetTimer(this.hookTimer, -650)
            }
        }
        this.boundWindows := windows
    }

    SetHotkeys(hwnd, state) {
        HotIfWinActive("ahk_id " hwnd)
        if this.registeredKey != "" {
            Hotkey("$" this.registeredKey, this.downCallback, state)
            Hotkey("$" this.registeredKey " up", this.upCallback, state)
        }
        for key in HangulBridge.Swaps {
            Hotkey("*" key, this.InOrder("SwapDown", key), this.swap ? state : "Off")
            Hotkey("*" key " up", this.InOrder("SwapUp", key, true), this.swap ? state : "Off")
        }
        HotIfWinActive()
        ; A modifier held in the Mac window can be let go in any other.
        for key in HangulBridge.Swaps
            Hotkey("~*" key " up", this.InOrder("SwapUp", key, false), this.swap ? "On" : "Off")
    }

    SwapDown(key, *) {
        if this.swapped.Has(key)
            return
        SetKeyDelay(-1, -1)
        send := HangulBridge.Swaps[key]
        this.SendKeys("{Blind}{" send " DownR}")
        ; NoMachine keeps the Windows key from Windows only while it grabs the
        ; keyboard. Without that, Ctrl+L would lock this PC: undo it, unseen by
        ; the Start menu, and leave the key as it is.
        if InStr(send, "Win") {
            grabbedBefore := this.grabbed
            this.grabbed := !this.WindowsSees(send)
            if this.grabbed && !grabbedBefore
                SetTimer(this.hookTimer, -650)
            if !this.grabbed {
                this.SendKeys("{Blind}{vkE8}{" send " up}{" key " DownR}")
                send := key
            }
        }
        this.swapped[key] := send
        this.Trace("SWAP " key ">" send)
    }

    SwapUp(key, withheld, *) {
        SetKeyDelay(-1, -1)
        if !this.swapped.Has(key) {
            ; Pressed in another window, where Windows still takes it for held.
            if withheld
                this.SendKeys("{Blind}{" key " up}")
            return
        }
        sent := this.swapped.Delete(key)
        this.SendKeys("{Blind}{" sent " up}")
        if !withheld
            this.releasedAway[sent] := true
        this.Trace("SWAP " key " up")
    }

    InMacWindow() => this.boundWindows.Has(WinExist("A"))

    WatchForeground() {
        ; NoMachine puts its keyboard hook in front 0.55 s after its window gets the
        ; focus, and keeps the Windows key to itself. The last hook goes first.
        changed := (hook, event, hwnd, *) => this.boundWindows.Has(hwnd) && SetTimer(this.hookTimer, -650)
        DllCall("SetWinEventHook", "uint", 3, "uint", 3, "ptr", 0, "ptr", CallbackCreate(changed, "F", 7), "uint", 0, "uint", 0, "uint", 0, "ptr")
    }

    TakeKeysFirst() {
        if !this.swap || !this.InMacWindow()
            return
        ; Only in a pause: keys that come during the 20 ms this takes would slip by.
        if A_TimeIdleKeyboard < 400 || this.swapped.Count
            return SetTimer(this.hookTimer, -100)
        InstallKeybdHook(true, true)
        ; NoMachine still takes a key let go in another window for held, and would
        ; not pass its next press to the Mac.
        SetKeyDelay(-1, -1)
        for key in this.releasedAway
            this.SendKeys("{Blind}{" key " up}")
        this.releasedAway := Map()
    }

    WindowsSees(key) => DllCall("GetAsyncKeyState", "int", GetKeyVK(key), "short") < 0

    SendKeys(keys) => SendEvent(keys)

    KeyDown(*) {
        now := this.EventTime()
        gap := (now - this.lastDown) & 0xFFFFFFFF
        this.lastDown := now
        this.Trace("DOWN armed=" this.armed " gap=" gap)
        if !this.enabled || this.capturing || this.key = ""
            return
        ; A held key reports one press, a pause, then one every 33 ms. The 한/영 key
        ; of a Korean keyboard never reports a release, so a missing one says
        ; "held" only for a key that has reported releases, and only that long.
        if gap < 90 || (this.armed && this.lifts && gap < this.repeatDelay + 60)
            return this.DropRepeat()
        maybeHeld := this.armed && Abs(gap - this.repeatDelay) < 60
        if this.armed
            this.lifts := false
        target := this.detector.Current()
        this.armed := !!target
        if !target
            return
        ; An immutable origin prevents a queued press reaching another window.
        ; After exactly the repeat pause, wait to see whether the key is held.
        target.maybeHeld := maybeHeld
        this.pendingTargets.Push(target)
        if maybeHeld
            return SetTimer(this.sendTimer, -90)
        this.SendPending()
    }

    KeyUp(*) {
        held := this.EventTime() - this.lastDown
        this.Trace("UP held=" held)
        ; No finger lifts within 10 ms of a press: such a release comes with every
        ; report. A key that really lifts can do so right after a repeat.
        if held < 10 && !this.lifts
            return
        ; Windows and other programs also report releases that end no press.
        if held < this.repeatDelay + 60
            this.lifts := true
        this.armed := false
        this.DropRepeat()
    }

    DropRepeat() {
        if this.pendingTargets.Length && this.pendingTargets[-1].maybeHeld
            this.pendingTargets.Pop()
    }

    ; When the hook saw the key, not when a busy main thread got round to it.
    EventTime() => DllCall("GetMessageTime", "int") & 0xFFFFFFFF

    static RepeatDelay() {
        setting := 1
        DllCall("SystemParametersInfoW", "uint", 0x16, "uint", 0, "uint*", &setting, "uint", 0)
        return 250 * (setting + 1)
    }

    SendPending() {
        ; One at a time: presses can queue up behind a slow connection check, and
        ; a second Control+Space must not start inside the first one.
        Critical()
        while this.pendingTargets.Length
            this.SendSwitch(this.pendingTargets.RemoveAt(1))
    }

    SendSwitch(target) {
        if !this.enabled || this.capturing || !this.detector.StillCurrent(target) {
            this.Trace("CANCEL_SEND")
            return
        }
        this.Trace("SEND")
        ; Ctrl+Alt+Space opens other Windows apps, Claude for one. NoMachine goes by
        ; the scan code, so the Mac gets Space from a key that Windows has no use for.
        keys := this.output = "Control+Option+Space" ? "^!{vkE8sc039}" : "^{Space}"
        this.EmitSwitch(keys)
    }

    EmitSwitch(keys) {
        ; After Control+Space a Mac switches back when Control is let go within some
        ; 16 ms. Control+Option+Space has no such limit, so nothing holds it up.
        SetKeyDelay(-1, InStr(keys, "!") ? -1 : 30)
        SendEvent(keys)
    }

    Trace(message) {
        if this.debug
            try FileAppend(A_TickCount " " message "`n", this.dataDir "\diagnostic.log", "UTF-8")
    }

    TogglePause() {
        this.enabled := !this.enabled
        this.BindWindows()
        if this.trayReady {
            if this.enabled
                A_TrayMenu.Uncheck("일시 중지")
            else
                A_TrayMenu.Check("일시 중지")
        }
        this.UpdateStatus()
    }

    RefreshLoop() {
        ; Rest between checks: a repeating timer runs slow ones back to back and
        ; leaves queued presses no turn to be sent.
        this.Refresh()
        SetTimer(this.refreshTimer, -1500)
    }

    Refresh(*) {
        this.detector.Refresh()
        this.BindWindows()
        this.UpdateStatus()
    }

    ShowSettings(visible := true) {
        if !this.window {
            this.settingsView := BridgeSettingsView(this)
            this.window := this.settingsView.window
        }
        this.UpdateStatus()
        this.settingsView.Show(visible)
    }

    HideSettings() {
        this.CancelCapture()
        this.settingsView.HideDetails()
        this.window.Hide()
        if !this.hiddenNoticeShown {
            ; Persist before notifying: restarting or moving the app must not repeat it.
            DirCreate(this.dataDir)
            IniWrite("1", this.configFile, "Interface", "TrayNoticeShown")
            this.hiddenNoticeShown := true
            this.NotifyHidden()
        }
    }

    NotifyHidden() {
        TrayTip("백그라운드 실행 중`n‘!한’ 더블클릭: 설정", "NoMachine Hangul Bridge", 1)
    }

    KeyDescription() {
        return this.key = "" ? "미등록" : "등록됨"
    }

    BeginCapture(*) {
        this.CancelCapture()
        this.capturing := true
        this.keyLabel.Text := "한영키 누르기 · Esc 취소"
        this.UpdateStatus()
        ; Visible, bounded learning: no global suppression and no keystroke log.
        this.captureHook := InputHook("V L0 T8")
        this.captureHook.KeyOpt("{All}", "N")
        this.captureHook.OnKeyDown := ObjBindMethod(this, "CaptureDown")
        this.captureHook.OnEnd := ObjBindMethod(this, "CaptureEnd")
        this.captureHook.Start()
    }

    CaptureDown(hook, vk, sc) {
        if !this.capturing
            return
        if !WinActive("ahk_id " this.window.Hwnd) || vk = 0x1B {
            this.CancelCapture()
            return
        }
        ; Modifier-only mappings need different handling; keep this release scoped.
        if vk = 0 || sc = 0 || vk = 0x09 || vk = 0x0D || vk = 0x5B || vk = 0x5C
            || (vk >= 0xA0 && vk <= 0xA5) || vk = 0x10 || vk = 0x11 || vk = 0x12
            return
        measuredKey := Format("vk{1:02X}sc{2:03X}", vk, sc)
        this.capturing := false
        hook.Stop()
        this.RememberKey(measuredKey)
        this.keyLabel.Text := this.KeyDescription()
        this.captureControl.Text := "키 변경"
        this.UpdateStatus()
    }

    RememberKey(key) {
        if !RegExMatch(key, "i)^vk[0-9a-f]{2}sc[0-9a-f]{3}$")
            throw ValueError("Invalid measured key")
        ; Save immediately: closing the settings window must not lose learning.
        ; The profile lives outside the application/install directory.
        DirCreate(this.dataDir)
        IniWrite(key, this.configFile, "Mapping", "Key")
        this.RegisterKey(key)
        this.key := key
        this.pendingKey := key
    }

    CaptureEnd(*) {
        if this.capturing {
            this.capturing := false
            this.keyLabel.Text := "시간 초과 · 다시 시도"
            this.UpdateStatus()
        }
    }

    CancelCapture() {
        if !this.capturing
            return
        this.capturing := false
        this.captureHook.Stop()
        this.keyLabel.Text := this.KeyDescription()
        this.UpdateStatus()
    }

    SaveSettings(*) {
        this.CancelCapture()
        if this.pendingKey = "" {
            MsgBox("한영키 등록 필요", "NoMachine Hangul Bridge")
            return
        }
        root := RTrim(Trim(this.settingsView.LogRoot()), "\/")
        if !DirExist(root) {
            MsgBox("로그 폴더 없음 · 연결 설정 확인", "NoMachine Hangul Bridge")
            return
        }
        this.swap := this.swapControl.Value = 1
        this.RegisterKey(this.pendingKey)
        this.key := this.pendingKey
        this.output := this.outputControl.Text
        this.detector.logRoot := root
        DirCreate(this.dataDir)
        IniWrite(this.key, this.configFile, "Mapping", "Key")
        IniWrite(this.output, this.configFile, "Mapping", "Output")
        IniWrite(this.swap ? "1" : "0", this.configFile, "Mapping", "SwapCtrlCmd")
        IniWrite(root, this.configFile, "Detection", "LogRoot")
        BridgeStartup.Set(this.autoControl.Value, this.startupLink)
        this.Refresh()
        this.HideSettings()
    }

    RunState() {
        if !this.enabled
            return {id: "paused", label: "일시 중지", color: "64748B", icon: "paused"}
        if this.capturing
            return {id: "learning", label: "한영키 감지 중", color: "2563EB", icon: "waiting"}
        if this.key = ""
            return {id: "unconfigured", label: "한영키 미등록", color: "2563EB", icon: "waiting"}
        if this.detector.error != ""
            return {id: "error", label: "연결 조회 실패", color: "2563EB", icon: "waiting"}
        for pid, record in this.detector.records {
            ; Connected is only worth saying when the key works in its window.
            if record.ok && record.windows.Length && this.swap && !this.grabbed
                return {id: "grab", label: "키보드 잡기 꺼짐 · Ctrl+Alt+K", color: "2563EB", icon: "waiting"}
            if record.ok && record.windows.Length
                return {id: "ready", label: "Mac 연결됨", color: "0F766E", icon: "ready"}
        }
        return {id: "waiting", label: "Mac 연결 대기", color: "2563EB", icon: "waiting"}
    }

    static ReasonDescription(reason) {
        switch reason {
            case "unrecognized-log": return "로그 형식 미확인"
            case "process-not-linked", "invalid-process-time", "stale-or-other-process": return "연결 로그 불일치"
            case "desktop-not-running": return "데스크톱 시작 대기"
            case "platform-not-confirmed": return "운영체제 미확인"
            case "non-mac-desktop": return "Mac 데스크톱 아님"
            case "no-current-session-log": return "연결 로그 없음"
            case "ambiguous-session-logs": return "연결 로그 중복"
            default: return "연결 미확인"
        }
    }

    UpdateTray(state) {
        if !this.trayReady || state.id = this.lastTrayState
            return
        icon := this.assetsDir "\bridge-" state.icon ".ico"
        if FileExist(icon)
            TraySetIcon(icon, 1, true)
        A_IconTip := "NoMachine Hangul Bridge`n" state.label
        this.lastTrayState := state.id
    }

    UpdateStatus() {
        state := this.RunState()
        this.UpdateTray(state)
        if !this.window
            return
        this.settingsView.UpdateState(state)
        this.settingsView.UpdateConnections()
    }
}
