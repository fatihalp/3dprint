import Foundation

struct CommandRecord: Identifiable, Equatable {
    enum Outcome: Equatable {
        case pending
        case succeeded(latencyMs: Int)
        case failed(code: Int, message: String, latencyMs: Int)
        case timedOut
    }

    let id: Int
    let method: Int
    let label: String
    let requestJSON: String
    let sentAt: Date
    var outcome = Outcome.pending
    var responseJSON: String?

    var badgeText: String {
        switch outcome {
        case .pending: return String(localized: "Waiting")
        case .succeeded(let latency): return String(localized: "OK · \(latency) ms")
        case .failed(let code, _, let latency): return String(localized: "Error \(String(code)) · \(latency) ms")
        case .timedOut: return String(localized: "No answer")
        }
    }
}

@MainActor
final class CommandConsole: ObservableObject {
    private static let recordLimit = 100
    private static let trafficLimit = 300
    private static let trimSlack = 50

    @Published private(set) var records: [CommandRecord] = []
    @Published private(set) var traffic: [TrafficEntry] = []
    @Published private(set) var latestStatusPayload = ""

    func begin(_ record: CommandRecord) {
        records.append(record)
        Self.trim(&records, limit: Self.recordLimit)
    }

    func finish(_ id: Int, with response: RPCResponse) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let latency = max(1, Int(Date().timeIntervalSince(records[index].sentAt) * 1000))
        records[index].responseJSON = response.prettyJSON
        records[index].outcome = response.isSuccess
            ? .succeeded(latencyMs: latency)
            : .failed(code: response.errorCode, message: response.message, latencyMs: latency)
    }

    func markTimedOut(_ id: Int) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].outcome == .pending else { return }
        records[index].outcome = .timedOut
    }

    func record(_ entry: TrafficEntry) {
        traffic.append(entry)
        Self.trim(&traffic, limit: Self.trafficLimit)
    }

    func updateStatusPayload(_ payload: String) {
        latestStatusPayload = payload
    }

    func clearRecords() { records.removeAll() }
    func clearTraffic() { traffic.removeAll() }

    private static func trim<Element>(_ items: inout [Element], limit: Int) {
        if items.count > limit + trimSlack { items.removeFirst(items.count - limit) }
    }
}
