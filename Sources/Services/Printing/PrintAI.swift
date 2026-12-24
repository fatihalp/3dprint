import Foundation
import FoundationModels

struct AISuggestion: Sendable {
    let settings: PrintSettings
    let reason: String
    let rejected: [String]
}

enum PrintAI {
    enum Provider: Equatable {
        case onDevice
        case claude(path: String)

        var title: String {
            switch self {
            case .onDevice: return String(localized: "Apple Intelligence (on this Mac)")
            case .claude: return String(localized: "Claude (cloud)")
            }
        }

        var isCloud: Bool { self != .onDevice }
    }

    private static let claudePaths = [
        NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"
    ]
    private static var answerLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }
    private static var instructions: String { """
    You tune 3D print settings for an Elegoo Centauri Carbon 2 with a 0.4 mm nozzle. You get the part's measurements, \
    the material, the goal and the current settings. Change only what clearly helps the goal and stay inside the allowed ranges. \
    Answer with one JSON object and nothing else: {"settings": {only the changed keys}, "reason": "one or two short sentences in \(answerLanguage)"}.
    """ }

    static func available() -> Provider? {
        if case .available = SystemLanguageModel.default.availability { return .onDevice }
        return claudePaths.first { FileManager.default.isExecutableFile(atPath: $0) }.map { .claude(path: $0) }
    }

    static func question(geometry: ModelGeometry, filament: FilamentPreset, goal: PrintGoal, settings: PrintSettings, report: GcodeReport?) -> String {
        var body: JSONObject = [
            "part": geometry.report,
            "material": filament.material,
            "max_flow_mm3_s": filament.maximumFlow,
            "goal": goal.rawValue,
            "settings": settings.report,
            "allowed": PrintSettings.allowedReport(for: filament)
        ]
        if let report { body["sliced"] = ["minutes": report.seconds / 60, "grams": report.grams] }
        return JSON.string(body, pretty: true)
    }

    static func answer(to question: String, from provider: Provider) async throws -> String {
        switch provider {
        case .onDevice:
            return try await LanguageModelSession(instructions: instructions).respond(to: question).content
        case .claude(let path):
            let data = try await ProcessRunner.run(path, arguments: [
                "-p", "--model", "sonnet", "--output-format", "text", "--tools", "", "--strict-mcp-config",
                "--setting-sources", "", "--no-session-persistence", "--system-prompt", instructions
            ], input: Data(question.utf8), directory: FileManager.default.temporaryDirectory)
            return String(decoding: data, as: UTF8.self)
        }
    }

    static func explain(_ error: Error) -> String {
        if let failure = error as? ProcessFailure, failure.diagnostics.localizedCaseInsensitiveContains("not logged in") {
            return String(localized: "Claude is not signed in: run claude once in Terminal and sign in.")
        }
        return String(localized: "The AI did not answer.")
    }

    static func suggestion(from answer: String, current: PrintSettings, filament: FilamentPreset, geometry: ModelGeometry) throws -> AISuggestion {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end,
              let json = JSON.object(from: String(answer[start...end])), let values = json.object("settings") else {
            throw OperationError(message: String(localized: "The AI's answer could not be understood."))
        }
        let (settings, rejected) = current.merging(values, filament: filament, geometry: geometry)
        return AISuggestion(settings: settings, reason: json.string("reason") ?? "", rejected: rejected)
    }
}
