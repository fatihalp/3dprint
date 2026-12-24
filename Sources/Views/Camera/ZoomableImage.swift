import SwiftUI

/// A camera picture that can be enlarged up to its own pixels and beyond, to look closely at a print.
struct ZoomableImage: View {
    let image: NSImage
    var fillsFrame = false

    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    private static let zoomRange: ClosedRange<CGFloat> = 1...8
    private static let zoomStep: CGFloat = 1.5

    var body: some View {
        GeometryReader { proxy in
            let shown = clamp(zoom * pinch, to: Self.zoomRange)
            let moved = limited(offset + drag, zoom: shown, in: proxy.size)
            // The frame grows instead of a scale effect, so the picture is always drawn from its full resolution.
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: fillsFrame ? .fill : .fit)
                .frame(width: proxy.size.width * shown, height: proxy.size.height * shown)
                .offset(moved)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(pan(in: proxy.size), isEnabled: zoom > 1)
                .simultaneousGesture(magnify(in: proxy.size))
                .overlay(alignment: .bottomTrailing) { buttons(in: proxy.size).padding(Spacing.xs) }
        }
    }

    private func buttons(in size: CGSize) -> some View {
        HStack(spacing: 0) {
            if zoom > 1 { IconButton(systemImage: "arrow.down.right.and.arrow.up.left", label: "Tamamını göster") { set(1, in: size) } }
            IconButton(systemImage: "minus.magnifyingglass", label: "Uzaklaş", isDisabled: zoom <= Self.zoomRange.lowerBound) { set(zoom / Self.zoomStep, in: size) }
            IconButton(systemImage: "plus.magnifyingglass", label: "Yakınlaş", isDisabled: zoom >= Self.zoomRange.upperBound) { set(zoom * Self.zoomStep, in: size) }
        }
        .padding(.horizontal, Spacing.xxs)
        .glassEffect(in: Capsule())
    }

    private func set(_ value: CGFloat, in size: CGSize) {
        let updated = clamp(value, to: Self.zoomRange)
        // The point in the middle stays in the middle.
        offset = limited(offset * (updated / zoom), zoom: updated, in: size)
        zoom = updated
    }

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { set(zoom * $0.magnification, in: size) }
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { offset = limited(offset + $0.translation, zoom: zoom, in: size) }
    }

    private func limited(_ offset: CGSize, zoom: CGFloat, in size: CGSize) -> CGSize {
        let x = size.width * (zoom - 1) / 2, y = size.height * (zoom - 1) / 2
        return CGSize(width: clamp(offset.width, to: -x...x), height: clamp(offset.height, to: -y...y))
    }
}

private func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat { min(max(value, range.lowerBound), range.upperBound) }
private func + (left: CGSize, right: CGSize) -> CGSize { CGSize(width: left.width + right.width, height: left.height + right.height) }
private func * (size: CGSize, factor: CGFloat) -> CGSize { CGSize(width: size.width * factor, height: size.height * factor) }
