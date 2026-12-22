# Shared helpers, dot-sourced by the other scripts. Not meant to be run directly.
$script:AppName    = 'Auto Mirror'
$script:Root       = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:IconPath   = Join-Path $script:Root 'assets\automirror.ico'
$script:TaskName   = 'AutoMirrorWatcher'

# Keep writable data in %APPDATA%\AutoMirror so upgrades never wipe paired phones/settings.
# Portable mode: if a config.json already sits beside the scripts, store data there instead.
$localConfig = Join-Path $script:Root 'config.json'
if (Test-Path $localConfig) {
  $script:DataDir = $script:Root
} else {
  $script:DataDir = Join-Path $env:APPDATA 'AutoMirror'
}
$script:ConfigPath = Join-Path $script:DataDir 'config.json'
$script:LogPath    = Join-Path $script:DataDir 'automirror.log'

function Ensure-DataDir {
  if (-not (Test-Path $script:DataDir)) {
    New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
  }
}

function Write-Log([string]$Message) {
  try {
    Ensure-DataDir
    if ((Test-Path $script:LogPath) -and (Get-Item $script:LogPath).Length -gt 512KB) {
      Move-Item $script:LogPath "$($script:LogPath).old" -Force
    }
    "$(Get-Date -Format 's') $Message" | Add-Content -Path $script:LogPath
  } catch {}
}

function Get-DefaultConfig {
  [pscustomobject]@{
    scrcpyPath  = ''
    adbPath     = ''
    pollSeconds = 2
    defaults    = [pscustomobject]@{
      args            = @()          # any extra raw scrcpy options
      audio           = $true
      keyboard        = 'uhid'
      maxFps          = 60
      bitrate         = '12M'
      maxSize         = 0            # 0 = original resolution
      stayAwake       = $true
      turnScreenOff   = $false
      alwaysOnTop     = $false
      powerOffOnClose = $false
    }
    devices     = @()
  }
}

# Fills in settings missing from older config files, moving known flags out of defaults.args.
function Update-ConfigSchema($c) {
  $def = (Get-DefaultConfig).defaults
  if (-not $c.defaults) { $c | Add-Member -NotePropertyName defaults -NotePropertyValue $def -Force; return $c }
  $rest = @()
  foreach ($x in @($c.defaults.args)) {
    if     ($x -match '^--max-fps=(\d+)$')        { if ($null -eq $c.defaults.maxFps)    { $c.defaults | Add-Member maxFps ([int]$Matches[1]) -Force } }
    elseif ($x -match '^--video-bit-rate=(\S+)$') { if ($null -eq $c.defaults.bitrate)   { $c.defaults | Add-Member bitrate $Matches[1] -Force } }
    elseif ($x -match '^--max-size=(\d+)$')       { if ($null -eq $c.defaults.maxSize)   { $c.defaults | Add-Member maxSize ([int]$Matches[1]) -Force } }
    elseif ($x -eq '--stay-awake')                { if ($null -eq $c.defaults.stayAwake) { $c.defaults | Add-Member stayAwake $true -Force } }
    elseif ($x) { $rest += $x }
  }
  $c.defaults | Add-Member args $rest -Force
  foreach ($p in $def.PSObject.Properties) {
    if ($null -eq $c.defaults.($p.Name)) { $c.defaults | Add-Member $p.Name $p.Value -Force }
  }
  $c
}

function Get-Config {
  if (-not (Test-Path $script:ConfigPath)) { return Get-DefaultConfig }
  Update-ConfigSchema (Get-Content $script:ConfigPath -Raw | ConvertFrom-Json)
}

function Save-Config($Config) {
  Ensure-DataDir
  $Config | ConvertTo-Json -Depth 6 | Set-Content $script:ConfigPath -Encoding utf8
}

function Find-Tool([string]$Exe, [string]$Configured) {
  # 1. Explicit path from config.json
  if ($Configured -and (Test-Path $Configured)) { return $Configured }

  # 2. Bundled tools\ folder (preferred so scrcpy and adb versions always match)
  $bundled = Join-Path $script:Root 'tools'
  if (Test-Path $bundled) {
    $hit = Get-ChildItem $bundled -Filter $Exe -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }

  # 3. PATH
  $cmd = Get-Command $Exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  # 4. Common manual install locations
  $dirs = @(
    'C:\platform-tools', 'C:\scrcpy', "$env:ProgramFiles\scrcpy", "$env:USERPROFILE\scrcpy"
  )
  foreach ($d in $dirs) {
    if (Test-Path $d) {
      $hit = Get-ChildItem $d -Filter $Exe -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($hit) { return $hit.FullName }
    }
  }

  # 5. WinGet packages
  $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
  if (Test-Path $wg) {
    $hit = Get-ChildItem $wg -Filter $Exe -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
  }
  return $null
}

# Returns @{ id = state } for every device adb lists. Also fills $script:AdbTransport (id -> transport id,
# which changes on every (re)connect, so a replug is detectable even if a poll misses the gap).
function Get-AdbDevices([string]$Adb) {
  $map = @{}
  $script:AdbTransport = @{}
  foreach ($l in (& $Adb devices -l 2>$null)) {
    if ($l -match '^(\S+)\s+(device|unauthorized|offline)\b(.*)$') {
      $map[$Matches[1]] = $Matches[2]
      $rest = $Matches[3]; $id = $Matches[1]
      if ($rest -match 'transport_id:(\d+)') { $tid = $Matches[1]; $script:AdbTransport[$id] = $tid }
    }
  }
  $map
}

function Test-GenericSerial([string]$Serial) {
  $Serial -match '^(0123456789ABCDEF|1234567890|123456789|unknown|0000000000)' -or $Serial.Length -lt 6
}
