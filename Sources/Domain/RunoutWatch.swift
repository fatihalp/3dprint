import Foundation

struct RunoutWatch {
    private static let codes: Set<Int> = [1202, 1211]
    private static let settlingTime: TimeInterval = 10

    private var feedingSlot: Int?
    private var wasEmpty = false
    private var filledAt: Date?

    static func isWaiting(_ status: PrinterStatus) -> Bool {
        status.autoRefill == true && status.phase == .paused && !codes.isDisjoint(with: status.alerts)
            && status.subStatus.map(PrintingStage.paused.contains) == true
    }

    mutating func shouldResume(_ status: PrinterStatus, now: Date = Date()) -> Bool {
        if status.isPrinting, let active = status.activeTrayID, active >= 0 { feedingSlot = active }
        guard Self.isWaiting(status), let feedingSlot, let slot = status.slot(feedingSlot) else {
            wasEmpty = false
            filledAt = nil
            return false
        }
        guard !slot.isEmpty else {
            wasEmpty = true
            filledAt = nil
            return false
        }
        guard wasEmpty else { return false }
        guard let filledAt else {
            self.filledAt = now
            return false
        }
        guard now.timeIntervalSince(filledAt) >= Self.settlingTime else { return false }
        wasEmpty = false
        self.filledAt = nil
        return true
    }
}
