import SwiftUI

struct PrintWatchCard: View {
    @ObservedObject var watch: PrintWatchViewModel
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                StatusPill(text: watch.headline, tone: watch.tone)
                Spacer()
                if watch.canCheckNow {
                    Button("Check now") { watch.checkNow() }.buttonStyle(.bordered).controlSize(.small)
                } else if watch.activity == .off {
                    Button("Set up") { openSettings() }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            if let detail = watch.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: Spacing.sm)
    }
}

extension PrintWatchViewModel {
    var tone: Tone {
        if activity == .off { return .neutral }
        guard let latest else { return errorMessage == nil ? .info : .warning }
        switch latest.verdict {
        case .ok: return .positive
        case .problem: return isProblemConfirmed ? .critical : .warning
        case .unclear: return .neutral
        }
    }

    var headline: String {
        if activity == .off { return String(localized: "AI watch is off") }
        if activity == .checking { return String(localized: "AI is looking at the print…") }
        guard let latest else {
            return activity == .waiting ? String(localized: "AI waits for the first layer") : String(localized: "AI watch is ready")
        }
        switch latest.verdict {
        case .ok: return String(localized: "AI sees no problem")
        case .problem: return isProblemConfirmed ? String(localized: "AI sees a problem") : String(localized: "AI suspects a problem")
        case .unclear: return String(localized: "AI cannot judge the picture")
        }
    }

    var detail: String? {
        var lines: [String] = []
        if let latest { lines.append("\(Format.clock(latest.date)) · \(latest.note)") }
        if let errorMessage { lines.append(errorMessage) }
        if activity == .watching, let nextCheckAt { lines.append(String(localized: "Next check at \(Format.clock(nextCheckAt))")) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
