import Foundation

enum Format {
    static let unavailable = "—"

    static func duration(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60
        return hours > 0 ? String(localized: "\(hours) h \(minutes) min") : String(localized: "\(minutes) min")
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    static func clock(_ date: Date) -> String {
        verbatim(date, "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)")
    }

    static func clockWithSeconds(_ date: Date) -> String {
        verbatim(date, "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)")
    }

    static func clockWithMilliseconds(_ date: Date) -> String {
        verbatim(date, "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))")
    }

    static func fileStamp(_ date: Date) -> String {
        verbatim(date, "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)_\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)")
    }

    static func degrees(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))°" } ?? unavailable
    }

    static func percent(_ value: Int?) -> String {
        value?.formatted(.percent) ?? unavailable
    }

    static func layers(current: Int?, total: Int?) -> String {
        guard let current else { return unavailable }
        guard let total, total > 0 else { return "\(current)" }
        return "\(current) / \(total)"
    }

    static func remaining(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return unavailable }
        return String(localized: "\(duration(seconds)) left")
    }

    static func estimatedFinish(afterSeconds seconds: Int?, from now: Date = Date()) -> String {
        guard let seconds, seconds > 0 else { return unavailable }
        return clock(now.addingTimeInterval(TimeInterval(seconds)))
    }

    static func storage(free: Int64?, total: Int64?) -> String {
        guard let free, let total, total > 0 else { return unavailable }
        return "\(bytes(free)) / \(bytes(total))"
    }

    static func millimetres(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(2)))) mm"
    }

    static func iso8601(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func verbatim(_ date: Date, _ format: Date.FormatString) -> String {
        date.formatted(Date.VerbatimFormatStyle(format: format, locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent, calendar: .autoupdatingCurrent))
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
