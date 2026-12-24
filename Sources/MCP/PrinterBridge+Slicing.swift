import Foundation

extension PrinterBridge {
    func preparePrint(path: String, goal: PrintGoal, slot: Int, turns: [Axis], overrides: JSONObject, usesAI: Bool) async -> OperationResult {
        _ = await connectIfNeeded()
        let tray = state.withLock { $0.status.slot(slot) }
        do {
            let model = turns.reduce(try await ModelLoader.load(Self.file(path))) { $0.rotated(about: $1) }
            let geometry = ModelAnalyzer.analyze(model)
            let filament = SlicerProfiles.filament(for: tray)
            let advice = PrintAdvisor.recommend(for: geometry, filament: filament, goal: goal)
            var (settings, rejected) = advice.settings.merging(overrides, filament: filament, geometry: geometry)
            var note: String?
            if usesAI {
                let advised = await askAI(about: settings, geometry: geometry, filament: filament, goal: goal)
                settings = advised.settings
                rejected += advised.rejected
                note = advised.reason
            }
            let sliced = try await Slicer.slice(model, settings: settings, filament: filament, goal: goal)
            return .success(JSON.string([
                "gcode_path": sliced.url.path,
                "geometry": geometry.report,
                "filament_profile": filament.name,
                "settings": settings.report,
                "allowed_settings": PrintSettings.allowedReport(for: filament),
                "reasons": advice.reasons,
                "ai_note": note ?? NSNull(),
                "ignored_overrides": rejected,
                "minutes": sliced.report.seconds / 60,
                "grams": sliced.report.grams,
                "layers": sliced.report.layers.count,
                "problems": sliced.report.problems
            ] as JSONObject, pretty: true))
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func askAI(about settings: PrintSettings, geometry: ModelGeometry, filament: FilamentPreset, goal: PrintGoal) async -> AISuggestion {
        guard let provider = PrintAI.available() else {
            return AISuggestion(settings: settings, reason: String(localized: "No AI is available on this Mac."), rejected: [])
        }
        do {
            let question = PrintAI.question(geometry: geometry, filament: filament, goal: goal, settings: settings, report: nil)
            let answer = try await PrintAI.answer(to: question, from: provider)
            return try PrintAI.suggestion(from: answer, current: settings, filament: filament, geometry: geometry)
        } catch {
            return AISuggestion(settings: settings, reason: PrintAI.explain(error), rejected: [])
        }
    }

    func checkGcode(path: String, slot: Int?) async throws -> JSONObject {
        let report = try GcodeReader.read(Self.file(path))
        let null: Any = NSNull()
        var result: JSONObject = [
            "minutes": report.seconds / 60,
            "grams": report.grams,
            "layers": report.layers.count,
            "material": report.material ?? null,
            "plate": report.plate ?? null,
            "nozzle_c": report.nozzleTemperature ?? null,
            "bed_c": report.bedTemperature ?? null,
            "layer_height": report.layerHeight ?? null,
            "walls": report.walls ?? null,
            "infill": report.infill ?? null,
            "support": report.hasSupport,
            "bed_leveling": report.hasActiveLeveling ? "in the file; switched off on upload" : "off",
            "problems": report.problems
        ]
        if let slot {
            if let error = await connectIfNeeded() {
                result["slot_check"] = error
            } else {
                await refreshStatusAndCanvas()
                let status = state.withLock { $0.status }
                result["slot_check"] = report.mismatch(with: status.slot(slot)) ?? "ok"
                result["start_blocker"] = status.startBlocker ?? null
            }
        }
        return result
    }

    func renderPreview(path: String, layer: Int?, turns: [Axis], angle: PreviewAngle, savePath: String?) async throws -> (data: Data, caption: String) {
        let url = Self.file(path)
        var model: Model?
        var layers: [PathLayer] = []
        var caption = url.lastPathComponent
        if url.pathExtension.lowercased() == "gcode" {
            let all = try GcodeReader.read(url).layers
            guard !all.isEmpty else { throw OperationError(message: "The file has no print paths.") }
            layers = Array(all.prefix((layer ?? all.count).clamped(to: 1...all.count)))
            caption += ", layer \(layers.count) of \(all.count). "
                + PathKind.allCases.map { "\($0.title): \($0.colorName)" }.joined(separator: ", ") + "."
        } else {
            let loaded = turns.reduce(try await ModelLoader.load(url)) { $0.rotated(about: $1) }
            model = (try? Slicer.placed(loaded, brim: 0)) ?? loaded
            let size = ModelAnalyzer.analyze(loaded).size
            caption += String(format: ", %.0f × %.0f × %.0f mm.", size.x, size.y, size.z)
        }
        let data = try await PreviewSnapshot.jpeg(model: model, layers: layers, angle: angle)
        return (data, caption + Self.save(data, to: savePath))
    }
}
