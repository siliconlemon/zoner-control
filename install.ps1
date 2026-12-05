<#
  ZonerControl installer
  ----------------------
  Installs the ZonerControl controller script for Zoner Studio.

  What it does
    1. Checks that Zoner Studio is installed (exits without changes if not).
    2. Uses an installed AutoHotkey v2 if there is one. Otherwise downloads the
       latest portable AutoHotkey v2 from autohotkey.com into the install folder
       (no admin rights, nothing registered system-wide).
    3. Copies ZonerControl.ahk, ZonerControl.ini and ZonerControl.ico to the
       install folder and points the INI at the detected Zoner.
       An existing INI there is kept, so your bindings survive updates.
    4. Creates a "ZonerControl" shortcut in the Start menu (and on the desktop
       with -Desktop).
    5. Optionally turns off "open Game Bar with the Xbox button".
    6. Shows the Start menu shortcut in Explorer so you can pin it to the
       taskbar (Windows does not let scripts pin).

  Usage
    Double-click install.bat, or:
      powershell -ExecutionPolicy Bypass -File install.ps1 [-InstallDir <path>] [-Desktop] [-Yes]
      powershell -ExecutionPolicy Bypass -File install.ps1 -Uninstall

    -InstallDir   where to install (default %LOCALAPPDATA%\Programs\ZonerControl)
    -Desktop      also put a shortcut on the desktop
    -Yes          answer yes to every question (unattended)
    -Uninstall    remove the shortcuts and the install folder
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\ZonerControl'),
    [switch]$Desktop,
    [switch]$Yes,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$Name       = 'ZonerControl'
$Source     = $PSScriptRoot
$StartLnk   = Join-Path ([Environment]::GetFolderPath('Programs')) "$Name.lnk"
$DesktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) "$Name.lnk"
$AhkZipUrl  = 'https://www.autohotkey.com/download/ahk-v2.zip'

function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

function Ask([string]$Question) {
    if ($Yes) { return $true }
    $a = Read-Host "$Question [Y/n]"
    return ($a -eq '' -or $a -match '^(y|yes|a|ano)$')
}

# Stops a running ZonerControl script so files can be replaced.
function Stop-ZonerControl {
    $procs = Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'ZonerControl\.ahk' }
    foreach ($p in $procs) {
        Say "  Stopping running ZonerControl (PID $($p.ProcessId))"
        Invoke-CimMethod -InputObject $p -MethodName Terminate | Out-Null
    }
    if ($procs) { Start-Sleep -Milliseconds 500 }
}

# ---------------------------------------------------------------- uninstall --
if ($Uninstall) {
    Say "Uninstalling $Name" Cyan
    Stop-ZonerControl
    foreach ($l in @($StartLnk, $DesktopLnk)) {
        if (Test-Path $l) { Remove-Item $l -Force; Say "  Removed $l" }
    }
    if (Test-Path $InstallDir) { Remove-Item $InstallDir -Recurse -Force; Say "  Removed $InstallDir" }
    Say "Done. If you pinned it to the taskbar, unpin it there." Green
    return
}

Say "ZonerControl installer" Cyan

