# Auto Mirror watcher: sits in the tray, opens scrcpy when a configured phone is plugged in by USB.
# Closing the mirror window will not relaunch it until the phone is unplugged and replugged.
# Wireless mirroring is manual only: tray > device > Mirror (wireless).
param([switch]$DumpMenu)   # dev/test: print the tray menu tree and exit
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'Common.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$mutex = New-Object System.Threading.Mutex($false, 'Global\AutoMirrorWatcher')
if (-not $DumpMenu -and -not $mutex.WaitOne(0)) { exit }

$script:cfg        = Get-Config
$script:cfgStamp   = (Get-Item $script:ConfigPath -ErrorAction SilentlyContinue).LastWriteTime
$script:paused     = $false
$script:state      = @{}      # device name -> @{ launched; warned; transport }
$script:adb        = $null
$script:scrcpy     = $null

function Resolve-Tools {
  $script:adb    = Find-Tool 'adb.exe'    $script:cfg.adbPath
  $script:scrcpy = Find-Tool 'scrcpy.exe' $script:cfg.scrcpyPath
}
Resolve-Tools

$script:customIcon = $null
$notify = New-Object System.Windows.Forms.NotifyIcon
if (Test-Path $script:IconPath) {
  try {
    $sz = [System.Windows.Forms.SystemInformation]::SmallIconSize
    $script:customIcon = New-Object System.Drawing.Icon($script:IconPath, $sz)
    $notify.Icon = $script:customIcon
  } catch {
    try {
      $script:customIcon = New-Object System.Drawing.Icon($script:IconPath)
      $notify.Icon = $script:customIcon
    } catch {
      $notify.Icon = [System.Drawing.SystemIcons]::Application
    }
  }
} else {
  $notify.Icon = [System.Drawing.SystemIcons]::Application
}
$notify.Text = 'Auto Mirror'
$notify.Visible = $true
function Show-Toast($title, $text) { try { $notify.ShowBalloonTip(5000, $title, $text, 'Info') } catch {} }

function Get-DeviceName($d) { if ($d.name) { $d.name } else { $d.serial } }

# Setting value for a phone: its own override if present, otherwise the default.
function Get-Effective($d, [string]$key) {
  if ($d -and $null -ne $d.$key) { $d.$key } else { $script:cfg.defaults.$key }
}

# Every setting offered in the tray. Type 'bool' = checkbox; otherwise a list of choices (value, label).
$script:Settings = @(
  @{ Key = 'audio';     Label = 'Sound on PC'; Type = 'bool' },
  @{ Key = 'keyboard';  Label = 'Keyboard'; Options = @(@('uhid', 'Hardware-style (no on-screen keyboard)'), @('', 'Normal (on-screen keyboard shows)')) },
  @{ Key = 'maxFps';    Label = 'Max FPS'; Options = @(@(30, '30'), @(60, '60'), @(90, '90'), @(120, '120')) },
  @{ Key = 'bitrate';   Label = 'Video quality'; Options = @(@('4M', 'Low (4 Mbps)'), @('8M', 'Medium (8 Mbps)'), @('12M', 'High (12 Mbps)'), @('20M', 'Max (20 Mbps)')) },
  @{ Key = 'maxSize';   Label = 'Max resolution'; Options = @(@(0, 'Original'), @(1920, '1920'), @(1280, '1280'), @(1024, '1024')) },
  @{ Key = 'stayAwake'; Label = 'Keep phone awake'; Type = 'bool' },
  @{ Key = 'turnScreenOff';   Label = 'Turn phone screen off'; Type = 'bool' },
  @{ Key = 'alwaysOnTop';     Label = 'Window always on top'; Type = 'bool' },
  @{ Key = 'powerOffOnClose'; Label = 'Turn phone screen off when window closes'; Type = 'bool' }
)

function Set-Setting($target, [string]$key, $value) {
  $target | Add-Member -NotePropertyName $key -NotePropertyValue $value -Force
  Save-Config $script:cfg
  $script:cfgStamp = (Get-Item $script:ConfigPath).LastWriteTime
  Write-Log "Setting $key = '$value'"
}

