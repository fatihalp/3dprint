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
    static let sm: CGFloat = 10
    static let md: CGFloat = 14
    static let lg: CGFloat = 20
}

enum Surface {
    static let canvas = Color(white: 0.085)
    static let panel = Color(white: 0.125)
    static let card = Color.white.opacity(0.055)
    static let control = Color.white.opacity(0.08)
    static let hover = Color.white.opacity(0.095)
    static let border = Color.white.opacity(0.08)
    static let selection = Color.accentColor.opacity(0.24)
}

enum Tone {
    case neutral, info, positive, warning, critical

    var color: Color {
        switch self {
        case .neutral: return .secondary
        case .info: return .accentColor
        case .positive: return Color(red: 0.44, green: 0.78, blue: 0.53)
        case .warning: return Color(red: 0.95, green: 0.70, blue: 0.38)
        case .critical: return Color(red: 0.96, green: 0.50, blue: 0.47)
        }
    }
}

extension PrinterPhase {
    var tone: Tone {
        switch self {
        case .offline: return .critical
        case .connecting, .unknown, .completed, .busy: return .info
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
    func card(padding: CGFloat = Spacing.md) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        return self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(Surface.border, lineWidth: 0.5))
    }

    func requiresConnection(_ isConnected: Bool) -> some View {
        self
            .disabled(!isConnected)
            .opacity(isConnected ? 1 : 0.4)
    }
}
