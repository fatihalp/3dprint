import Foundation

enum MCPTools {
    static func make(bridge: PrinterBridge) -> [MCPTool] {
        [
            statusTool(bridge),
            cameraTool(bridge),
            prepareTool(bridge),
            previewTool(bridge),
            checkTool(bridge),
            appTool(bridge),
            uploadTool(bridge),
            jobTool(bridge),
            controlsTool(bridge),
            motionTool(bridge),
            canvasTool(bridge),
            filesTool(bridge),
            calibrationTool(bridge),
            connectionTool(bridge),
            camerasTool(bridge),
            logTool(bridge),
            rawTool(bridge)
        ]
    }

    private static func outcome(_ result: OperationResult) -> MCPToolResult {
        result.isSuccess ? .success(result.message) : .failure(result.message)
    }

    private static func printOptions(_ arguments: MCPArguments) throws -> PrintOptions {
        PrintOptions(slot: try arguments.slot() ?? 0)
    }

    private static func statusTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "get_printer_status",
            description: "Get live status of the Elegoo Centauri Carbon 2 over LAN. Returns null for any metric not received live from the printer. While status_complete is false, null means not received yet, not idle. recent_alerts lists the last error codes with their time.",
            inputSchema: Schema.object([
                "refresh": Schema.boolean("Request a fresh status and CANVAS packet before returning (default: true)."),
                "include_raw": Schema.boolean("Add the printer's own last full status packet (default: false).")
            ])
        ) { arguments in
            .success(JSON.string(await bridge.statusReport(
                refresh: arguments.bool("refresh") ?? true,
                includeRaw: arguments.bool("include_raw") ?? false
            ), pretty: true))
        }
    }

    private static func cameraTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "capture_camera_image",
            description: "Capture a live JPEG image from the external IP camera or the CC2 internal camera, returned as an MCP image content block.",
            inputSchema: Schema.object([
                "source": Schema.choices(CameraSource.self, "'external' (default) uses the active configured camera, 'cc2' the printer's internal webcam."),
                "camera_name": Schema.string("Name of a specific camera configured in the Camera Manager."),
                "save_path": Schema.string("Absolute file path to also save the JPEG on disk.")
            ])
        ) { arguments in
            let request = CaptureRequest(
                source: try arguments.optionalChoice(CameraSource.self, "source") ?? .external,
                cameraName: arguments.string("camera_name"),
                savePath: arguments.string("save_path")
            )
            let capture = try await bridge.captureImage(request)
            return .image(capture.data, caption: capture.caption)
        }
    }

    private static func prepareTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "prepare_print",
            description: "Analyse a model, recommend settings for the Centauri Carbon 2, slice it with ElegooSlicer in the background and check the G-code. Nothing is sent to the printer. Call it again with 'settings' to try your own values; they are limited to the returned allowed_settings.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to an STL, OBJ or 3MF model on this Mac."),
                "goal": Schema.choices(PrintGoal.self, "draft (fast), normal (default) or strong."),
                "slot": Schema.integer("CANVAS slot whose material is used: 0=A1 … 3=A4 (default: 0).", range: PrinterLimits.canvasSlots),
                "turns": turnsSchema,
                "settings": ["type": "object", "description": "Optional overrides, for example {\"wall_loops\": 4}."],
                "use_ai": Schema.boolean("Let the app's own AI adjust the settings (default: false). Uses Apple's on-device model, or the user's Claude account, which then receives measurements and settings but no file.")
            ], required: ["file_path"]),
            isIndependent: true
        ) { arguments in
            outcome(await bridge.preparePrint(
                path: try arguments.requiredString("file_path"),
                goal: try arguments.optionalChoice(PrintGoal.self, "goal") ?? .normal,
                slot: try arguments.slot() ?? 0,
                turns: try turns(arguments),
                overrides: arguments.values.object("settings") ?? [:],
                usesAI: arguments.bool("use_ai") ?? false
            ))
        }
    }

    private static func uploadTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "upload_and_print_gcode",
            description: "Upload a local .gcode file to the printer over LAN, check that it arrived and optionally start it on a chosen CANVAS tray. Heated bed leveling always stays off. Starting is refused when the file fails its safety check or its material differs from the tray.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to the .gcode file on this Mac."),
                "start_immediately": Schema.boolean("Start printing right after uploading (default: true)."),
                "slot": Schema.integer("CANVAS slot index: 0=A1, 1=A2, 2=A3, 3=A4 (default: 0).", range: PrinterLimits.canvasSlots),
                "allow_material_mismatch": Schema.boolean("Start even when the tray reports another material (default: false).")
            ], required: ["file_path"])
        ) { arguments in
            outcome(await bridge.uploadAndPrint(
                path: try arguments.requiredString("file_path"),
                startImmediately: arguments.bool("start_immediately") ?? true,
                allowMismatch: arguments.bool("allow_material_mismatch") ?? false,
                options: try printOptions(arguments)
            ))
        }
    }

    private static func jobTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "control_print_job",
            description: "Pause, resume, stop, or emergency-stop the printer.",
            inputSchema: Schema.object(["action": Schema.choices(JobAction.self, "Action to perform.")], required: ["action"])
        ) { arguments in
            outcome(await bridge.controlJob(try arguments.requiredChoice(JobAction.self, "action")))
        }
    }

    private static func controlsTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "set_printer_controls",
            description: "Adjust nozzle/bed temperatures, print speed mode, overhead light, and cooling fan speeds.",
            inputSchema: Schema.object([
                "nozzle_temp": Schema.integer(range: PrinterLimits.nozzleTemperature),
                "bed_temp": Schema.integer(range: PrinterLimits.bedTemperature),
                "speed_mode": Schema.string(choices: SpeedMode.allCases.map { $0.label.lowercased() }),
                "light_on": Schema.boolean(),
                "model_fan_pct": Schema.integer(range: PrinterLimits.fanPercent),
                "aux_fan_pct": Schema.integer(range: PrinterLimits.fanPercent),
                "case_fan_pct": Schema.integer(range: PrinterLimits.fanPercent)
            ])
        ) { arguments in
            var speed: SpeedMode?
            if let name = arguments.string("speed_mode") {
                guard let mode = SpeedMode(name: name) else { throw MCPToolError(message: "Invalid speed_mode '\(name)'.") }
                speed = mode
            }
            return outcome(await bridge.applyControls(ControlChanges(
                nozzle: arguments.int("nozzle_temp"),
                bed: arguments.int("bed_temp"),
                speed: speed,
                light: arguments.bool("light_on"),
                modelFan: arguments.int("model_fan_pct"),
                auxFan: arguments.int("aux_fan_pct"),
                caseFan: arguments.int("case_fan_pct")
            )))
        }
    }

    private static func motionTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "move_printer_axes",
            description: "Home axes or jog a single X/Y/Z axis by a distance in mm.",
            inputSchema: Schema.object([
                "action": Schema.choices(AxisAction.self),
                "axes": Schema.string("For home: x, y, z, xy or xyz (default xyz). For move: x, y or z."),
                "distance": Schema.number("Distance in mm for 'move' (positive or negative).")
            ], required: ["action"])
        ) { arguments in
            let axes = (arguments.string("axes") ?? "").lowercased()
            switch try arguments.requiredChoice(AxisAction.self, "action") {
            case .home:
                let target = axes.isEmpty ? "xyz" : axes
                guard ["x", "y", "z", "xy", "xyz"].contains(target) else {
                    throw MCPToolError(message: "Invalid axes '\(target)'. Use x, y, z, xy, or xyz.")
                }
                return outcome(await bridge.home(axes: target))
            case .move:
                guard let axis = Axis(rawValue: axes) else {
                    throw MCPToolError(message: "For move, specify a single axis: 'x', 'y', or 'z'.")
                }
                return outcome(await bridge.move(axis, by: try arguments.requiredDouble("distance")))
            }
        }
    }

    private static func canvasTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "manage_canvas_filament",
            description: "Control the 4-slot CANVAS filament system: refresh status, load or unload a slot, edit slot filament metadata, or toggle auto-refill.",
            inputSchema: Schema.object([
                "action": Schema.choices(CanvasAction.self),
                "slot": Schema.integer("Slot index: 0=A1, 1=A2, 2=A3, 3=A4.", range: PrinterLimits.canvasSlots),
                "brand": Schema.string("Brand for 'edit' (e.g. ELEGOO)."),
                "filament_type": Schema.string("Material type for 'edit' (e.g. PLA, PETG, ABS, TPU)."),
                "filament_name": Schema.string("Display name for 'edit'."),
                "color_hex": Schema.string("Hex color for 'edit' (e.g. #16803C)."),
                "min_temp": Schema.integer("Minimum nozzle temperature in °C for 'edit'."),
                "max_temp": Schema.integer("Maximum nozzle temperature in °C for 'edit'."),
                "auto_refill": Schema.boolean("Enable or disable auto-refill for 'auto_refill'.")
            ], required: ["action"])
        ) { arguments in
            switch try arguments.requiredChoice(CanvasAction.self, "action") {
            case .refresh:
                return outcome(await bridge.refreshCanvas())
            case .load:
                return outcome(await bridge.loadFilament(slot: try arguments.slot(required: true) ?? 0))
            case .unload:
                return outcome(await bridge.unloadFilament(slot: try arguments.slot(required: true) ?? 0))
            case .edit:
                let slot = try arguments.slot(required: true) ?? 0
                let type = arguments.string("filament_type").flatMap { $0.isEmpty ? nil : $0 } ?? FilamentProfile.defaultType
                let profile = FilamentProfile(
                    brand: arguments.string("brand").flatMap { $0.isEmpty ? nil : $0 } ?? FilamentProfile.defaultBrand,
                    type: type,
                    name: arguments.string("filament_name").flatMap { $0.isEmpty ? nil : $0 } ?? type,
                    colorHex: arguments.string("color_hex") ?? FilamentProfile.defaultColorHex,
                    minTemperature: arguments.int("min_temp") ?? FilamentProfile.defaultMinTemperature,
                    maxTemperature: arguments.int("max_temp") ?? FilamentProfile.defaultMaxTemperature
                )
                return outcome(await bridge.editFilament(slot: slot, profile: profile))
            case .autoRefill:
                guard let enabled = arguments.bool("auto_refill") else {
                    throw MCPToolError(message: "Specify boolean 'auto_refill' (true or false).")
                }
                return outcome(await bridge.setAutoRefill(enabled))
            }
        }
    }

    private static func filesTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "manage_printer_files",
            description: "List local files and storage capacity, show the picture of a file, start printing an existing local file, or delete a local file.",
            inputSchema: Schema.object([
                "action": Schema.choices(FileAction.self),
                "filename": Schema.string("File name on printer storage for 'thumbnail', 'start' or 'delete'."),
                "slot": Schema.integer("CANVAS slot (0..3) for 'start' (default: 0).", range: PrinterLimits.canvasSlots)
            ], required: ["action"])
        ) { arguments in
            switch try arguments.requiredChoice(FileAction.self, "action") {
            case .list:
                return outcome(await bridge.listFiles())
            case .start:
                return outcome(await bridge.startFile(try arguments.requiredString("filename"), options: try printOptions(arguments)))
            case .thumbnail:
                let name = try arguments.requiredString("filename")
                return .image(try await bridge.thumbnail(of: name), caption: name)
            case .delete:
                return outcome(await bridge.deleteFile(try arguments.requiredString("filename")))
            }
        }
    }

    private static func calibrationTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "run_printer_calibration",
            description: "Run a built-in calibration routine: vibration, pid, or self_check. Heated bed leveling is not available.",
            inputSchema: Schema.object(["kind": Schema.choices(Calibration.self)], required: ["kind"])
        ) { arguments in
            outcome(await bridge.calibrate(try arguments.requiredChoice(Calibration.self, "kind")))
        }
    }

    private static func connectionTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "configure_printer_connection",
            description: "Update and save the printer LAN IP, serial number, or LAN access code (shared with the desktop app) and reconnect, or disconnect to free the printer for another program.",
            inputSchema: Schema.object([
                "action": Schema.string("connect (default) or disconnect.", choices: ["connect", "disconnect"]),
                "printer_ip": Schema.string(),
                "printer_sn": Schema.string(),
                "access_code": Schema.string()
            ])
        ) { arguments in
            if arguments.string("action") == "disconnect" { return outcome(await bridge.disconnect()) }
            let report = await bridge.configure(
                ip: arguments.string("printer_ip"),
                serialNumber: arguments.string("printer_sn"),
                accessCode: arguments.string("access_code")
            )
            return .success(JSON.string(report, pretty: true))
        }
    }

    private static var turnsSchema: JSONObject { [
        "type": "array", "items": Schema.choices(Axis.self),
        "description": "Quarter turns of the model before placing it, for example [\"x\"] or [\"x\", \"z\"]."
    ] }

    private static func turns(_ arguments: MCPArguments) throws -> [Axis] {
        guard let value = arguments.values["turns"] else { return [] }
        guard let names = value as? [String], case let axes = names.compactMap(Axis.init), axes.count == names.count else {
            throw MCPToolError(message: "turns must be a list of x, y or z.")
        }
        return axes
    }

    private static func previewTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "render_print_preview",
            description: "Picture of a model on the bed, or of a sliced .gcode file up to a layer with walls, infill and support in colours. The red corner of the bed must stay free. Nothing is sent to the printer.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to an STL, OBJ, 3MF or .gcode file."),
                "layer": Schema.integer("Last visible layer of a .gcode file (default: all)."),
                "angle": Schema.choices(PreviewAngle.self, "Side to look from (default: front)."),
                "turns": turnsSchema,
                "save_path": Schema.string("Absolute file path to also save the JPEG on disk.")
            ], required: ["file_path"]),
            isIndependent: true
        ) { arguments in
            let picture = try await bridge.renderPreview(
                path: try arguments.requiredString("file_path"),
                layer: arguments.int("layer"),
                turns: try turns(arguments),
                angle: try arguments.optionalChoice(PreviewAngle.self, "angle") ?? .front,
                savePath: arguments.string("save_path")
            )
            return .image(picture.data, caption: picture.caption)
        }
    }

    private static func checkTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "check_gcode",
            description: "Read a .gcode file: time, weight, temperatures, plate side, support, bed leveling and problems. With a slot it also compares the material with the spool and tells whether the printer can start.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to the .gcode file."),
                "slot": Schema.integer("CANVAS slot to compare with: 0=A1 … 3=A4.", range: PrinterLimits.canvasSlots)
            ], required: ["file_path"]),
            isIndependent: true
        ) { arguments in
            .success(JSON.string(try await bridge.checkGcode(path: try arguments.requiredString("file_path"), slot: try arguments.slot()), pretty: true))
        }
    }

    private static func appTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "show_in_app",
            description: "Show a model, a .gcode file, a layer or a tab in the open 3D Print window, so the user can look at it and print it there. Without arguments it reports what the window shows.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to an STL, OBJ, 3MF or .gcode file."),
                "layer": Schema.integer("Last visible layer of a sliced file."),
                "hide": Schema.string("Comma-separated line colours to hide in the sliced preview: \(PathKind.allCases.map(\.colorName).joined(separator: ", ")). An empty text shows all."),
                "slot": Schema.integer("CANVAS slot to select: 0=A1 … 3=A4.", range: PrinterLimits.canvasSlots),
                "tab": Schema.string(choices: tabs.keys.sorted())
            ]),
            isIndependent: true
        ) { arguments in
            let tab = try arguments.string("tab").map { name -> InspectorTab in
                guard let tab = tabs[name] else { throw MCPToolError(message: "tab must be one of: \(tabs.keys.sorted().joined(separator: ", ")).") }
                return tab
            }
            return .success(try await bridge.showInApp(
                path: arguments.string("file_path"), layer: arguments.int("layer"),
                hidden: arguments.string("hide").map { names in Set(PathKind.allCases.filter { names.contains($0.colorName) }) },
                slot: try arguments.slot(), tab: tab
            ))
        }
    }

    private static let tabs: [String: InspectorTab] = ["status": .status, "print": .print, "filament": .filament, "controls": .controls]

    private static func camerasTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "manage_cameras",
            description: "List the cameras of the app, add, change or delete one, and arrange the camera wall. Everything but list needs the open app. Passwords are entered in the app only.",
            inputSchema: Schema.object([
                "action": Schema.choices(CameraAction.self, "save adds or changes a camera; focus enlarges one; wall shows all; settings changes refresh_seconds and fill_frame."),
                "name": Schema.string("Camera name."),
                "other_name": Schema.string("Second camera for 'swap'."),
                "new_name": Schema.string("New name for 'save'."),
                "brand": Schema.string(choices: CameraBrand.allCases.filter { $0 != .customRTSP }.map(\.rawValue)),
                "host": Schema.string("IP address for 'save'."),
                "port": Schema.integer(),
                "username": Schema.string(),
                "channel": Schema.integer(),
                "size": Schema.choices(CameraTileSize.self, "For 'resize'; without a name it applies to all."),
                "refresh_seconds": Schema.number("0.5, 1, 2, 5 or 10."),
                "fill_frame": Schema.boolean()
            ], required: ["action"])
        ) { arguments in
            let brand = try arguments.string("brand").map { name -> CameraBrand in
                guard let brand = CameraBrand(rawValue: name), brand != .customRTSP else {
                    throw MCPToolError(message: "Unsupported brand '\(name)'. Add custom RTSP cameras in the app.")
                }
                return brand
            }
            return .success(try await bridge.cameras(try arguments.requiredChoice(CameraAction.self, "action"), CameraRequest(
                name: arguments.string("name"),
                otherName: arguments.string("other_name"),
                newName: arguments.string("new_name"),
                brand: brand,
                host: arguments.string("host"),
                port: arguments.int("port"),
                username: arguments.string("username"),
                channel: arguments.int("channel"),
                size: try arguments.optionalChoice(CameraTileSize.self, "size"),
                refreshSeconds: arguments.double("refresh_seconds"),
                fillsFrame: arguments.bool("fill_frame")
            )))
        }
    }

    private static func logTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "get_printer_log",
            description: "Last messages between this Mac and the printer, as in the app's console.",
            inputSchema: Schema.object([
                "limit": Schema.integer("Number of messages (default: 30).", range: 1...300),
                "contains": Schema.string("Only messages with this text.")
            ])
        ) { arguments in
            let log = bridge.log(limit: (arguments.int("limit") ?? 30).clamped(to: 1...300), containing: arguments.string("contains"))
            return .success(log.isEmpty ? "No messages." : log)
        }
    }

    private static func rawTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "send_raw_printer_command",
            description: "Send a printer method by number, as in the app's console, and return the answer. For diagnosis; prefer the other tools. Starting a print and heated bed leveling are refused.",
            inputSchema: Schema.object([
                "method": Schema.integer("Method number, for example 1002 (status)."),
                "params": ["type": "object", "description": "Parameters of the method (default: none)."]
            ], required: ["method"])
        ) { arguments in
            guard let method = arguments.int("method") else { throw MCPToolError(message: "Missing required argument: method") }
            return outcome(await bridge.sendRaw(method: method, params: arguments.values.object("params") ?? [:]))
        }
    }
}
