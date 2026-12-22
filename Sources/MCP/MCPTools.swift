import Foundation

enum MCPTools {
    static func make(bridge: PrinterBridge) -> [MCPTool] {
        [
            statusTool(bridge),
            cameraTool(bridge),
            uploadTool(bridge),
            jobTool(bridge),
            controlsTool(bridge),
            motionTool(bridge),
            canvasTool(bridge),
            filesTool(bridge),
            calibrationTool(bridge),
            connectionTool(bridge)
        ]
    }

    private static func outcome(_ result: OperationResult) -> MCPToolResult {
        result.isSuccess ? .success(result.message) : .failure(result.message)
    }

    private static func printOptions(_ arguments: MCPArguments) throws -> PrintOptions {
        PrintOptions(slot: try arguments.slot() ?? 0, autoBedLeveling: arguments.bool("auto_bed_leveling") ?? false)
    }

    private static func statusTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "get_printer_status",
            description: "Get live status of the Elegoo Centauri Carbon 2 over LAN. Returns null for any metric not received live from the printer.",
            inputSchema: Schema.object(["refresh": Schema.boolean("Request a fresh status and CANVAS packet before returning (default: true).")])
        ) { arguments in
            .success(JSON.string(await bridge.statusReport(refresh: arguments.bool("refresh") ?? true), pretty: true))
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

    private static func uploadTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "upload_and_print_gcode",
            description: "Upload a local .gcode file to the printer over LAN and optionally start printing on a chosen CANVAS tray.",
            inputSchema: Schema.object([
                "file_path": Schema.string("Absolute path to the .gcode file on this Mac."),
                "start_immediately": Schema.boolean("Start printing right after uploading (default: true)."),
                "slot": Schema.integer("CANVAS slot index: 0=A1, 1=A2, 2=A3, 3=A4 (default: 0).", range: PrinterLimits.canvasSlots),
                "auto_bed_leveling": Schema.boolean("Run auto bed leveling before starting the print (default: false).")
            ], required: ["file_path"])
        ) { arguments in
            outcome(await bridge.uploadAndPrint(
                path: try arguments.requiredString("file_path"),
                startImmediately: arguments.bool("start_immediately") ?? true,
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
            description: "List local files and storage capacity, start printing an existing local file, or delete a local file.",
            inputSchema: Schema.object([
                "action": Schema.choices(FileAction.self),
                "filename": Schema.string("File name on printer storage for 'start' or 'delete'."),
                "slot": Schema.integer("CANVAS slot (0..3) for 'start' (default: 0).", range: PrinterLimits.canvasSlots),
                "auto_bed_leveling": Schema.boolean("Auto bed leveling for 'start' (default: false).")
            ], required: ["action"])
        ) { arguments in
            switch try arguments.requiredChoice(FileAction.self, "action") {
            case .list:
                return outcome(await bridge.listFiles())
            case .start:
                return outcome(await bridge.startFile(try arguments.requiredString("filename"), options: try printOptions(arguments)))
            case .delete:
                return outcome(await bridge.deleteFile(try arguments.requiredString("filename")))
            }
        }
    }

    private static func calibrationTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "run_printer_calibration",
            description: "Run a built-in calibration routine: auto_level, vibration, pid, or self_check.",
            inputSchema: Schema.object(["kind": Schema.choices(Calibration.self)], required: ["kind"])
        ) { arguments in
            outcome(await bridge.calibrate(try arguments.requiredChoice(Calibration.self, "kind")))
        }
    }

    private static func connectionTool(_ bridge: PrinterBridge) -> MCPTool {
        MCPTool(
            name: "configure_printer_connection",
            description: "Update and save the printer LAN IP, serial number, or LAN access code (shared with the desktop app) and reconnect.",
            inputSchema: Schema.object([
                "printer_ip": Schema.string(),
                "printer_sn": Schema.string(),
                "access_code": Schema.string()
            ])
        ) { arguments in
            let report = await bridge.configure(
                ip: arguments.string("printer_ip"),
                serialNumber: arguments.string("printer_sn"),
                accessCode: arguments.string("access_code")
            )
            return .success(JSON.string(report, pretty: true))
        }
    }
}
