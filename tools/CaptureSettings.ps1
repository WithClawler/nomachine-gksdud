# Opens the real settings window with an empty profile and saves the screen, for checking its layout.
param([Parameter(Mandatory)][string]$Runtime, [Parameter(Mandatory)][string]$Output, [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$taskOriginalLocal = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path ([IO.Path]::GetTempPath()) ('nmhb-view-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($env:LOCALAPPDATA) | Out-Null
$taskApp = Start-Process $Runtime -ArgumentList ('"' + (Join-Path $ProjectRoot 'NoMachineHangulBridge.ahk') + '" --settings') -PassThru
try {
    Start-Sleep -Seconds 4
    if ($taskApp.HasExited) { throw 'The app closed before its window could be captured.' }
    $taskScreen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $taskImage = [Drawing.Bitmap]::new($taskScreen.Width, $taskScreen.Height)
    [Drawing.Graphics]::FromImage($taskImage).CopyFromScreen(0, 0, 0, 0, $taskImage.Size)
    $taskImage.Save($Output, [Drawing.Imaging.ImageFormat]::Png)
} finally {
    if (!$taskApp.HasExited) { $taskApp.Kill(); $taskApp.WaitForExit() }
    Remove-Item -LiteralPath $env:LOCALAPPDATA -Recurse -Force -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $taskOriginalLocal
}