function Build-ScrcpyArgs($d, $id) {
  $o = $script:cfg.defaults
  $pick = { param($k) Get-Effective $d $k }
  $a = @('--serial', $id, "--window-title=$(Get-DeviceName $d)")
  $v = & $pick 'maxFps';   if ($v) { $a += "--max-fps=$v" }
  $v = & $pick 'bitrate';  if ($v) { $a += "--video-bit-rate=$v" }
  $v = & $pick 'maxSize';  if ($v) { $a += "--max-size=$v" }
  $v = & $pick 'keyboard'; if ($v) { $a += "--keyboard=$v" }
  if (-not (& $pick 'audio')) { $a += '--no-audio' }
  if (& $pick 'stayAwake')       { $a += '--stay-awake' }
  if (& $pick 'turnScreenOff')   { $a += '--turn-screen-off' }
  if (& $pick 'alwaysOnTop')     { $a += '--always-on-top' }
  if (& $pick 'powerOffOnClose') { $a += '--power-off-on-close' }
  $a += @($o.args) | Where-Object { $_ }
  $a += @($d.args) | Where-Object { $_ }
  $a
}

function Start-Mirror($d, $id) {
  $a = Build-ScrcpyArgs $d $id
  $q = ($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
  # conhost --headless: no console window, and detached so scrcpy exiting cannot kill the watcher.
  # Pass SCRCPY_ICON_DIR so the mirrored phone window also uses Auto Mirror's icon.
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'conhost.exe'
  $psi.Arguments = '--headless "' + $script:scrcpy + '" ' + $q
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $assetsDir = Join-Path $script:Root 'assets'
  if (Test-Path (Join-Path $assetsDir 'scrcpy.png')) {
    $psi.EnvironmentVariables['SCRCPY_ICON_DIR'] = $assetsDir
  }
  [void][System.Diagnostics.Process]::Start($psi)
  Write-Log "Started scrcpy for $(Get-DeviceName $d) ($id)"
}

# True if scrcpy is already mirroring this device over any connection (USB or wireless).
function Test-MirrorRunning($d) {
  $ids = @($d.serial, $d.wirelessAddress) | Where-Object { $_ }
  [bool](Get-CimInstance Win32_Process -Filter "Name='scrcpy.exe'" | Where-Object {
    $cl = $_.CommandLine; $ids | Where-Object { $cl -match [regex]::Escape("--serial $_") }
  })
}

# Connection status of a configured phone: wired / wireless flags plus a display label.
function Get-DeviceStatus($d, $devs) {
  $wired = $devs[$d.serial] -eq 'device'
  $wifi  = [bool]$d.wirelessAddress -and $devs[$d.wirelessAddress] -eq 'device'
  $label = if ($wired -and $wifi) { 'Wired + Wireless' }
           elseif ($wired) { 'Wired' }
           elseif ($wifi)  { 'Wireless' }
           elseif ($devs[$d.serial] -eq 'unauthorized') { 'Unauthorized (tap Allow on phone)' }
           else { 'Not connected' }
  [pscustomobject]@{ Wired = $wired; Wifi = $wifi; Label = $label }
}

function Enable-Wireless($d) {
  $usb = $d.serial
  $ip = $null
  foreach ($l in (& $script:adb -s $usb shell ip -f inet addr show wlan0 2>$null)) {
    if ($l -match 'inet (\d+\.\d+\.\d+\.\d+)/') { $ip = $Matches[1] }
  }
  if (-not $ip) { Show-Toast 'Wireless setup failed' 'Connect the phone to Wi-Fi first, and keep it on USB.'; return }
  & $script:adb -s $usb tcpip 5555 | Out-Null
  Start-Sleep 2
  & $script:adb connect "${ip}:5555" | Out-Null
  $d | Add-Member -NotePropertyName wirelessAddress -NotePropertyValue "${ip}:5555" -Force
  Save-Config $script:cfg
  $script:cfgStamp = (Get-Item $script:ConfigPath).LastWriteTime
  Write-Log "Wireless set up for $(Get-DeviceName $d) at ${ip}:5555"
  Show-Toast 'Wireless ready' "You can unplug now. Tray > $(Get-DeviceName $d) > Mirror (wireless) to start it."
}

# Connects (if needed) and opens a wireless mirror.
function Start-WirelessMirror($d) {
  if (-not $d.wirelessAddress) { Show-Toast 'Auto Mirror' 'Set up wireless first (needs the phone on USB once).'; return }
  $addr = $d.wirelessAddress
  if ((Get-AdbDevices $script:adb)[$addr] -ne 'device') {
    & $script:adb connect $addr 2>&1 | Out-Null
    Start-Sleep 1
  }
  if ((Get-AdbDevices $script:adb)[$addr] -ne 'device') {
    Show-Toast 'Wireless connect failed' "Couldn't reach $addr. Same Wi-Fi? If the phone rebooted, set up wireless again over USB."
    return
  }
  if (Test-MirrorRunning $d) { Show-Toast 'Auto Mirror' 'Already mirroring this phone.'; return }
  Start-Mirror $d $addr
}

function Invoke-Tick {
  # hot-reload config
  $stamp = (Get-Item $script:ConfigPath -ErrorAction SilentlyContinue).LastWriteTime
  if ($stamp -ne $script:cfgStamp) {
    try { $script:cfg = Get-Config; $script:cfgStamp = $stamp; Resolve-Tools; Write-Log 'Config reloaded' }
    catch { Write-Log "Config reload failed: $_" }
  }
  if ($script:paused) { return }
  if (-not $script:adb -or -not $script:scrcpy) { return }

  $devs = Get-AdbDevices $script:adb

  foreach ($d in @($script:cfg.devices)) {
    $name = Get-DeviceName $d
    if (-not $script:state[$name]) { $script:state[$name] = @{ launched = $false; warned = $false } }
    $st = $script:state[$name]
    $id = $d.serial                       # auto-mirroring is USB only
    $s  = $devs[$id]
    if ($s -eq 'device') {
      $st.warned = $false
      $t = $script:AdbTransport[$id]
      if (Test-MirrorRunning $d) {
        if (-not $st.transport) { $st.transport = $t }   # adopt a mirror that is already open
      }
      elseif ($st.transport -ne $t) {
        # new connection (first sight or replug): adb's transport id changes on every connect,
        # so this works even if a poll never saw the phone disappear
        Start-Mirror $d $id
        $st.transport = $t
      }
      $st.launched = $true
    } else {
      if ($st.launched) { Write-Log "$name unplugged"; $st.launched = $false }
      $st.transport = $null
      if ($s -eq 'unauthorized' -and -not $st.warned) {
        $st.warned = $true
        Write-Log "$name unauthorized"
        Show-Toast 'Auto Mirror' "Unlock $name and tap Allow on the USB debugging prompt."
      }
    }
  }
  $n = @($script:state.Values | Where-Object { $_.launched }).Count
  $notify.Text = "Auto Mirror: $n plugged in" + $(if ($script:paused) { ' (paused)' } else { '' })
}

# ---- tray menu (rebuilt each time it opens, so device status is current) ----
$menu = New-Object System.Windows.Forms.ContextMenuStrip

function Add-MenuItem($parent, [string]$text, [scriptblock]$action, [bool]$enabled = $true) {
  $i = New-Object System.Windows.Forms.ToolStripMenuItem($text)
  $i.Enabled = $enabled
  if ($action) { $i.add_Click($action) }
  [void]$parent.Add($i)
  $i
}

# Adds one setting (checkbox or choice list) for a phone ($d) or for the defaults ($d = $null).
function Add-SettingItems($items, $target, $isDevice) {
  $d = if ($isDevice) { $target } else { $null }
  foreach ($s in $script:Settings) {
    $key = $s.Key
    $eff = Get-Effective $d $key
    if ($s.Type -eq 'bool') {
      $it = Add-MenuItem $items $s.Label ({ Set-Setting $target $key (-not [bool](Get-Effective $d $key)) }.GetNewClosure())
      $it.Checked = [bool]$eff
    } else {
      $sub = Add-MenuItem $items "$($s.Label)" $null
      foreach ($o in $s.Options) {
        $val = $o[0]
        $it = Add-MenuItem $sub.DropDownItems $o[1] ({ Set-Setting $target $key $val }.GetNewClosure())
        $it.Checked = ("$eff" -eq "$val")
      }
    }
  }
}

function Add-PhoneFromTray {
  if (-not $script:adb) { Show-Toast 'Auto Mirror' 'adb not found. Reinstall Auto Mirror or check config.json.'; return }
  $devs = Get-AdbDevices $script:adb
  $paired = @($script:cfg.devices | ForEach-Object { $_.serial })
  $usb = @($devs.GetEnumerator() | Where-Object { $_.Key -notmatch ':\d+$' -and $_.Key -notmatch '^emulator' -and $paired -notcontains $_.Key })
  $ready = @($usb | Where-Object { $_.Value -eq 'device' })
  if ($ready.Count -eq 0) {
    if (@($usb | Where-Object { $_.Value -eq 'unauthorized' }).Count -gt 0) {
      Show-Toast 'Add phone' 'Unlock the phone and tap Allow on the USB debugging prompt, then try again.'
    } else {
      Show-Toast 'Add phone' 'No new phone found. Plug it in by USB and turn on USB debugging (Developer options).'
    }
    return
  }
  $names = @()
  foreach ($r in $ready) {
    $model = (& $script:adb -s $r.Key shell getprop ro.product.model 2>$null | Out-String).Trim()
    $name = if ($model) { $model } else { $r.Key }
    $script:cfg.devices = @($script:cfg.devices) + [pscustomobject]@{ name = $name; serial = $r.Key }
    $names += $name
    Write-Log "Paired $name ($($r.Key))"
  }
  Save-Config $script:cfg
  $script:cfgStamp = (Get-Item $script:ConfigPath).LastWriteTime
  Show-Toast 'Phone added' ("Paired: " + ($names -join ', ') + '. It will mirror whenever it is plugged in.')
}

# Menu actions live in functions (not inline in click handlers): handler closures cannot see $script: variables.
function Remove-Phone($d) {
  $r = [System.Windows.Forms.MessageBox]::Show("Remove $(Get-DeviceName $d)? It will no longer mirror automatically.", 'Remove phone', 'YesNo', 'Question')
  if ($r -ne 'Yes') { return }
  $script:cfg.devices = @($script:cfg.devices | Where-Object { $_.serial -ne $d.serial })
  Save-Config $script:cfg
  $script:cfgStamp = (Get-Item $script:ConfigPath).LastWriteTime
  $script:state.Remove((Get-DeviceName $d))
  Write-Log "Removed $(Get-DeviceName $d)"
}

function Reset-PhoneSettings($d) {
  foreach ($s in $script:Settings) { $d.PSObject.Properties.Remove($s.Key) }
  Save-Config $script:cfg
  $script:cfgStamp = (Get-Item $script:ConfigPath).LastWriteTime
  Write-Log "Reset settings for $(Get-DeviceName $d)"
}

function Disconnect-Wireless($d) { & $script:adb disconnect $d.wirelessAddress | Out-Null }

function Rename-Phone($d) {
  Add-Type -AssemblyName Microsoft.VisualBasic
  $n = [Microsoft.VisualBasic.Interaction]::InputBox('Name for this phone (also the window title):', 'Rename phone', (Get-DeviceName $d))
  if ($n.Trim()) { Set-Setting $d 'name' $n.Trim() }
}

function Open-LogFile {
  Ensure-DataDir
  if (-not (Test-Path $script:LogPath)) { New-Item -ItemType File -Path $script:LogPath -Force | Out-Null }
  Start-Process notepad.exe $script:LogPath
}

function Open-ConfigFile {
  if (-not (Test-Path $script:ConfigPath)) { Save-Config $script:cfg }
  Start-Process notepad.exe $script:ConfigPath
}

function Build-Menu {
  $menu.Items.Clear()
  $devs = if ($script:adb) { Get-AdbDevices $script:adb } else { @{} }
  $known = @($script:cfg.devices)

  $h = Add-MenuItem $menu.Items 'Phones' $null $false
  $h.Font = New-Object System.Drawing.Font($h.Font, [System.Drawing.FontStyle]::Bold)
  if ($known.Count -eq 0) { [void](Add-MenuItem $menu.Items '  none paired yet' $null $false) }
  foreach ($d in $known) {
    $st = Get-DeviceStatus $d $devs
    $sub = Add-MenuItem $menu.Items "$(Get-DeviceName $d): $($st.Label)" $null
    [void](Add-MenuItem $sub.DropDownItems 'Mirror (USB)' ({ if (-not (Test-MirrorRunning $d)) { Start-Mirror $d $d.serial } }.GetNewClosure()) $st.Wired)
    $wLabel = if ($d.wirelessAddress) { "Mirror (wireless, $($d.wirelessAddress))" } else { 'Mirror (wireless): not set up' }
    [void](Add-MenuItem $sub.DropDownItems $wLabel ({ Start-WirelessMirror $d }.GetNewClosure()) ([bool]$d.wirelessAddress))
    [void]$sub.DropDownItems.Add('-')
    [void](Add-MenuItem $sub.DropDownItems 'Set up wireless (needs USB + same Wi-Fi)' ({ Enable-Wireless $d }.GetNewClosure()) $st.Wired)
    [void](Add-MenuItem $sub.DropDownItems 'Disconnect wireless' ({ Disconnect-Wireless $d }.GetNewClosure()) $st.Wifi)
    [void]$sub.DropDownItems.Add('-')
    $set = Add-MenuItem $sub.DropDownItems 'Settings for this phone' $null
    Add-SettingItems $set.DropDownItems $d $true
    [void]$set.DropDownItems.Add('-')
    [void](Add-MenuItem $set.DropDownItems 'Reset to defaults' ({ Reset-PhoneSettings $d }.GetNewClosure()))
    [void](Add-MenuItem $sub.DropDownItems 'Rename...' ({ Rename-Phone $d }.GetNewClosure()))
    [void](Add-MenuItem $sub.DropDownItems 'Remove phone' ({ Remove-Phone $d }.GetNewClosure()))
  }
  [void](Add-MenuItem $menu.Items 'Add phone (plugged in via USB)' { Add-PhoneFromTray })
  [void]$menu.Items.Add('-')

  $def = Add-MenuItem $menu.Items 'Default settings (all phones)' $null
  Add-SettingItems $def.DropDownItems $script:cfg.defaults $false
  [void]$menu.Items.Add('-')
  $label = if ($script:paused) { 'Resume auto-mirroring' } else { 'Pause auto-mirroring' }
  [void](Add-MenuItem $menu.Items $label {
    $script:paused = -not $script:paused
    Write-Log "Paused = $($script:paused)"
  })
  [void](Add-MenuItem $menu.Items 'Open log'    { Open-LogFile })
  [void](Add-MenuItem $menu.Items 'Open config (advanced)' { Open-ConfigFile })
  [void]$menu.Items.Add('-')
  [void](Add-MenuItem $menu.Items 'Quit (restart from Start menu)' { $notify.Visible = $false; [System.Windows.Forms.Application]::Exit() })
}

$menu.add_Opening({ try { Build-Menu } catch { Write-Log "Menu error: $_" } })
Build-Menu
$notify.ContextMenuStrip = $menu
if ($DumpMenu) {
  function Show-Tree($items, $indent) {
    foreach ($i in $items) {
      if ($i -is [System.Windows.Forms.ToolStripSeparator]) { "$indent---"; continue }
      "$indent$(if ($i.Checked) { '[x] ' })$($i.Text)$(if (-not $i.Enabled) { '  (disabled)' })"
      if ($i.HasDropDownItems) { Show-Tree $i.DropDownItems "$indent    " }
    }
  }
  Show-Tree $menu.Items ''
  $notify.Visible = $false
  if ($script:customIcon) { $script:customIcon.Dispose() }
  exit
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = [Math]::Max(1, [int]$script:cfg.pollSeconds) * 1000
$timer.add_Tick({ try { Invoke-Tick } catch { Write-Log "Tick error: $_" } })
$timer.Start()

Write-Log "Watcher started (pid $PID); adb=$script:adb scrcpy=$script:scrcpy; data=$script:DataDir; devices=$(@($script:cfg.devices).Count)"
if (-not $script:adb -or -not $script:scrcpy) {
  Write-Log 'adb or scrcpy not found. Reinstall Auto Mirror or check config.json.'
  Show-Toast 'Auto Mirror' 'scrcpy/adb not found. Reinstall Auto Mirror or check config.json.'
}
[System.Windows.Forms.Application]::Run()
$notify.Dispose()
if ($script:customIcon) { $script:customIcon.Dispose() }
Write-Log 'Watcher exiting'
