import Foundation
import os

struct MCPToolError: Error {
    let message: String
}

enum MCPToolResult {
    case success(String)
    case failure(String)
    case image(Data, caption: String)

    var payload: JSONObject {
        switch self {
        case .success(let text):
            return ["content": [["type": "text", "text": text]], "isError": false]
        case .failure(let text):
            return ["content": [["type": "text", "text": text]], "isError": true]
        case .image(let data, let caption):
            return [
                "content": [
                    ["type": "image", "data": data.base64EncodedString(), "mimeType": data.first == 0x89 ? "image/png" : "image/jpeg"],
                    ["type": "text", "text": caption]
                ],
                "isError": false
            ]
        }
    }
}

struct MCPArguments {
    let values: JSONObject

    func string(_ key: String) -> String? { values[key] as? String }
    func nonEmptyString(_ key: String) -> String? { values.nonEmptyString(key) }
    func int(_ key: String) -> Int? { values[key] as? Int }
    func double(_ key: String) -> Double? { (values[key] as? NSNumber)?.doubleValue }
    func bool(_ key: String) -> Bool? { values[key] as? Bool }

    func requiredString(_ key: String) throws -> String {
        try required(nonEmptyString(key), key)
    }

    func required<Value>(_ value: Value?, _ key: String) throws -> Value {
        guard let value else { throw MCPToolError(message: "Missing required argument '\(key)'.") }
        return value
    }

    func requiredSlot() throws -> Int { try required(slot(), "slot") }

    func requiredChoice<Choice: RawRepresentable & CaseIterable>(_ type: Choice.Type, _ key: String) throws -> Choice where Choice.RawValue == String {
        let raw = try requiredString(key)
        return try Self.choice(type, raw, key: key)
    }

    func optionalChoice<Choice: RawRepresentable & CaseIterable>(_ type: Choice.Type, _ key: String) throws -> Choice? where Choice.RawValue == String {
        guard let raw = string(key) else { return nil }
        return try Self.choice(type, raw, key: key)
    }

    func slot() throws -> Int? {
        guard let value = int("slot") else { return nil }
        guard PrinterLimits.canvasSlots.contains(value) else { throw MCPToolError(message: "Slot must be 0..3 (A1..A4), got \(value).") }
        return value
    }

    private static func choice<Choice: RawRepresentable & CaseIterable>(_ type: Choice.Type, _ raw: String, key: String) throws -> Choice where Choice.RawValue == String {
        guard let match = Choice(rawValue: raw.lowercased()) else {
            let options = Choice.allCases.map(\.rawValue).joined(separator: ", ")
            throw MCPToolError(message: "Unsupported \(key) '\(raw)'. Use one of: \(options).")
        }
        return match
    }
}

struct MCPTool {
    let name: String
    let description: String
    let inputSchema: JSONObject
    var isIndependent = false
    let handler: (MCPArguments) async throws -> MCPToolResult

    var definition: JSONObject {
        ["name": name, "description": description, "inputSchema": inputSchema]
    }
}

enum Schema {
    static func object(_ properties: [String: JSONObject] = [:], required: [String] = []) -> JSONObject {
        var schema: JSONObject = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return schema
    }

    static func string(_ description: String? = nil, choices: [String]? = nil) -> JSONObject {
        var schema: JSONObject = ["type": "string"]
        if let description { schema["description"] = description }
        if let choices { schema["enum"] = choices }
        return schema
    }

    static func integer(_ description: String? = nil, range: ClosedRange<Int>? = nil) -> JSONObject {
        var schema: JSONObject = ["type": "integer"]
        if let description { schema["description"] = description }
        if let range {
            schema["minimum"] = range.lowerBound
            schema["maximum"] = range.upperBound
        }
        return schema
    }

    static func number(_ description: String) -> JSONObject {
        ["type": "number", "description": description]
    }

    static func boolean(_ description: String? = nil) -> JSONObject {
        var schema: JSONObject = ["type": "boolean"]
        if let description { schema["description"] = description }
        return schema
    }

    static func choices<Choice: RawRepresentable & CaseIterable>(_ type: Choice.Type, _ description: String? = nil) -> JSONObject where Choice.RawValue == String {
        string(description, choices: Choice.allCases.map(\.rawValue))
    }
}

final class MCPServer: @unchecked Sendable {
    private enum ErrorCode {
        static let parse = -32700
        static let invalidRequest = -32600
        static let methodNotFound = -32601
    }

    private static let defaultProtocolVersion = "2024-11-05"

