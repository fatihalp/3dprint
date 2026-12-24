import SwiftUI

/// Arranges 16:9 tiles by relative size so that all of them always fit without scrolling.
struct CameraWallLayout: Layout {
    static let aspectRatio: CGFloat = 16 / 9
    var spacing: CGFloat = Spacing.xs

    struct Span: LayoutValueKey {
        static let defaultValue = 1
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let spans = subviews.map { $0[Span.self] }
        guard let grid = CameraWallGrid.best(for: spans, in: bounds.size, aspectRatio: Self.aspectRatio) else { return }
        let cellWidth = grid.cellWidth(in: bounds.size, aspectRatio: Self.aspectRatio)
        let cellHeight = cellWidth / Self.aspectRatio
        let originX = bounds.midX - cellWidth * CGFloat(grid.columns) / 2
        let originY = bounds.midY - cellHeight * CGFloat(grid.rows) / 2

        for (index, subview) in subviews.enumerated() {
            let cell = grid.cells[index]
            let span = CGFloat(spans[index])
            let size = CGSize(width: max(1, cellWidth * span - spacing), height: max(1, cellHeight * span - spacing))
            let origin = CGPoint(
                x: originX + cellWidth * CGFloat(cell.column) + spacing / 2,
                y: originY + cellHeight * CGFloat(cell.row) + spacing / 2
            )
            subview.place(at: origin, proposal: ProposedViewSize(size))
        }
    }
}

struct CameraWall: View {
    @ObservedObject var camera: CameraViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var frames: [UUID: CGRect] = [:]
    @State private var drag: TileDrag?

    private struct TileDrag: Equatable {
        let id: UUID
        var translation: CGSize
        var targetID: UUID?
    }

    private nonisolated static let coordinateSpace = "cameraWall"
    private static let stripHeight: CGFloat = 84

    var body: some View {
        let wall = camera.wall
        Group {
            if let focused = camera.focusedCamera {
                VStack(spacing: Spacing.xs) {
                    CameraTile(camera: camera, profile: focused, feed: camera.feed(for: focused.id), style: .focused)
                    if wall.count > 1 { strip(wall.filter { $0.id != focused.id }) }
                }
            } else {
                CameraWallLayout {
                    ForEach(wall) { profile in
                        CameraTile(
                            camera: camera,
                            profile: profile,
                            feed: camera.feed(for: profile.id),
                            style: wall.count > 1 ? .wall : .single,
                            isDropTarget: drag?.targetID == profile.id
                        )
                            .opacity(drag?.id == profile.id ? 0.8 : 1)
                            .offset(drag?.id == profile.id ? drag?.translation ?? .zero : .zero)
                            .zIndex(drag?.id == profile.id ? 1 : 0)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: { frames[profile.id] = $0 }
                            .gesture(reorderGesture(for: profile.id), isEnabled: wall.count > 1)
                            .layoutValue(key: CameraWallLayout.Span.self, value: camera.size(of: profile.id).span)
                    }
                }
                .coordinateSpace(.named(Self.coordinateSpace))
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: wall.map { camera.size(of: $0.id) })
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: wall.map(\.id))
            }
        }
    }

    /// Dropping a tile on another one swaps their places.
    private func reorderGesture(for id: UUID) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { value in
                drag = TileDrag(id: id, translation: value.translation, targetID: target(at: value.location, excluding: id))
            }
            .onEnded { value in
                if let target = target(at: value.location, excluding: id) { camera.swap(id, target) }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { drag = nil }
            }
    }

    private func target(at location: CGPoint, excluding id: UUID) -> UUID? {
        camera.wall.map(\.id).first { $0 != id && frames[$0]?.contains(location) == true }
    }

    private func strip(_ profiles: [CameraProfile]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(profiles) { profile in
                    CameraTile(camera: camera, profile: profile, feed: camera.feed(for: profile.id), style: .thumbnail)
                        .frame(width: Self.stripHeight * CameraWallLayout.aspectRatio, height: Self.stripHeight)
                }
            }
        }
        .frame(height: Self.stripHeight)
    }
}

struct CameraTile: View {
    enum Style { case wall, single, focused, thumbnail }

    @ObservedObject var camera: CameraViewModel
    let profile: CameraProfile
    @ObservedObject var feed: CameraFeed
    let style: Style
    var isDropTarget = false
    @State private var isHovering = false
    @State private var width: CGFloat = 0

    private static let fullControlsWidth: CGFloat = 230

