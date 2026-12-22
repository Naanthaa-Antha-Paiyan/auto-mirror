# One-step setup: finds/installs scrcpy, pairs your phone, registers a hidden logon task.
# No admin needed.  Run:  powershell -ExecutionPolicy Bypass -File .\Install.ps1   (or double-click Install.cmd)
param([switch]$SkipPair, [switch]$NoStart, [switch]$NoShortcut)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')
$cfg = Get-Config

# 1. scrcpy + adb (prefers bundled tools\ folder)
$scrcpy = Find-Tool 'scrcpy.exe' $cfg.scrcpyPath
$adb    = Find-Tool 'adb.exe'    $cfg.adbPath
if (-not $scrcpy -or -not $adb) {
  if (Get-Command winget -ErrorAction SilentlyContinue) {
    Write-Host 'scrcpy not found. Installing via winget (Genymobile.scrcpy)...' -ForegroundColor Cyan
    winget install --id Genymobile.scrcpy -e --accept-source-agreements --accept-package-agreements
    $scrcpy = Find-Tool 'scrcpy.exe' $null
    $adb    = Find-Tool 'adb.exe'    $null
  }
}
if (-not $scrcpy -or -not $adb) {
  throw 'scrcpy/adb not found. Download the Auto Mirror installer from GitHub Releases (bundled), install scrcpy manually, or set scrcpyPath/adbPath in config.json.'
}
Write-Host "scrcpy: $scrcpy`nadb:    $adb"
if (-not (Test-Path $script:ConfigPath)) { Save-Config $cfg }

# 2. pair phone
if (-not $SkipPair -and @($cfg.devices).Count -eq 0) {
  & (Join-Path $script:Root 'Add-Phone.ps1')
}

# 3. scheduled task (hidden; conhost --headless avoids a stray terminal window on Windows 11)
$ps = Join-Path $script:Root 'AutoMirror.ps1'
$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File `"$ps`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
if (-not $NoStart) {
  Start-ScheduledTask -TaskName $script:TaskName
}

# 4. Start menu shortcut: the normal way to start it again after choosing Quit from the tray menu
if (-not $NoShortcut) {
  $lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Auto Mirror.lnk'
  $sh = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
  $sh.TargetPath = "$env:WINDIR\System32\conhost.exe"
  $sh.Arguments = "--headless schtasks.exe /run /tn $($script:TaskName)"
  $sh.IconLocation = if (Test-Path $script:IconPath) { "$($script:IconPath),0" } else { "$env:WINDIR\System32\imageres.dll,109" }
  $sh.Description = 'Start the Auto Mirror watcher'
  $sh.Save()
}

if (-not $NoStart) {
  Write-Host "Installed. Watcher is running (tray icon). Plug in your phone to test." -ForegroundColor Green
  Write-Host "To start it again after quitting: Start menu > 'Auto Mirror'." -ForegroundColor Green
} else {
  Write-Host "Registered Auto Mirror scheduled task ($($script:TaskName))." -ForegroundColor Green
}
