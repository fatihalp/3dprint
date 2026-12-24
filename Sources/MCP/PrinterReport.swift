import Foundation

enum PrinterReport {
    static func make(status: PrinterStatus, isConnected: Bool, printerIP: String, lastUpdate: Date?, note: String?) -> JSONObject {
        let live = isConnected && status.hasTelemetry
        let null: Any = NSNull()

        func value(_ candidate: Any?) -> Any { live ? (candidate ?? null) : null }
        func rounded(_ number: Double?, places: Double) -> Any? { number.map { ($0 * places).rounded() / places } }

        var report: JSONObject = [
            "printer_name": value(status.printerName),
            "model": live ? (status.modelName ?? "Elegoo Centauri Carbon 2") : "Elegoo Centauri Carbon 2",
            "firmware_version": value(status.firmwareVersion),
            "printer_ip": printerIP,
            "connected": isConnected,
            "has_live_telemetry": live,
            "status_complete": live && status.hasSnapshot,
            "state": (isConnected ? status.phase.label : PrinterPhase.offline.label).lowercased(),
            "has_active_job": live && status.hasActiveJob,
            "progress_percent": value(status.progress),
            "filename": value(status.filename),
            "current_layer": value(status.currentLayer),
            "total_layer": value(status.totalLayer),
            "elapsed_seconds": value(status.elapsedSeconds),
            "remaining_seconds": value(status.remainingSeconds),
            "temperatures": [
                "nozzle_c": value(rounded(status.nozzleTemperature, places: 10)),
                "nozzle_target_c": value(rounded(status.nozzleTarget, places: 10)),
                "bed_c": value(rounded(status.bedTemperature, places: 10)),
                "bed_target_c": value(rounded(status.bedTarget, places: 10)),
                "chamber_c": value(rounded(status.chamberTemperature, places: 10))
            ],
            "position": [
                "x": value(rounded(status.position.x, places: 100)),
                "y": value(rounded(status.position.y, places: 100)),
                "z": value(rounded(status.position.z, places: 100))
            ],
            "speed_mode": value(status.speedLabel?.lowercased()),
            "fans_percent": [
                "model": value(status.fans.model),
                "aux": value(status.fans.aux),
                "case": value(status.fans.chassis)
            ],
            "overhead_light_on": value(status.isLightOn),
            "canvas": canvas(status, live: live),
            "storage": [
                "total_bytes": value(status.diskTotalBytes),
                "free_bytes": value(status.diskFreeBytes)
            ],
            "pause_reason": value(status.pauseReason),
            "exceptions": live ? status.alerts : null,
            "exception_details": live ? status.alerts.map { "\($0): \(PrinterAlert.describe($0))" } : null,
            "last_update_iso8601": live ? (lastUpdate.map { ISO8601DateFormatter().string(from: $0) } ?? null) : null
        ]
        if let note, !note.isEmpty { report["connection_note"] = note }
        return report
    }

    static func canvas(_ status: PrinterStatus, live: Bool = true) -> JSONObject {
        let null: Any = NSNull()
        return [
            "active_tray_id": live ? (status.activeTrayID ?? null) : null,
            "auto_refill": live ? (status.autoRefill ?? null) : null,
            "slots": live ? status.slots.map(slot) : null
        ]
    }

    static func files(_ files: [PrinterFile]?, status: PrinterStatus) -> JSONObject {
        let null: Any = NSNull()
        return [
            "files": files?.map { file -> JSONObject in
                var entry: JSONObject = ["name": file.name]
                if let size = file.sizeBytes { entry["size_bytes"] = size }
                return entry
            } ?? null,
            "disk_total_bytes": status.diskTotalBytes ?? null,
            "disk_free_bytes": status.diskFreeBytes ?? null
        ]
    }

    private static func slot(_ slot: FilamentSlot) -> JSONObject {
        func text(_ value: String) -> Any { value.isEmpty ? NSNull() : value }
        var entry: JSONObject = [
            "slot_index": slot.id,
            "slot_number": slot.id + 1,
            "label": "A\(slot.id + 1)",
            "brand": text(slot.brand),
            "filament_type": text(slot.filamentType),
            "material": text(slot.material),
            "color_hex": text(slot.colorHex),
            "active": slot.isActive,
            "empty": slot.isEmpty
        ]
        if let minimum = slot.minTemperature { entry["min_temp_c"] = minimum }
        if let maximum = slot.maxTemperature { entry["max_temp_c"] = maximum }
        return entry
    }
}
