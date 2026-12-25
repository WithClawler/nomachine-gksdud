# Counts how many Hangul presses the real bridge turns into Control+Space in a NoMachine-like window.
# -BlockMs makes every connection check stall that long, as a busy or slow PC does.
# With -Platform other than macOS, every press must pass through untouched instead.
# -Swap presses Ctrl+C and Win+C instead, on a connection recognized only after NoMachine has grabbed the keyboard.
param([Parameter(Mandatory)][string]$Runtime, [int[]]$BlockMs = @(0), [int]$Presses = 20, [int]$HoldMs = 60, [switch]$ReleaseElsewhere, [switch]$KoreanKey, [switch]$Swap, [switch]$OptionSpace, [int]$LogMegabytes = 0,
    [string]$Platform = 'macOS', [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$taskOriginalLocal = $env:LOCALAPPDATA
$taskFailed = @()
foreach ($taskBlock in $BlockMs) {
    $taskRoot = Join-Path ([IO.Path]::GetTempPath()) ('nmhb-keys-' + [guid]::NewGuid().ToString('N'))
    $taskCopy = Join-Path $taskRoot 'app'
    [IO.Directory]::CreateDirectory($taskCopy) | Out-Null
    $taskStarted = [Collections.Generic.List[Diagnostics.Process]]::new()
    try {
        foreach ($taskName in @('lib', 'assets', 'NoMachineHangulBridge.ahk', 'VERSION')) {
            Copy-Item -LiteralPath (Join-Path $ProjectRoot $taskName) -Destination $taskCopy -Recurse
        }
        # Private copy only: its own instance name, and the stall inside the connection check.
        $taskEntry = Join-Path $taskCopy 'NoMachineHangulBridge.ahk'
        [IO.File]::WriteAllText($taskEntry, [IO.File]::ReadAllText($taskEntry).Replace('BridgeInstance()', ('BridgeInstance("Local\nmhb-keys-' + [guid]::NewGuid().ToString('N') + '")')), [Text.UTF8Encoding]::new($true))
        $taskDetector = Join-Path $taskCopy 'lib\SessionDetector.ahk'
        $taskText = [IO.File]::ReadAllText($taskDetector)
        if ([regex]::Matches($taskText, '(?m)^    Refresh\(\) \{').Count -ne 1) { throw 'Expected one Refresh().' }
        $taskTimes = Join-Path $taskRoot 'refresh.log'
        $taskText = $taskText.Replace('    Refresh() {', "    Refresh() {`n        started := A_TickCount`n        this.RefreshNow()`n        if $taskBlock`n            DllCall(`"Sleep`", `"uint`", $taskBlock)`n        FileAppend(A_TickCount - started `"``n`", `"$taskTimes`")`n    }`n`n    RefreshNow() {")
        [IO.File]::WriteAllText($taskDetector, $taskText, [Text.UTF8Encoding]::new($true))

        $taskPlayerExe = Join-Path $taskRoot 'nxplayer.exe'
        Copy-Item -LiteralPath $Runtime -Destination $taskPlayerExe
        # NoMachine names a saved connection's file by UUID and its window by server and OS version.
        $taskNxs = Join-Path $taskRoot '3f2504e0-4f89-41d3-9a0c-0305e82c3301.nxs'
        $env:NMHB_FAKE_TITLE = "studio, $Platform 27 - NoMachine"
        $env:NMHB_FAKE_LOG = Join-Path $taskRoot 'keys.log'
        $env:NMHB_FAKE_AWAY = if ($ReleaseElsewhere) { '1' } else { $null }
        $env:NMHB_FAKE_GRAB = if ($Swap) { '2500' } else { $null }
        $taskPlayer = Start-Process $taskPlayerExe -ArgumentList ('"' + (Join-Path $ProjectRoot 'tests\FakePlayer.ahk') + '" --session "' + $taskNxs + '"') -PassThru
        $taskStarted.Add($taskPlayer)
        $taskFolder = Join-Path $taskRoot ("nx\R-host-$($taskPlayer.Id)-" + [guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($taskFolder) | Out-Null
        $taskPadding = ("Info: padding line for a long session log.`n" * [int]($LogMegabytes * 1MB / 43))
        [IO.File]::WriteAllText("$taskFolder\session", "$($taskPlayer.Id) 1 $($taskPlayer.StartTime.ToString('yyyy-MM-dd HH:mm:ss')) 1.000 ClientSession: Going to start session '$taskNxs'.`nSession: Session started at now.`n$taskPadding")
        $taskConnection = "NX> 106 NXSERVER-9.11.7 OS: $Platform 27 HW: PC`nNX> 884 Agent mode: $Platform`n"
        if (!$Swap) { [IO.File]::WriteAllText("$taskFolder\connection", $taskConnection) }

        $env:LOCALAPPDATA = Join-Path $taskRoot 'profile'
        $taskProfile = Join-Path $env:LOCALAPPDATA 'NoMachineHangulBridge'
        [IO.Directory]::CreateDirectory($taskProfile) | Out-Null
        [IO.File]::WriteAllText("$taskProfile\settings.ini", "[Mapping]`r`nKey=$(if ($KoreanKey) { 'vk15sc072' } else { 'vk15sc138' })`r`nOutput=Control+$(if ($OptionSpace) { 'Option+' })Space`r`nSwapCtrlCmd=$([int][bool]$Swap)`r`n[Detection]`r`nLogRoot=$taskRoot\nx`r`n[Interface]`r`nTrayNoticeShown=1`r`n", [Text.Encoding]::Unicode)
        $env:NMHB_DEBUG = '1'
        $taskStarted.Add((Start-Process $Runtime -ArgumentList ('/ErrorStdOut "' + $taskEntry + '" --quiet') -PassThru -RedirectStandardOutput "$taskRoot\app.out" -RedirectStandardError "$taskRoot\app.err"))
        Start-Sleep -Milliseconds (3500 + 2 * $taskBlock)
        if ($Swap) {
            [IO.File]::WriteAllText("$taskFolder\connection", $taskConnection)
            Start-Sleep -Milliseconds 3500
        }
        $taskSender = Start-Process $Runtime -ArgumentList ('"' + (Join-Path $ProjectRoot 'tests\KeySender.ahk') + "`" $Presses $($HoldMs + 300) $HoldMs$(if ($KoreanKey) { ' korean' } elseif ($Swap) { ' chords' })") -PassThru
        $taskStarted.Add($taskSender)
        if (!$taskSender.WaitForExit(60000)) { throw 'Key sender timed out.' }
        # Presses caught during a slow check are sent after it; wait for all, then for any extra.
        $taskCtrlC = 'down 11 down 43 up 43 up 11'
        $taskWinC = 'down 5B down 43 up 43 up 5B'
        $taskExpected = if ($Swap) { if ($Platform -eq 'macOS') { "$taskWinC $taskCtrlC" } else { "$taskCtrlC $taskWinC" } }
            elseif ($OptionSpace) { 'down 12 down 11 down E8 up E8 up 12 up 11' }
            elseif ($Platform -eq 'macOS') { 'down 11 down 20 up 20 up 11' } else { 'down 15 up 15' }
        $taskLines = $Presses * ($taskExpected -split ' ').Count / 2
        for ($taskWait = 0; $taskWait -lt 60; $taskWait++) {
            if ((Test-Path $env:NMHB_FAKE_LOG) -and @(Get-Content $env:NMHB_FAKE_LOG).Count -ge $taskLines) { break }
            Start-Sleep -Milliseconds 200
        }
        Start-Sleep -Milliseconds 700

        [string[]]$taskKeys = if (Test-Path $env:NMHB_FAKE_LOG) { @([IO.File]::ReadAllLines($env:NMHB_FAKE_LOG)) } else { @() }
        [string[]]$taskTrace = if (Test-Path "$taskProfile\diagnostic.log") { @([IO.File]::ReadAllLines("$taskProfile\diagnostic.log")) } else { @() }
        $taskRefresh = @([IO.File]::ReadAllLines($taskTimes) | ForEach-Object { [int]$_ })
        $taskArrived = @($taskKeys -match ' down (20|E8)$').Count
        $taskRaw = @($taskKeys -match ' down 15$').Count
        $taskStat = $taskRefresh | Measure-Object -Average -Maximum
        Write-Output ("KEYS $Platform$(if ($KoreanKey) { ' korean key' } elseif ($Swap) { ' Ctrl+C and Win+C' }) hold=${HoldMs}ms$(if ($ReleaseElsewhere) { ' released elsewhere' }) block=$taskBlock log=${LogMegabytes}MB pressed=$Presses switched=$taskArrived passedThrough=$taskRaw | bridge: down=$(@($taskTrace -match 'DOWN').Count) send=$(@($taskTrace -match ' SEND').Count) cancelled=$(@($taskTrace -match 'CANCEL').Count) | check: n=$($taskStat.Count) avg=$([int]$taskStat.Average)ms max=$($taskStat.Maximum)ms")
        Write-Output (($taskKeys | Select-Object -First 8) -join ' ; ')
        Write-Output (Get-Content "$taskRoot\app.out", "$taskRoot\app.err" | Where-Object { $_ })
        $taskOrder = @($taskKeys | ForEach-Object { ($_ -split ' ', 2)[1] }) -join ' '
        if ($taskOrder -ne ((@($taskExpected) * $Presses) -join ' ')) { $taskFailed += "block=$taskBlock"; Write-Output "ORDER $($taskKeys -join ' ; ')"; Write-Output "TRACE $(@($taskTrace | Where-Object { $_ -notmatch 'armed=0 gap=(\d|\d\d)$|UP held=\d$' }) -join ' ; ')" }
    } finally {
        foreach ($taskProcess in $taskStarted) { if (!$taskProcess.HasExited) { $taskProcess.Kill(); $taskProcess.WaitForExit() }; $taskProcess.Dispose() }
        $env:LOCALAPPDATA = $taskOriginalLocal
        $env:NMHB_DEBUG = $null; $env:NMHB_FAKE_LOG = $null; $env:NMHB_FAKE_AWAY = $null; $env:NMHB_FAKE_TITLE = $null; $env:NMHB_FAKE_GRAB = $null
        Remove-Item -LiteralPath $taskRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if ($taskFailed) { throw "Lost, leaked or tangled presses: $($taskFailed -join ', ')" }
Write-Output "PASS $Platform every press handled once"