# ------------------------------------------------------------ 1. find Zoner --
function Find-Zoner {
    # Running right now?
    $p = Get-Process zps -ErrorAction SilentlyContinue | Where-Object Path | Select-Object -First 1
    if ($p) { return $p.Path }

    $roots = New-Object System.Collections.Generic.List[string]
    # Uninstall entries (per user and per machine, 64 and 32 bit)
    $keys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($k in $keys) {
        $entries = @(Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Zoner' })
        foreach ($e in $entries) {
            if ($e.DisplayIcon) {
                $icon = ($e.DisplayIcon -split ',')[0].Trim('"')
                if ($icon -match 'zps\.exe$' -and (Test-Path $icon)) { return $icon }
            }
            if ($e.InstallLocation) { $roots.Add($e.InstallLocation.Trim('"')) }
        }
    }
    # Usual places
    $roots.Add((Join-Path $env:LOCALAPPDATA 'Programs\Zoner'))
    $roots.Add((Join-Path $env:ProgramFiles 'Zoner'))
    if (${env:ProgramFiles(x86)}) { $roots.Add((Join-Path ${env:ProgramFiles(x86)} 'Zoner')) }

    foreach ($r in $roots) {
        if (-not (Test-Path $r)) { continue }
        $hits = Get-ChildItem -Path $r -Filter 'zps.exe' -Recurse -Depth 5 -ErrorAction SilentlyContinue
        $best = $hits | Sort-Object { if ($_.FullName -match 'Program64') { 0 } else { 1 } } | Select-Object -First 1
        if ($best) { return $best.FullName }
    }
    return $null
}

$Zps = Find-Zoner
if (-not $Zps) {
    Say "Zoner Studio was not found on this PC. Nothing was installed." Red
    exit 1
}
Say "  Zoner Studio: $Zps" Green

# ------------------------------------------------------ 2. check our files --
$files = 'ZonerControl.ahk', 'ZonerControl.ini', 'ZonerControl.ico'
foreach ($f in $files) {
    if (-not (Test-Path (Join-Path $Source $f))) {
        Say "Missing $f next to install.ps1. Put all installer files in one folder." Red
        exit 1
    }
}

# ------------------------------------------------------- 3. AutoHotkey v2 --
function Test-Ahk2([string]$Exe) {
    if (-not $Exe -or -not (Test-Path $Exe)) { return $false }
    return ((Get-Item $Exe).VersionInfo.ProductVersion -like '2.*')
}

function Find-Ahk {
    $exeName = if ([Environment]::Is64BitOperatingSystem) { 'AutoHotkey64.exe' } else { 'AutoHotkey32.exe' }
    $dirs = @()
    foreach ($k in 'HKCU:\Software\AutoHotkey', 'HKLM:\Software\AutoHotkey') {
        $d = (Get-ItemProperty $k -ErrorAction SilentlyContinue).InstallDir
        if ($d) { $dirs += $d }
    }
    $dirs += (Join-Path $env:ProgramFiles 'AutoHotkey'), (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey')
    foreach ($d in $dirs) {
        $exe = Join-Path $d "v2\$exeName"
        if (Test-Ahk2 $exe) { return $exe }
    }
    $portable = Join-Path $InstallDir "AutoHotkey\$exeName"
    if (Test-Ahk2 $portable) { return $portable }
    return $null
}

Stop-ZonerControl
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null

$Ahk = Find-Ahk
if ($Ahk) {
    Say "  AutoHotkey v2: $Ahk" Green
} else {
    Say "  AutoHotkey v2 not found, downloading the latest portable version..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $zip = Join-Path $env:TEMP 'ahk-v2.zip'
    $dst = Join-Path $InstallDir 'AutoHotkey'
    Invoke-WebRequest -Uri $AhkZipUrl -OutFile $zip -UseBasicParsing
    if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
    Expand-Archive -Path $zip -DestinationPath $dst -Force
    Remove-Item $zip -Force
    Get-ChildItem $dst -Recurse -File | Unblock-File
    $exeName = if ([Environment]::Is64BitOperatingSystem) { 'AutoHotkey64.exe' } else { 'AutoHotkey32.exe' }
    $Ahk = Get-ChildItem $dst -Filter $exeName -Recurse | Select-Object -First 1 -ExpandProperty FullName
    if (-not (Test-Ahk2 $Ahk)) { Say "Download did not contain AutoHotkey v2. Nothing else was changed." Red; exit 1 }
    Say "  AutoHotkey v2 $((Get-Item $Ahk).VersionInfo.ProductVersion): $Ahk" Green
}

# ------------------------------------------------------------- 4. files --
Copy-Item (Join-Path $Source 'ZonerControl.ahk') $InstallDir -Force
Copy-Item (Join-Path $Source 'ZonerControl.ico') $InstallDir -Force

$iniDst = Join-Path $InstallDir 'ZonerControl.ini'
$freshIni = -not (Test-Path $iniDst)
if ($freshIni) { Copy-Item (Join-Path $Source 'ZonerControl.ini') $iniDst }
else { Say "  Keeping your existing ZonerControl.ini (bindings and speeds)" }

# Point the INI at this PC's Zoner. A fresh install also turns test mode off.
$ini = Get-Content $iniDst -Raw
$ini = $ini -replace '(?m)^ZonerExe=[^\r\n]*', "ZonerExe=$Zps"
if ($freshIni) { $ini = $ini -replace '(?m)^TestMode=\S*', 'TestMode=0' }
$ini = $ini -replace '(?m)^Icon=[^\r\n]*', 'Icon=ZonerControl.ico'
# UTF-16 with BOM, so paths with Czech letters survive Windows' INI reader
[IO.File]::WriteAllText($iniDst, $ini, [Text.Encoding]::Unicode)

Get-ChildItem $InstallDir -File | Unblock-File
$Script = Join-Path $InstallDir 'ZonerControl.ahk'
$Icon   = Join-Path $InstallDir 'ZonerControl.ico'
Say "  Installed to $InstallDir" Green

# --------------------------------------------------------- 5. shortcuts --
function New-Shortcut([string]$Path) {
    $ws = New-Object -ComObject WScript.Shell
    $s = $ws.CreateShortcut($Path)
    $s.TargetPath       = $Ahk
    $s.Arguments        = '"' + $Script + '"'
    $s.WorkingDirectory = $InstallDir
    $s.IconLocation     = "$Icon,0"
    $s.Description      = 'Zoner Studio with the ZonerControl controller script'
    $s.Save()
    Say "  Shortcut: $Path" Green
}
New-Shortcut $StartLnk
if ($Desktop) { New-Shortcut $DesktopLnk }

# ------------------------------------------------------------ 6. Game Bar --
$gbKey = 'HKCU:\Software\Microsoft\GameBar'
$gbVal = (Get-ItemProperty $gbKey -Name UseNexusForGameBarEnabled -ErrorAction SilentlyContinue).UseNexusForGameBarEnabled
if ($gbVal -ne 0) {
    if (Ask "Stop the Xbox button on the controller from opening Game Bar?") {
        if (-not (Test-Path $gbKey)) { New-Item $gbKey -Force | Out-Null }
        Set-ItemProperty $gbKey -Name UseNexusForGameBarEnabled -Value 0 -Type DWord
        Say "  Game Bar no longer opens from the Xbox button" Green
    }
}

# ---------------------------------------------------- 7. pin and start --
Say ""
Say "Done." Cyan
Say "To pin it to the taskbar: in the Explorer window that opens, right-click ZonerControl,"
Say "choose 'Show more options' if needed, then 'Pin to taskbar'."
Say "(Or open Start, type ZonerControl, right-click it, Pin to taskbar.)"
Start-Process explorer.exe "/select,`"$StartLnk`""

if (Ask "Start Zoner Studio with ZonerControl now?") {
    Start-Process -FilePath $Ahk -ArgumentList ('"' + $Script + '"') -WorkingDirectory $InstallDir
}
