# Pairs a phone: detects the USB-connected device and saves it to config.json.
# Run again to add more phones.  Usage: .\Add-Phone.ps1 [-Name "My Phone"]
param([string]$Name)
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')

$cfg = Get-Config
$adb = Find-Tool 'adb.exe' $cfg.adbPath
if (-not $adb) { Write-Error 'adb not found. Reinstall Auto Mirror or run Install.ps1 first.'; exit 1 }

Write-Host 'On the phone: Settings > About phone > tap "Build number" 7 times,' -ForegroundColor Cyan
Write-Host 'then Developer options > turn on USB debugging. Plug in via USB and unlock the screen.' -ForegroundColor Cyan

$serial = $null
for ($i = 0; $i -lt 60 -and -not $serial; $i++) {
  $devs = Get-AdbDevices $adb
  $usb = @($devs.GetEnumerator() | Where-Object { $_.Key -notmatch ':\d+$' -and $_.Key -notmatch '^emulator' })
  $ready = @($usb | Where-Object { $_.Value -eq 'device' })
  $pending = @($usb | Where-Object { $_.Value -eq 'unauthorized' })
  if ($ready.Count -gt 1) { Write-Error "Several phones connected ($($ready.Key -join ', ')). Plug in one at a time."; exit 1 }
  if ($ready.Count -eq 1) { $serial = $ready[0].Key; break }
  if ($pending.Count -gt 0) { Write-Host 'Tap "Allow" on the phone (tick "Always allow from this computer")...' }
  else { Write-Host 'Waiting for a phone...' }
  Start-Sleep 2
}
if (-not $serial) { Write-Error 'No authorized phone found within 2 minutes.'; exit 1 }

$model = (& $adb -s $serial shell getprop ro.product.model 2>$null | Out-String).Trim()
if (-not $Name) { $Name = if ($model) { $model } else { $serial } }

if (@($cfg.devices | Where-Object { $_.serial -eq $serial }).Count -gt 0) {
  Write-Host "Already paired: $Name ($serial)"
  exit 0
}
if (Test-GenericSerial $serial) {
  Write-Warning "This phone reports a generic serial ($serial). Any other phone reporting the same serial would also trigger mirroring."
}
$cfg.devices = @($cfg.devices) + [pscustomobject]@{ name = $Name; serial = $serial }
Save-Config $cfg
Write-Host "Paired: $Name ($serial)" -ForegroundColor Green
Write-Host "Saved to: $($script:ConfigPath)"