    private var size: CameraTileSize { camera.size(of: profile.id) }

    var body: some View {
        Color(white: 0.05)
            .overlay {
                if let image = feed.image, style == .focused || style == .single {
                    ZoomableImage(image: image, fillsFrame: camera.fillsFrame).id(profile.id)
                } else if let image = feed.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: camera.fillsFrame || style == .thumbnail ? .fill : .fit)
                }
            }
            .overlay(alignment: .bottomLeading) { nameplate.padding(Spacing.xs) }
            .overlay(alignment: .topTrailing) {
                if style != .thumbnail { controls.padding(Spacing.xs).opacity(isHovering ? 1 : 0) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm)
                    .strokeBorder(isDropTarget ? Color.accentColor : Color.white.opacity(isHovering ? 0.22 : 0.07), lineWidth: isDropTarget ? 3 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.sm))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onHover { hovering in withAnimation(.easeInOut(duration: 0.15)) { isHovering = hovering } }
            .onTapGesture(count: style == .thumbnail ? 1 : 2) { toggleFocus() }
            .contextMenu { menuItems }
            .help(style == .thumbnail ? "\(profile.name) kamerasını büyüt" : "")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(profile.name) kamerası")
            .accessibilityAction(named: style == .focused ? "Bütün kameraları göster" : "Büyüt") { toggleFocus() }
    }

    private func toggleFocus() {
        guard style != .single else { return }
        camera.focus(style == .focused ? nil : profile.id)
    }

    private var nameplate: some View {
        HStack(spacing: Spacing.xxs + 2) {
            Circle().fill(feed.phase.tone.color).frame(width: 6, height: 6)
            Text(profile.name).font(.caption.weight(.medium)).lineLimit(1)
            if feed.phase != .live {
                Text(feed.phase.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if width >= Self.fullControlsWidth, let updated = feed.lastFrameAt {
                Text(Format.clockWithSeconds(updated)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if style != .wall, let size = feed.image?.size {
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, Spacing.xxs)
        .glassEffect(in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if style == .wall && width >= Self.fullControlsWidth {
                IconButton(systemImage: "minus", label: "Kareyi küçült", isDisabled: size.smaller == nil) {
                    if let smaller = size.smaller { camera.setSize(smaller, for: profile.id) }
                }
                IconButton(systemImage: "plus", label: "Kareyi büyüt", isDisabled: size.larger == nil) {
                    if let larger = size.larger { camera.setSize(larger, for: profile.id) }
                }
            }
            if style == .wall {
                IconButton(systemImage: "arrow.up.left.and.arrow.down.right", label: "Büyüt") { toggleFocus() }
            }
            if style == .focused {
                IconButton(systemImage: "square.grid.2x2", label: "Bütün kameraları göster") { toggleFocus() }
            }
            Menu { menuItems } label: {
                Image(systemName: "ellipsis").font(.callout.weight(.medium)).frame(width: 28, height: 28).contentShape(Circle())
            }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 28)
                .help("Diğer")
                .accessibilityLabel("\(profile.name) için diğer seçenekler")
        }
        .padding(.horizontal, Spacing.xxs)
        .glassEffect(in: Capsule())
    }

    @ViewBuilder
    private var menuItems: some View {
        if style != .single {
            Button(style == .focused ? "Bütün kameraları göster" : "Büyüt") { toggleFocus() }
            Picker("Kare boyu", selection: Binding(get: { size }, set: { camera.setSize($0, for: profile.id) })) {
                ForEach(CameraTileSize.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Divider()
        }
        Button("Görüntüyü kaydet") { camera.saveSnapshot(of: profile.id) }.disabled(feed.latestJPEG == nil)
        Button("Yeniden bağlan") { camera.retry(profile.id) }.disabled(camera.isPaused)
        Divider()
        Button("Kamerayı gizle") { camera.setHidden(true, for: profile.id) }
    }
}

extension CameraFeed.Phase {
    var tone: Tone {
        switch self {
        case .live: return .positive
        case .connecting: return .info
        case .reconnecting, .paused, .needsPassword: return .warning
        case .failed: return .critical
        }
    }

    var label: String {
        switch self {
        case .live: return "Canlı"
        case .connecting: return "Bağlanıyor"
        case .reconnecting: return "Yeniden bağlanıyor"
        case .paused: return "Duraklatıldı"
        case .needsPassword: return "Parola gerekli"
        case .failed: return "Kapalı"
        }
    }
}
