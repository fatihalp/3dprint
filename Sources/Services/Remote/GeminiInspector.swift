import Foundation

/// Asks Gemini whether the print in a camera picture looks healthy.
struct GeminiInspector: Sendable {
    static let defaultModel = "gemini-3.8-flash"
    private static let endpoint = "https://generativelanguage.googleapis.com/v1beta/models/"
    private static let noteLimit = 200

    struct Moment: Sendable {
        let printedSeconds: Int
        let layer: Int?
        let totalLayers: Int?
        let progress: Int?
    }

    let apiKey: String
    let model: String

    func inspect(_ jpeg: Data, at moment: Moment) async throws -> (verdict: WatchVerdict, note: String) {
        guard let name = model.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))),
              let url = URL(string: Self.endpoint + name + ":generateContent"), let body = JSON.data(Self.body(jpeg, moment)) else {
            throw OperationError(message: String(localized: "The Gemini model name is not valid."))
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw OperationError(message: Self.explain(status, data)) }
        return try Self.answer(from: data)
    }

    private static func body(_ jpeg: Data, _ moment: Moment) -> JSONObject {
        [
            "systemInstruction": ["parts": [["text": instructions]]],
            "contents": [["role": "user", "parts": [
                ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]],
                ["text": describe(moment)]
            ]]],
            "generationConfig": [
                "thinkingConfig": ["thinkingLevel": "LOW"],
                "responseFormat": ["text": ["mimeType": "APPLICATION_JSON", "schema": [
                    "type": "object",
                    "properties": [
                        "verdict": ["type": "string", "enum": ["ok", "problem", "unclear"]],
                        "note": ["type": "string"]
                    ],
                    "required": ["verdict", "note"]
                ] as JSONObject]]
            ] as JSONObject
        ]
    }

    private static var instructions: String { """
    You watch an FDM 3D printer (Elegoo Centauri Carbon 2, closed chamber) through a camera and look for a failed print. \
    Failures are: spaghetti or loose strands, a part that came off the bed or moved, corners lifting off the bed, shifted layers, \
    a blob of plastic around the nozzle, or no plastic coming out although layers were printed. \
    Supports, brims, purge lines, a purge tower, infill, reflections and thin single strings are normal. \
    Answer "problem" only when a failure is visible, "unclear" when the picture is too dark, blurred or blocked to judge, otherwise "ok". \
    The note is one short sentence in \(PrintAI.answerLanguage) for the owner: what you see, without technical detail.
    """ }

    private static func describe(_ moment: Moment) -> String {
        var parts = ["Printing for \(moment.printedSeconds / 60) minutes"]
        if let layer = moment.layer { parts.append("layer \(layer)" + (moment.totalLayers.map { " of \($0)" } ?? "")) }
        if let progress = moment.progress { parts.append("\(progress)% done") }
        return parts.joined(separator: ", ") + "."
    }

    static func answer(from data: Data) throws -> (verdict: WatchVerdict, note: String) {
        let parts = JSON.object(from: data)?.objects("candidates")?.first?.object("content")?.objects("parts") ?? []
        let text = parts.filter { $0.bool("thought") != true }.compactMap { $0.string("text") }.joined()
        guard let answer = JSON.object(from: text), let verdict = answer.string("verdict").flatMap(WatchVerdict.init) else {
            throw OperationError(message: String(localized: "Gemini's answer could not be understood."))
        }
        return (verdict, String((answer.string("note") ?? "").prefix(noteLimit)))
    }

    private static func explain(_ status: Int, _ data: Data) -> String {
        let message = JSON.object(from: data)?.object("error")?.string("message") ?? ""
        switch status {
        case 401, 403: return String(localized: "Gemini refused the API key.")
        case 400 where message.localizedCaseInsensitiveContains("api key"): return String(localized: "Gemini refused the API key.")
        case 404: return String(localized: "Gemini does not know this model.")
        case 429: return String(localized: "The Gemini usage limit is reached.")
        default: return String(localized: "Gemini did not answer (\(status)).")
        }
    }
}
