import Foundation

enum WatchVerdict: String, Codable, Sendable {
    case ok, problem, unclear
}

struct PrintCheck: Equatable, Sendable {
    let verdict: WatchVerdict
    let note: String
    let date: Date
}

/// Decides when the AI looks at the print next: often while the first layers go down, then less and less while all is well.
struct WatchSchedule: Equatable {
    enum Outcome { case ok, problem, unanswered }

    static let firstLook: TimeInterval = 60
    static let earlyInterval: TimeInterval = 2 * 60
    static let recheckInterval: TimeInterval = 60
    static let steadyInterval: TimeInterval = 5 * 60
    static let longestInterval: TimeInterval = 30 * 60
    static let confirmations = 2

    private static let earlySeconds = 15 * 60
    private static let earlyLayers = 3
    private static let earlyLayersSeconds = 45 * 60

    private(set) var nextCheckAt: Date
    private var calmChecks = 0
    private var suspicions = 0
    private var unanswered = 0

    init(startingAt now: Date, printedSeconds: Int) {
        nextCheckAt = now.addingTimeInterval(max(0, Self.firstLook - TimeInterval(printedSeconds)))
    }

    /// One picture can mislead, so a problem counts only when a second look a minute later sees it too.
    var isProblemConfirmed: Bool { suspicions >= Self.confirmations }

    static func isEarly(printedSeconds: Int, layer: Int?) -> Bool {
        if printedSeconds < earlySeconds { return true }
        return printedSeconds < earlyLayersSeconds && (layer ?? .max) <= earlyLayers
    }

    mutating func resume(at now: Date) {
        calmChecks = 0
        nextCheckAt = now.addingTimeInterval(Self.firstLook)
    }

    mutating func record(_ outcome: Outcome, at now: Date, printedSeconds: Int, layer: Int?) {
        let interval: TimeInterval
        switch outcome {
        case .ok:
            suspicions = 0
            unanswered = 0
            if Self.isEarly(printedSeconds: printedSeconds, layer: layer) {
                interval = Self.earlyInterval
            } else {
                interval = Self.backoff(from: Self.steadyInterval, step: calmChecks)
                calmChecks += 1
            }
        case .problem:
            unanswered = 0
            calmChecks = 0
            suspicions += 1
            interval = isProblemConfirmed ? Self.steadyInterval : Self.recheckInterval
        case .unanswered:
            interval = Self.backoff(from: Self.earlyInterval, step: unanswered)
            unanswered += 1
        }
        nextCheckAt = now.addingTimeInterval(interval)
    }

    private static func backoff(from interval: TimeInterval, step: Int) -> TimeInterval {
        min(longestInterval, interval * pow(2, Double(min(step, 10))))
    }
}
