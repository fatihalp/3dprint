# 3D Print

Native macOS desktop application for monitoring and controlling an Elegoo Centauri Carbon 2 over LAN, with live IP camera viewing and `.gcode` upload.

## Download

Prebuilt and signed with **VISIOSOFT TEKNOLOJI ANONIM SIRKETI** Developer ID:

- `dist/3D-Print.dmg`

Open the DMG and drag **3D Print.app** into **Applications**.

## Build from Source

Requires macOS 13+ with Xcode Command Line Tools (`swiftc`):

```bash
bash build.sh
open "build/3D Print.app"
```

## Setup

- **External Camera:** Store the camera password once in the macOS Keychain:
  ```bash
  security add-generic-password -U -s filament-camera -a admin -w
  ```
- **Printer LAN Control:** Click the Wi-Fi icon in the header and enter the printer IP, serial number, and LAN Access Code (`Settings → Network → LAN Only Mode / Access Code`).
