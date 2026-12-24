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
        case .pending: return "Bekliyor"
        case .succeeded(let latency): return "Tamam · \(latency) ms"
        case .failed(let code, _, let latency): return "Hata \(code) · \(latency) ms"
        case .timedOut: return "Yanıt yok"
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

    func finish(_ id: Int, with response: RPCResponse) -> Int {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return 0 }
        let latency = max(1, Int(Date().timeIntervalSince(records[index].sentAt) * 1000))
        records[index].responseJSON = response.prettyJSON
        records[index].outcome = response.isSuccess
            ? .succeeded(latencyMs: latency)
            : .failed(code: response.errorCode, message: response.message, latencyMs: latency)
        return latency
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
