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

## MCP Server (AI Assistant Integration)

3D Print includes a built-in stdio **Model Context Protocol (MCP)** server (`--mcp`) so AI assistants (Claude Desktop, Cursor, Antigravity, etc.) can monitor prints, capture live camera images, and upload/start `.gcode` prints.

Add this to your AI client's MCP configuration (or click **MCP** in the app's bottom-right footer to copy it):

```json
{
  "mcpServers": {
    "3dprint": {
      "command": "/Applications/3D Print.app/Contents/MacOS/3D Print",
      "args": ["--mcp"]
    }
  }
}
```

### Available MCP Tools
- `get_printer_status` — Live-only printer state (`null` when offline/unknown), active print progress, layers, temperatures, fans, position, 4-slot CANVAS status, storage, and alerts.
- `capture_camera_image` — Capture a live JPEG snapshot from the external IP camera (`source: "external"`) or CC2 internal camera (`source: "cc2"`), returned directly as an MCP image block (with optional `save_path`).
- `upload_and_print_gcode` — Upload a `.gcode` file over LAN and optionally start printing on a chosen 4-slot CANVAS tray (`slot: 0..3`, `auto_bed_leveling`, `start_immediately`).
- `control_print_job` — `pause`, `resume`, `stop`, or `emergency_stop`.
- `set_printer_controls` — Adjust nozzle/bed target temperatures, speed mode, overhead light, and cooling fan speeds.
- `move_printer_axes` — Home axes (`1026`) or jog X/Y/Z in mm (`1027`).
- `manage_canvas_filament` — Control the 4-slot CANVAS unit: `refresh` (`2005`), `load` (`2001`), `unload` (`2002`), `edit` (`2003`), and `auto_refill` (`2004`).
- `manage_printer_files` — `list` (`1044`/`1048`), `start` (`1020`), or `delete` (`1047`) local files on the printer.
- `run_printer_calibration` — Run `auto_level` (`1032`), `vibration` (`1033`), `pid` (`1034`), or `self_check` (`1035`).
- `configure_printer_connection` — Update and persist printer IP, serial number, or LAN access code.
