import SwiftUI

struct ShimmerOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSweeping = false

    var body: some View {
        if !reduceMotion {
            GeometryReader { proxy in
                LinearGradient(colors: [.clear, .white.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.6)
                    .offset(x: isSweeping ? proxy.size.width : -proxy.size.width * 0.6)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { isSweeping = true }
            }
        }
    }
}

private struct SkeletonModifier: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        if isActive {
            content
                .redacted(reason: .placeholder)
                .overlay { ShimmerOverlay().mask(content.redacted(reason: .placeholder)) }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading")
        } else {
            content
        }
    }
}

struct SkeletonBlock: View {
    var cornerRadius: CGFloat = Radius.md

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color.primary.opacity(0.08))
            .overlay { ShimmerOverlay().clipShape(RoundedRectangle(cornerRadius: cornerRadius)) }
            .accessibilityHidden(true)
    }
}

extension View {
    func skeleton(_ isActive: Bool) -> some View {
        modifier(SkeletonModifier(isActive: isActive))
    }
}
