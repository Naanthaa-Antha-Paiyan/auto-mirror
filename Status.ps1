# Quick health check.
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')
$cfg = Get-Config
$adb = Find-Tool 'adb.exe' $cfg.adbPath
$scr = Find-Tool 'scrcpy.exe' $cfg.scrcpyPath
function Row($ok, $label, $detail) { Write-Host ("[{0}] {1} {2}" -f $(if ($ok) { 'OK' } else { '!!' }), $label, $detail) -ForegroundColor $(if ($ok) { 'Green' } else { 'Red' }) }

Row ([bool]$scr) 'scrcpy' $scr
Row ([bool]$adb) 'adb   ' $adb
Row (Test-Path $script:ConfigPath) 'Config' $script:ConfigPath
$task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
Row ([bool]$task) 'Scheduled task' $(if ($task) { $task.State } else { 'not installed (run Install.ps1 or the installer)' })
$w = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'AutoMirror\.ps1' }
Row ([bool]$w) 'Watcher running' $(if ($w) { "pid $($w.ProcessId)" } else { '' })
if ($adb) {
  $devs = Get-AdbDevices $adb
  foreach ($d in @($cfg.devices)) {
    $s = $devs[$d.serial]; if (-not $s -and $d.wirelessAddress) { $s = $devs[$d.wirelessAddress] }
    Row ($s -eq 'device') "Phone '$($d.name)'" $(if ($s) { $s } else { 'not connected' })
  }
  if (@($cfg.devices).Count -eq 0) { Row $false 'Paired phones' 'none (run Add-Phone.ps1 or tray > Add phone)' }
}
if (Test-Path $script:LogPath) { Write-Host "`nLast log lines ($($script:LogPath)):"; Get-Content $script:LogPath -Tail 5 }
