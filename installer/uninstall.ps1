<#
  ZonerControl uninstaller
  ------------------------
  Removes what install.ps1 set up.

  What it does
    1. Stops a running ZonerControl script.
    2. Gives Game Bar capture back if ZonerControl had paused it.
    3. Removes the Start menu and desktop shortcuts.
    4. Removes the install folder (including a portable AutoHotkey there).
    Zoner Studio, an installed AutoHotkey and Microsoft GameInput are left alone.

  Usage
    Double-click uninstall.bat, or:
      powershell -ExecutionPolicy Bypass -File installer\uninstall.ps1 [-InstallDir <path>]

    -InstallDir   the folder it was installed to (default %LOCALAPPDATA%\Programs\ZonerControl)
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\ZonerControl')
)

$ErrorActionPreference = 'Stop'
$Name       = 'ZonerControl'
$StartLnk   = Join-Path ([Environment]::GetFolderPath('Programs')) "$Name.lnk"
$DesktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) "$Name.lnk"

function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

Say "ZonerControl uninstaller" Cyan

# ------------------------------------------------------- 1. stop the script --
$procs = Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match 'ZonerControl\.ahk' }
foreach ($p in $procs) {
    Say "  Stopping running ZonerControl (PID $($p.ProcessId))"
    Invoke-CimMethod -InputObject $p -MethodName Terminate | Out-Null
}
if ($procs) { Start-Sleep -Milliseconds 500 }

# --------------------------------------------------- 2. Game Bar capture --
$mark = Join-Path $InstallDir 'ZonerControl.capture'
if (Test-Path $mark) {
    $orig = [int](Get-Content $mark -Raw)
    Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Name AppCaptureEnabled -Value $orig -Type DWord
    Say "  Restored Game Bar capture to $orig" Green
}

# ----------------------------------------------------- 3. shortcuts --
foreach ($l in @($StartLnk, $DesktopLnk)) {
    if (Test-Path $l) { Remove-Item $l -Force; Say "  Removed $l" Green }
}

# ------------------------------------------------- 4. install folder --
if (Test-Path $InstallDir) {
    Remove-Item $InstallDir -Recurse -Force
    Say "  Removed $InstallDir" Green
} else {
    Say "  Nothing installed at $InstallDir"
}

Say "Done." Cyan
Say ""
Say "If you pinned ZonerControl to the start menu or taskbar:" Cyan
Say "Right-click the leftover pin and choose 'Unpin from Start' or 'Unpin from taskbar'."
