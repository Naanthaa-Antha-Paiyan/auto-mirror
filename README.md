<p align="left">
  <img src="assets/automirror.png" width="72" height="72" alt="Auto Mirror icon" />
</p>

# Auto Mirror

Plug in your Android phone and its screen opens on your Windows PC automatically, using [scrcpy](https://github.com/Genymobile/scrcpy). No clicks, no terminal windows.

- **Ready out of the box** — the installer bundles `scrcpy` and `adb`, no extra downloads needed
- Runs silently from the system tray, starts at logon
- Only mirrors phones you've paired (matched by serial number)
- Close the mirror window and it stays closed until you replug
- Optional manual wireless mirroring from the tray
- Multiple phones, per-phone options, config reloads live

## Install (Recommended)

1. Download **`AutoMirror-Setup-<version>.exe`** from the [latest release](https://github.com/Naanthaa-Antha-Paiyan/auto-mirror/releases/latest).
2. Run the installer (no admin rights needed — installs per-user to `%LOCALAPPDATA%\Programs\AutoMirror`).
3. Leave **Start Auto Mirror at logon** checked (and optionally **Pair a phone now**).
4. Plug in your phone with **USB debugging** enabled and tap **Allow** on the phone (tick *Always allow*).

> **SmartScreen notice:** Because releases are currently unsigned, Windows SmartScreen may show *"Windows protected your PC"*. Click **More info → Run anyway**. You can verify file integrity against `SHA256SUMS.txt` attached to each release.

### Portable zip

Prefer not to install? Download **`AutoMirror-Portable-<version>-win64.zip`** from [Releases](https://github.com/Naanthaa-Antha-Paiyan/auto-mirror/releases/latest), extract it anywhere permanent, and double-click `Install.cmd`. The portable zip includes a local `config.json`, so all settings and logs stay inside the extracted folder.

### From source

1. Clone this repository somewhere permanent.
2. Plug in your phone and unlock it.
3. Double-click **`Install.cmd`** (or run `powershell -ExecutionPolicy Bypass -File .\Install.ps1`). The script auto-detects `tools\`, `PATH`, or installs `scrcpy` via `winget`.

## Requirements

- Windows 10/11 (x64), PowerShell 5.1 (built in)
- Android phone with **USB debugging** on  
  (*Settings → About phone → tap Build number 7 times → Developer options → USB debugging*)

## Tray menu

Everything can be done from the tray icon (it may be under the `^` overflow). You never need to edit files.

- **Phones**: each paired phone is listed with live status (**Wired**, **Wireless**, **Wired + Wireless**, **Not connected**). Its submenu has:
  - *Mirror (USB)* / *Mirror (wireless)*
  - *Set up wireless* (phone on USB + same Wi-Fi) / *Disconnect wireless*
  - *Settings for this phone*: overrides just for that phone (sound, keyboard, FPS, video quality, resolution, keep awake, screen off, always on top). *Reset to defaults* clears them.
  - *Rename...* and *Remove phone*
- **Add phone (plugged in via USB)**: pairs any new phone that is plugged in and authorized.
- **Default settings (all phones)**: the same settings, applied to every phone unless it has its own.
- **Pause auto-mirroring**, **Open log**, **Open config (advanced)**
- **Quit**: stops the watcher. Start it again from **Start menu → Auto Mirror** (it also starts at next logon).

Settings apply the next time a mirror opens, not to one that is already running.

## Wireless

Wireless is manual on purpose: plugging in the cable opens the mirror automatically, but unplugging never starts a wireless one. Phone and PC on the same Wi-Fi, phone on USB once: tray → your phone → *Set up wireless*. After that, use tray → your phone → *Mirror (wireless)* whenever you want it. If the phone reboots, repeat the setup over USB.

## Configuration file (advanced)

The tray menu edits `config.json` for you. Changes apply within a couple of seconds.

- **Installed mode:** `%APPDATA%\AutoMirror\config.json` and `automirror.log` (preserved across upgrades and uninstalls).
- **Portable mode:** if a `config.json` exists next to `AutoMirror.ps1`, that folder is used for both config and logs.

```json
{
  "scrcpyPath": "",
  "adbPath": "",
  "pollSeconds": 2,
  "defaults": {
    "args": [],
    "audio": true,
    "keyboard": "uhid",
    "maxFps": 60,
    "bitrate": "12M",
    "maxSize": 0,
    "stayAwake": true,
    "turnScreenOff": false,
    "alwaysOnTop": false,
    "powerOffOnClose": false
  },
  "devices": [
    { "name": "My Phone", "serial": "ABC123XYZ", "audio": false }
  ]
}
```

- `scrcpyPath` / `adbPath`: leave empty to auto-detect (bundled `tools\` first, then `PATH`, `C:\platform-tools`, `C:\scrcpy`, and WinGet).
- Any key under `defaults` can be overridden per device (as `audio` is above).
- `keyboard`: `"uhid"` makes typing act like a physical keyboard, so the on-screen keyboard doesn't pop up. `""` turns it off.
- `args`: extra raw [scrcpy options](https://github.com/Genymobile/scrcpy#features) not in the menu (e.g. `--crop`). A device can have its own `args`.

## Checking it works

```powershell
.\Status.ps1
```

Shows whether `scrcpy`, `adb`, config, the scheduled task, the watcher, and each phone are healthy, plus recent log lines.

## Building & releasing

Releases are built automatically by GitHub Actions whenever a `v*` tag is pushed (see [`.github/workflows/release.yml`](.github/workflows/release.yml)). To build locally (requires [Inno Setup 6](https://jrsoftware.org/isinfo.php)):

```powershell
.\build.ps1 -Version 1.0.0
```

This downloads the pinned official `scrcpy` Windows release (verifying its SHA-256 checksum), stages the runtime files + `tools\scrcpy\`, and outputs:

- `dist\AutoMirror-Setup-1.0.0.exe`
- `dist\AutoMirror-Portable-1.0.0-win64.zip`
- `dist\SHA256SUMS.txt`

## Troubleshooting

- **Nothing opens**: run `Status.ps1`. If the phone says `unauthorized`, unlock it and tap Allow. If it says `not connected`, try another cable or port (some cables are charge-only).
- **Phone has a generic serial** (e.g. `0123456789ABCDEF`): some cheap phones report this. It works, but any other phone reporting the same serial would also trigger mirroring.
- **Muffled or quiet audio**: set `"audio": false` for that phone. The sound then plays from the phone.
- **Tray icon missing**: check the overflow `^`. Make sure the task is running: `Get-ScheduledTask AutoMirrorWatcher`.

## Uninstall

- **Installed via `.exe`:** use **Windows Settings → Apps → Installed apps → Auto Mirror → Uninstall**.
- **Installed via script / portable:** run `.\Uninstall.ps1`, then delete the folder.

Your settings in `%APPDATA%\AutoMirror\` are preserved unless you delete that folder manually.

## Security note

USB debugging gives a trusted computer broad control over the phone. Only tick *Always allow* on PCs you own, and turn USB debugging off if you don't need it. The scripts here do not send any data off your machine.

## Credits

Built on [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile (Apache 2.0) and Android `adb` (Apache 2.0). Official unmodified release binaries and their license notice (`tools\scrcpy\LICENSE.txt`) are bundled in release builds. This project is not affiliated with Genymobile or Google.
