# 3D Print

Native macOS app for monitoring and controlling an Elegoo Centauri Carbon 2 over the local network. It previews, slices and prints models without opening ElegooSlicer, shows live cameras, watches prints with AI, can be followed from an iOS or Android phone, and has a menu bar widget and a built-in MCP server for AI assistants.

**[Download for macOS (DMG)](https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg)** · [All releases](https://github.com/fatihalp/3dprint/releases)

![3D Print during a print: live camera, progress, temperatures, fans and filament slots](assets/screenshot.png)

## Features

The app is in Turkish; the screenshots show it during a real print.

### See the print before it starts

Load a model or G-code file, let the app recommend settings, slice it and look through it layer by layer. Walls, infill, supports and brim have their own colors and can be hidden. Time, filament weight and layer count are shown before anything is sent.

![Print tab: layer preview with colored walls, infill and brim, print time and filament weight](assets/screenshot-print.png)

### Filament and control

<table>
  <tr>
    <th width="50%">Backup spools</th>
    <th width="50%">Full control</th>
  </tr>
  <tr>
    <td valign="top">When a spool runs out, the print continues from another slot with the same material, in any color if you like. Without a spare it resumes once the empty slot is filled.</td>
    <td valign="top">Speed, nozzle and bed temperature, light, movement and calibration. What could spoil a running print is locked while it prints.</td>
  </tr>
  <tr>
    <td><img src="assets/screenshot-filament.png" alt="Filament tab: four CANVAS slots and the backup spool switches"></td>
    <td><img src="assets/screenshot-control.png" alt="Control tab: speed, temperatures, light, movement and calibration"></td>
  </tr>
</table>

### Phone and AI watch

Follow a print from your phone through your own relay server, and let Gemini look at the camera for a failed print. It reports and never stops a print. See [Phone and AI Watch](#phone-and-ai-watch-1) for the setup.

<img src="assets/screenshot-watch.png" width="520" alt="Settings for the phone relay and the Gemini AI watch">

### And more

- **Camera wall:** the printer's camera next to Hikvision, Dahua and RTSP cameras
- **Test print:** one click checks the printer with a small part
- **Menu bar widget:** the progress without opening the window
- **MCP server:** AI assistants can prepare, check and follow prints

## Requirements

- macOS 27 or later
- Xcode Command Line Tools (`swiftc`, Swift 6)
- No third-party packages: the app uses system frameworks only (SwiftUI, AppKit, Network, CryptoKit, ImageIO)

## Download

1. Download [**3D-Print.dmg**](https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg) (latest version, signed and notarized, Apple silicon).
2. Open it and drag **3D Print.app** into **Applications**.

Release notes and older versions are on the [Releases](https://github.com/fatihalp/3dprint/releases) page.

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

## Printing a Model

The **Print** (Yazdır) tab takes a `.stl`, `.obj`, `.3mf` (one object) or `.gcode` file:

1. The model appears on the bed. The front right corner (X 246–256, Y 0–20) is kept free.
2. The app recommends settings from the ElegooSlicer profiles, the shape, the filament in the chosen slot and the goal (fast draft, normal, strong), with short reasons.
3. **Slice** (Dilimle) runs the ElegooSlicer command line in the background, so ElegooSlicer must be installed. The layers, time, weight and supports are then shown. The **Bed** (Tabla) row hides the bed, and **From below** (Alttan) shows the underside and the first layer.
4. The G-code is checked for plate type, reserved corner and material before it can be sent. **Print** asks for confirmation, uploads and starts.

### Test Print

**Test print** (Test baskısı) in the Status tab checks the printer with one click and no confirmation, so the bed must be empty. The app slices a small part (base, two towers, a 45° overhang and a bridge, about 15 minutes in PLA) for the CANVAS slot chosen above the button (the active one unless you pick another), turns the light on, enlarges the camera, uploads and starts. It can be cancelled until the start command is sent. While it prints, the card says what to look for in each step and keeps a camera picture of it. The app does not judge the print; you do. The pictures are kept until the card is closed or the app quits.

Heated-bed leveling never runs for a print: the option stays off and every `BED_MESH_CALIBRATE` line is commented out.

**Improve with AI** (Yapay zeka ile iyileştir) uses Apple's on-device model when it is available. Otherwise it uses the installed `claude` command with its own sign-in, and first shows which data leaves the Mac: measurements and settings, never the model file. Answers may only change listed settings within safe limits; anything else is ignored. Without AI the rules still work. This feature needs no API key.

## Phone and AI Watch

Open **Phone and AI watch** (Telefon ve yapay zeka takibi) in the … menu. The Mac has to stay on, in the printer's network, with the app open; it does not fall asleep during a print.

- **Phone:** the iOS and Android app in [`mobile/`](mobile/README.md) shows the camera with the printer's state and the AI's verdict on it, the progress, temperatures and alerts. It works from anywhere without a fixed IP address, through your own relay server in [`relay/`](relay/README.md) (Laravel Reverb). Enter the server's address and setup key once, then scan the QR code with the phone. Camera pictures are uploaded only while a phone is watching, about 3 per second. The phone can only watch. There are no push notifications: the state is shown while the app is open.
- **AI watch:** with a Gemini API key the app lets Gemini look for a failed print, also without the phone app:
  - nothing is checked while the printer heats, homes or is paused;
  - every 2 minutes during the first 15 minutes, and while the first 3 layers take longer (up to 45 minutes);
  - then after 5, 10, 20 and at most every 30 minutes while all is well, about 30 checks in 10 hours;
  - a suspicion is looked at again after one minute and counts as a problem only when the second picture shows it too;
  - errors and dark pictures make the checks rarer, not more frequent.

  It only reports. It never pauses or stops a print. Each check sends one picture and the progress to Google. The key is kept in the macOS Keychain.
- One camera is used for both, the printer's own unless you choose another. Pictures of other cameras are not sent.

## Language

The source is written in English. `Resources/tr.lproj/Localizable.strings` maps the English text to the Turkish interface, the only language that ships. To add a language, create its `.lproj` folder and list it under `CFBundleLocalizations` in `build.sh`.

## Architecture

```
Sources/
  main.swift                 entry point: GUI, or MCP server with --mcp
  App/                       AppDelegate, main menu
  Domain/                    models and pure logic: status parser, commands, settings, formatting
  Services/                  MQTT client, upload and start, slicing, G-code reader, AI, cameras
  ViewModels/                printer, print job, camera and console state (@MainActor)
  MCP/                       stdio MCP server, socket to the running app, tool definitions
  */Remote/                  phone relay and AI watch: check schedule, Gemini, relay client, settings
  Views/                     SwiftUI: design system, inspector tabs, print preview, camera, console, menu bar
relay/                       relay server for the phone (Laravel Reverb)
mobile/                      phone app for iOS and Android (Flutter)
```

- The printer accepts only a few clients. `--mcp` processes ask the open app through a private Unix socket in Application Support and connect on their own only while it is closed. One session keeps working when the app opens or closes, and it gives up its own connection within five seconds of the app opening.
- Files are uploaded with HTTP `PUT /upload` in 1 MiB chunks, then checked against the file list of the printer. A start counts only when the printer confirms it or reports that file as printing.
- The printer sends its status as partial updates. The state stays unknown until a full report arrives.
- The printer names the cause of a pause only once. The app keeps it until the job prints on, also after a restart (`JobMemory`). When the app was closed at that moment the cause is unknown, and it says so.
- When a spool runs out, the printer switches only to a slot whose label (brand, material, name, color) is the same, and labels can be changed only before a print. With **Any color** on, the app therefore gives the other spools of the same material the label of the chosen slot when a print starts, and puts their own labels back after it (`SpareSpools`). If no spare is left, the app resumes the print ten seconds after the empty slot is filled (`RunoutWatch`); it must be open for this.
- The file of a print that is uploaded from this Mac, by the app or over MCP, opens in the Print tab by itself. Prints started elsewhere show the printer's thumbnail.
- The app is always dark. Colours, surfaces and spacing are defined once in `Views/DesignSystem/Theme.swift`; colour is used for state only.
- The speed ratios (0.5x, 1x, 1.3x, 1.6x) are estimates. ElegooSlicer's control page uses them for the first Centauri Carbon and gives none for the Centauri Carbon 2.
- Heated bed leveling cannot be started from the app or over MCP.
- The app and the MCP server share one `CC2Client` and one `PrinterStatus` parser.
- Every printer command is a typed `PrinterCommand`; requests are correlated with the printer's responses, so both the UI and MCP report real confirmation or failure.
- Views are plain SwiftUI over observable view models. Loading states use skeleton placeholders, and the interface follows the system appearance, Reduce Motion and VoiceOver.
- External cameras are read as single pictures, sharpness before frame rate: always the main stream, on Hikvision at the largest size the camera lists, every 2 seconds by default. An enlarged camera can be zoomed up to 8x with a pinch or the magnifier buttons.
- ElegooSlicer runs one job at a time, because copies running side by side mix up each other's settings.
- Camera access shells out to `curl` and optionally `ffmpeg`: `curl` provides digest authentication and unbuffered MJPEG streaming without third-party dependencies.

## MCP Server

The app contains a stdio [Model Context Protocol](https://modelcontextprotocol.io) server. Open **MCP configuration** in the … menu to copy this configuration, or add it manually to Claude Desktop, Cursor or any MCP client:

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

The tools cover everything the app does. Slow work on the Mac (slicing, previews, checks) does not hold back a stop command.

Control tools wait for the printer's response and report its confirmation or error. If the printer does not answer in time, the result says so and suggests verifying with `get_printer_status`.

### Tools

| Tool | Purpose |
| --- | --- |
| `get_printer_status` | Live state, print progress, layers, temperatures, fans, position, CANVAS slots, storage and alerts. `recent_alerts` keeps error codes with their time, because the printer reports them only once; `slot_warning` tells when another spool is used. Unknown values are `null`. |
| `capture_camera_image` | JPEG snapshot from the internal camera (`source: "cc2"`) or a configured external camera (`source: "external"`, optional `camera_name`), with optional `save_path`. |
| `upload_and_print_gcode` | Upload a `.gcode` file over the LAN and optionally start it (`slot` 0–3, `start_immediately`). Refused when the file and the slot hold different materials, unless `allow_material_mismatch` is set. |
| `prepare_print` | Analyse a model (`.stl`, `.obj`, `.3mf`), recommend settings for a `goal` and `slot`, slice it on the Mac and check the G-code. Accepts `turns`, `settings` overrides within the allowed ranges and `use_ai`. Sends nothing to the printer. |
| `render_print_preview` | Picture of a model on the bed, or of a `.gcode` file up to a `layer`, from the front, back, left, right, top or bottom. From the bottom the bed is hidden. |
| `check_gcode` | Time, weight, temperatures, plate side, bed leveling and problems of a `.gcode` file, and whether it matches a `slot`. |
| `show_in_app` | Show a file, layer or tab in the open window, hide line colours or the bed, or report what it shows. |
| `control_print_job` | `pause`, `resume`, `stop` or `emergency_stop`. |
| `set_printer_controls` | Nozzle and bed targets, speed mode, light and fan speeds. |
| `move_printer_axes` | `home` axes or `move` X/Y/Z by a distance in millimetres. |
| `manage_canvas_filament` | `refresh`, `load`, `unload`, `edit` or `auto_refill` for the CANVAS unit. |
| `manage_printer_files` | `list`, `thumbnail`, `start` or `delete` files stored on the printer. |
| `run_printer_calibration` | `vibration`, `pid` or `self_check`. Heated-bed leveling is refused. |
| `configure_printer_connection` | Update and persist printer IP, serial number or access code, or `disconnect`. |
| `manage_cameras` | List, add, change, delete, hide and arrange cameras, and pause or reconnect them. Needs the open app, except `list`. Passwords are entered in the app only. |
| `get_printer_log` | Last messages between the Mac and the printer. |
| `send_raw_printer_command` | Send a printer method by number. Starting a print and bed leveling are refused. |
