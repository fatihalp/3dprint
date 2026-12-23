# 3D Print

Native macOS app for monitoring and controlling an Elegoo Centauri Carbon 2 over the local network. It includes a live camera view, `.gcode` upload, a menu bar widget and a built-in MCP server for AI assistants.

## Requirements

- macOS 27 or later
- Xcode Command Line Tools (`swiftc`, Swift 6)
- No third-party packages: the app uses system frameworks only (SwiftUI, AppKit, Network, CryptoKit, ImageIO)

## Download

Signed and notarized builds are published as `dist/3D-Print.dmg`. Open the DMG and drag **3D Print.app** into **Applications**.

## Build from Source

```bash
bash build.sh
open "build/3D Print.app"
```

`build.sh` compiles every file under `Sources/` for macOS 27, packages the app and DMG, and signs and notarizes them when the signing identity and notary profile are available. Override them with `SIGN_IDENTITY` and `NOTARY_PROFILE`.

## Setup

- **Printer:** click the Wi-Fi button in the header and enter the printer IP address, serial number and LAN access code (`Settings → Network → LAN Only Mode` on the printer). Nothing is pre-filled. If the printer's IP address changes later, the app and the MCP server find it again by serial number (UDP broadcast on port 52700), save the new address and reconnect. The printer must be on the same subnet as the Mac.
- **Camera:** every camera that connects appears on the camera wall. Double-click a tile to enlarge it (Esc returns), use − / + to change its size, drag tiles to swap them, or hide a camera from its menu; the layout is remembered. The printer's internal camera works out of the box. For external Hikvision, Dahua or custom RTSP cameras, open the camera manager from the camera bar. Camera passwords can also be stored in the macOS Keychain:
  ```bash
  security add-generic-password -U -s filament-camera -a admin -w
  ```
- **Environment overrides:** `PRINTER_IP`, `PRINTER_SN`, `PRINTER_ACCESS_CODE` and `CAMERA_PASSWORD` take precedence over saved settings.

## Architecture

```
Sources/
  main.swift                 entry point: GUI, or MCP server with --mcp
  App/                       AppDelegate, main menu
  Domain/                    models and pure logic: status parser, commands, settings, formatting
  Services/                  MQTT client, file server, camera streaming, process runner
  ViewModels/                printer, upload, camera and console state (@MainActor)
  MCP/                       stdio MCP server, tool definitions, printer bridge
  Views/                     SwiftUI: design system, inspector tabs, camera, console, menu bar
```

- The app and the MCP server share one `CC2Client` and one `PrinterStatus` parser.
- Every printer command is a typed `PrinterCommand`; requests are correlated with the printer's responses, so both the UI and MCP report real confirmation or failure.
- Views are plain SwiftUI over observable view models. Loading states use skeleton placeholders, and the interface follows the system appearance, Reduce Motion and VoiceOver.
- Camera access shells out to `curl` and optionally `ffmpeg`: `curl` provides digest authentication and unbuffered MJPEG streaming without third-party dependencies.

## MCP Server

The app contains a stdio [Model Context Protocol](https://modelcontextprotocol.io) server. Click **MCP** in the app footer to copy this configuration, or add it manually to Claude Desktop, Cursor or any MCP client:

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

Control tools wait for the printer's response and report its confirmation or error. If the printer does not answer in time, the result says so and suggests verifying with `get_printer_status`.

### Tools

| Tool | Purpose |
| --- | --- |
| `get_printer_status` | Live state, print progress, layers, temperatures, fans, position, CANVAS slots, storage and alerts. Unknown values are `null`. |
| `capture_camera_image` | JPEG snapshot from the internal camera (`source: "cc2"`) or a configured external camera (`source: "external"`, optional `camera_name`), with optional `save_path`. |
| `upload_and_print_gcode` | Upload a `.gcode` file over the LAN and optionally start it (`slot` 0–3, `auto_bed_leveling`, `start_immediately`). |
| `control_print_job` | `pause`, `resume`, `stop` or `emergency_stop`. |
| `set_printer_controls` | Nozzle and bed targets, speed mode, light and fan speeds. |
| `move_printer_axes` | `home` axes or `move` X/Y/Z by a distance in millimetres. |
| `manage_canvas_filament` | `refresh`, `load`, `unload`, `edit` or `auto_refill` for the CANVAS unit. |
| `manage_printer_files` | `list`, `start` or `delete` files stored on the printer. |
| `run_printer_calibration` | `auto_level`, `vibration`, `pid` or `self_check`. |
| `configure_printer_connection` | Update and persist printer IP, serial number or access code. |