    static var clientConfigurationJSON: String {
        let path = Bundle.main.executablePath ?? "/Applications/3D Print.app/Contents/MacOS/3D Print"
        return """
        {
          "mcpServers": {
            "3dprint": {
              "command": "\(path)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }
    private static let instructions = """
    Everything the 3D Print app does with the Elegoo Centauri Carbon 2. To print a model: prepare_print recommends settings and slices it, \
    render_print_preview shows the result, check_gcode checks it against a CANVAS slot, and upload_and_print_gcode sends and starts it. \
    Ask the user before anything that moves, heats, starts or stops the printer. Then watch get_printer_status: recent_alerts keeps \
    error codes the printer reports only once, and slot_warning tells when another spool is used. Unknown values are null. \
    While the app is open, its printer connection is used.
    """
    private static let handoverInterval: Duration = .seconds(5)

    private let bridge: PrinterBridge
    private let input: FileHandle
    private let output: FileHandle
    private let tools: [MCPTool]
    private let prefersApp: Bool
    private let writing = NSLock()
    private let localCalls = OSAllocatedUnfairLock(initialState: 0)

    init(bridge: PrinterBridge, input: FileHandle = .standardInput, output: FileHandle = .standardOutput, prefersApp: Bool = false) {
        self.bridge = bridge
        self.input = input
        self.output = output
        self.prefersApp = prefersApp
        tools = MCPTools.make(bridge: bridge)
    }

    func run() async {
        let handover = prefersApp ? Task { await releaseWhenAppOpens() } : nil
        await withDiscardingTaskGroup { group in
            for await line in Self.lines(from: input) {
                if isIndependent(line) { group.addTask { await self.handle(line) } } else { await handle(line) }
            }
        }
        handover?.cancel()
        bridge.release()
    }

    private func releaseWhenAppOpens() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.handoverInterval)
            if bridge.isConnected, localCalls.withLock({ $0 == 0 }), MCPSocket.isAppRunning { bridge.release() }
        }
    }

    private func isIndependent(_ line: Data) -> Bool {
        let name = JSON.object(from: line)?.object("params")?.string("name")
        return tools.contains { $0.name == name && $0.isIndependent }
    }

    private func handle(_ line: Data) async {
        guard let message = JSON.object(from: line) else {
            write(failure(id: NSNull(), code: ErrorCode.parse, message: "Parse error"))
            return
        }
        let id = message["id"]
        guard let method = message.string("method") else {
            if let id { write(failure(id: id, code: ErrorCode.invalidRequest, message: "Invalid Request: missing method")) }
            return
        }
        let params = message.object("params") ?? [:]

        switch method {
        case "initialize":
            respond(to: id, with: initializeResult(params))
        case "ping":
            respond(to: id, with: [:])
        case "tools/list":
            respond(to: id, with: ["tools": tools.map(\.definition)])
        case "tools/call":
            guard let id else { return }
            if prefersApp {
                switch await MCPSocket.forward(line) {
                case .answered(let answer):
                    write(answer)
                    return
                case .interrupted:
                    let message = "The 3D Print app closed before it answered. Check get_printer_status before trying again."
                    write(success(id: id, result: MCPToolResult.failure(message).payload))
                    return
                case .appClosed:
                    break
                }
            }
            localCalls.withLock { $0 += 1 }
            write(success(id: id, result: await callTool(params).payload))
            localCalls.withLock { $0 -= 1 }
        case "notifications/initialized", "notifications/cancelled":
            break
        default:
            if let id { write(failure(id: id, code: ErrorCode.methodNotFound, message: "Method not found: \(method)")) }
        }
    }

    private func initializeResult(_ params: JSONObject) -> JSONObject {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return [
            "protocolVersion": params.string("protocolVersion") ?? Self.defaultProtocolVersion,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "3dprint-cc2", "version": version],
            "instructions": Self.instructions
        ]
    }

    private func callTool(_ params: JSONObject) async -> MCPToolResult {
        let name = params.string("name") ?? ""
        guard let tool = tools.first(where: { $0.name == name }) else { return .failure("Unknown tool: \(name)") }
        do {
            return try await tool.handler(MCPArguments(values: params.object("arguments") ?? [:]))
        } catch let error as MCPToolError {
            return .failure(error.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func respond(to id: Any?, with result: JSONObject) {
        guard let id else { return }
        write(success(id: id, result: result))
    }

    private func success(id: Any, result: JSONObject) -> JSONObject {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func failure(id: Any, code: Int, message: String) -> JSONObject {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func write(_ object: JSONObject) {
        guard var data = JSONSerialization.isValidJSONObject(object) ? JSON.data(object) : nil else { return }
        data.append(UInt8(ascii: "\n"))
        write(data)
    }

    private func write(_ data: Data) {
        writing.withLock { try? output.write(contentsOf: data) }
    }

    private static func lines(from input: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            Thread.detachNewThread {
                var buffer = Data()
                while true {
                    let chunk = input.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                        let line = buffer[buffer.startIndex..<newline].filter { $0 != UInt8(ascii: "\r") }
                        buffer.removeSubrange(buffer.startIndex...newline)
                        if !line.isEmpty { continuation.yield(Data(line)) }
                    }
                }
                continuation.finish()
            }
        }
    }
}
