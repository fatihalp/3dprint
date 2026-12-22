import AppKit
import SwiftUI

enum Spacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
}

enum Radius {
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
}

enum Tone {
    case neutral, info, positive, warning, critical

    var color: Color {
        switch self {
        case .neutral: return .secondary
        case .info: return .accentColor
        case .positive: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var surface: Color {
        self == .neutral ? Color.primary.opacity(0.05) : color.opacity(0.10)
    }

    var outline: Color {
        self == .neutral ? Color.primary.opacity(0.10) : color.opacity(0.25)
    }
}

extension PrinterPhase {
    var tone: Tone {
        switch self {
        case .offline: return .critical
        case .connecting, .completed, .busy: return .info
        case .idle, .printing: return .positive
        case .pausing, .paused: return .warning
        }
    }
}

extension SlotState {
    var tone: Tone {
        switch self {
        case .loaded: return .positive
        case .error: return .critical
        case .preloaded, .standby: return .info
        case .empty: return .neutral
        }
    }
}

extension Color {
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard digits.count == 6, let value = UInt64(digits, radix: 16) else {
            self = .gray
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension View {
    func card(_ tone: Tone = .neutral, padding: CGFloat = Spacing.md) -> some View {
        self
            .padding(padding)
            .background(tone.surface, in: RoundedRectangle(cornerRadius: Radius.md))
            .overlay(RoundedRectangle(cornerRadius: Radius.md).strokeBorder(tone.outline, lineWidth: 1))
    }

    func requiresConnection(_ isConnected: Bool) -> some View {
        self
            .disabled(!isConnected)
            .opacity(isConnected ? 1 : 0.45)
    }
}
