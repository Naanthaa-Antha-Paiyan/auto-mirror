param([switch]$Quiet)
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')

Stop-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction SilentlyContinue

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'AutoMirror\.ps1' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

# Stop bundled adb/scrcpy processes so upgrades and uninstalls never hit locked files.
$toolsDir = Join-Path $script:Root 'tools'
if (Test-Path $toolsDir) {
  Get-CimInstance Win32_Process -Filter "Name='adb.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($toolsDir, [System.StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object {
      try { & $_.ExecutablePath kill-server 2>$null | Out-Null } catch {}
      Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
  Get-CimInstance Win32_Process -Filter "Name='scrcpy.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($toolsDir, [System.StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

Remove-Item (Join-Path ([Environment]::GetFolderPath('Programs')) 'Auto Mirror.lnk') -ErrorAction SilentlyContinue

if (-not $Quiet) {
  Write-Host 'Removed the scheduled task and stopped Auto Mirror.'
  Write-Host "Your settings and logs remain at: $($script:DataDir)"
}
