<#
.SYNOPSIS
  Builds Auto Mirror Windows release artifacts with bundled scrcpy and adb.
.DESCRIPTION
  Downloads the pinned official scrcpy Windows release zip, verifies its SHA-256 hash,
  stages the app scripts and bundled CLI tools, compiles the Inno Setup installer (.exe),
  builds a portable .zip (with an empty local config.json so portable mode keeps state self-contained),
  and writes dist\SHA256SUMS.txt.
#>
param(
  [string]$Version       = '1.0.0',
  [string]$ScrcpyVersion = 'v5.1',
  [string]$ScrcpySha256  = 'c605b06a5875f54dcceecc499dcee0eca0e3102ecfacf738660c12dbcbdc78d4',
  [switch]$SkipPortable
)

$ErrorActionPreference = 'Stop'
$root     = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildDir = Join-Path $root 'build'
$cacheDir = Join-Path $buildDir 'cache'
$stageDir = Join-Path $buildDir 'stage'
$distDir  = Join-Path $root 'dist'
$issPath  = Join-Path $root 'installer\AutoMirror.iss'

# 1. Clean build/dist outputs (preserve download cache)
foreach ($d in @($stageDir, $distDir, (Join-Path $buildDir 'portable'))) {
  if (Test-Path $d) { Remove-Item $d -Recurse -Force }
}
New-Item -ItemType Directory -Path $cacheDir, $stageDir, $distDir -Force | Out-Null

# 2. Download & verify pinned official scrcpy release (includes adb.exe + DLLs + LICENSE.txt)
$zipName = "scrcpy-win64-$ScrcpyVersion.zip"
$zipUrl  = "https://github.com/Genymobile/scrcpy/releases/download/$ScrcpyVersion/$zipName"
$zipPath = Join-Path $cacheDir $zipName

if (Test-Path $zipPath) {
  $existingHash = (Get-FileHash $zipPath -Algorithm SHA256).Hash.ToLower()
  if ($existingHash -ne $ScrcpySha256.ToLower()) {
    Write-Warning "Cached $zipName checksum mismatch; re-downloading..."
    Remove-Item $zipPath -Force
  }
}

if (-not (Test-Path $zipPath)) {
  Write-Host "Downloading $zipUrl ..." -ForegroundColor Cyan
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
}

$actualHash = (Get-FileHash $zipPath -Algorithm SHA256).Hash.ToLower()
if ($actualHash -ne $ScrcpySha256.ToLower()) {
  throw "SHA-256 verification failed for $zipName.`nExpected: $ScrcpySha256`nActual:   $actualHash"
}
Write-Host "Verified $zipName (SHA-256 OK)" -ForegroundColor Green

# 3. Extract scrcpy into stage\tools\scrcpy (strip top-level archive folder)
$extractTmp = Join-Path $buildDir 'scrcpy-extract'
if (Test-Path $extractTmp) { Remove-Item $extractTmp -Recurse -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractTmp)

$innerDir = Get-ChildItem $extractTmp -Directory | Select-Object -First 1
$srcTools = if ($innerDir) { $innerDir.FullName } else { $extractTmp }
$dstTools = Join-Path $stageDir 'tools\scrcpy'
New-Item -ItemType Directory -Path $dstTools -Force | Out-Null
Copy-Item -Path (Join-Path $srcTools '*') -Destination $dstTools -Recurse -Force
Remove-Item $extractTmp -Recurse -Force

if (-not (Test-Path (Join-Path $dstTools 'scrcpy.exe')) -or -not (Test-Path (Join-Path $dstTools 'adb.exe'))) {
  throw 'Extracted scrcpy archive is missing scrcpy.exe or adb.exe.'
}

# 4. Stage Auto Mirror runtime files (never copy personal config.json or logs)
$runtimeFiles = @(
  'AutoMirror.ps1',
  'Common.ps1',
  'Add-Phone.ps1',
  'Status.ps1',
  'Install.ps1',
  'Install.cmd',
  'Uninstall.ps1',
  'README.md'
)
foreach ($f in $runtimeFiles) {
  $src = Join-Path $root $f
  if (-not (Test-Path $src)) { throw "Missing required runtime file: $f" }
  Copy-Item -Path $src -Destination (Join-Path $stageDir $f) -Force
}

$assetsDst = Join-Path $stageDir 'assets'
New-Item -ItemType Directory -Path $assetsDst -Force | Out-Null
foreach ($asset in @('automirror.ico', 'automirror.png', 'automirror.svg', 'scrcpy.png')) {
  $srcAsset = Join-Path $root "assets\$asset"
  if (Test-Path $srcAsset) {
    Copy-Item -Path $srcAsset -Destination (Join-Path $assetsDst $asset) -Force
  }
}

# Sanity guard: ensure no personal config or logs slipped into staging
$forbidden = Get-ChildItem $stageDir -Recurse -Include 'config.json', '*.log', '*.log.old'
if ($forbidden) {
  throw "Forbidden file found in stage directory: $($forbidden.FullName -join ', ')"
}

# 5. Locate Inno Setup compiler (ISCC.exe) and compile installer
$iscc = (Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue).Source
if (-not $iscc) {
  $candidates = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'),
    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
  )
  foreach ($c in $candidates) {
    if ($c -and (Test-Path $c)) { $iscc = $c; break }
  }
}
if (-not $iscc) {
  throw 'Inno Setup 6 (ISCC.exe) not found. Install it via: winget install JRSoftware.InnoSetup'
}

Write-Host "Compiling installer with $iscc ..." -ForegroundColor Cyan
& $iscc "/DMyAppVersion=$Version" "/DStageDir=$stageDir" $issPath
if ($LASTEXITCODE -ne 0) {
  throw "Inno Setup compilation failed with exit code $LASTEXITCODE."
}

$installerPath = Join-Path $distDir "AutoMirror-Setup-$Version.exe"
if (-not (Test-Path $installerPath)) {
  throw "Expected installer not found: $installerPath"
}

# 6. Build portable zip (includes a clean default config.json for self-contained portable mode)
if (-not $SkipPortable) {
  Write-Host 'Building portable zip...' -ForegroundColor Cyan
  $portableRoot = Join-Path $buildDir 'portable\AutoMirror'
  New-Item -ItemType Directory -Path $portableRoot -Force | Out-Null
  Copy-Item -Path (Join-Path $stageDir '*') -Destination $portableRoot -Recurse -Force

  . (Join-Path $root 'Common.ps1')
  $emptyCfg = Get-DefaultConfig
  $emptyCfg | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $portableRoot 'config.json') -Encoding utf8

  $portableZip = Join-Path $distDir "AutoMirror-Portable-$Version-win64.zip"
  [System.IO.Compression.ZipFile]::CreateFromDirectory($portableRoot, $portableZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
}

# 7. Write SHA256SUMS.txt
$sumsPath = Join-Path $distDir 'SHA256SUMS.txt'
$sumLines = Get-ChildItem $distDir -File | Sort-Object Name | ForEach-Object {
  $h = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
  "$h  $($_.Name)"
}
$sumLines | Set-Content -Path $sumsPath -Encoding ascii

Write-Host "`nBuild complete ($Version):" -ForegroundColor Green
Get-ChildItem $distDir -File | Select-Object Name, @{ Name = 'SizeMB'; Expression = { [Math]::Round($_.Length / 1MB, 2) } } | Format-Table -AutoSize
