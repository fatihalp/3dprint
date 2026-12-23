import SwiftUI

struct CameraPane: View {
    @ObservedObject var camera: CameraViewModel

    /// Keeps tiles clear of the window's traffic-light buttons.
    private static let titlebarInset: CGFloat = 32

    var body: some View {
        VStack(spacing: Spacing.xs) {
            if camera.wall.isEmpty {
                CameraEmptyState(camera: camera).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                CameraWall(camera: camera)
            }
            footer
        }
        .padding(.top, Self.titlebarInset)
        .padding([.horizontal, .bottom], Spacing.xs)
        .background(Color.black)
        .overlay(alignment: .top) { toast.padding(.top, Self.titlebarInset + Spacing.sm) }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var toast: some View {
        if let message = camera.toast {
            Text(message)
                .font(.caption.weight(.medium))
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background(.ultraThinMaterial, in: Capsule())
                .transition(.opacity)
        }
    }

    private var footer: some View {
        HStack(spacing: Spacing.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xxs) {
                    ForEach(camera.offWall) { profile in
                        OffWallChip(camera: camera, profile: profile, feed: camera.feed(for: profile.id))
                    }
                }
            }
            controlBar
        }
        .frame(height: 32)
    }

    private var controlBar: some View {
        HStack(spacing: 0) {
            if camera.focusedCamera != nil {
                Button { camera.focus(nil) } label: { Label("All cameras", systemImage: "square.grid.2x2").font(.caption.weight(.medium)) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, Spacing.xs)
                    .keyboardShortcut(.cancelAction)
                    .help("Show all cameras (Esc)")
            } else if camera.hasMixedSizes {
                IconButton(systemImage: "square.grid.2x2", label: "Make all cameras the same size") { camera.equalizeSizes() }
            }
            if camera.cameras.contains(where: { $0.brand != .cc2Internal }) { refreshMenu }
            IconButton(systemImage: camera.isPaused ? "play.fill" : "pause.fill", label: camera.isPaused ? "Resume all cameras" : "Pause all cameras") {
                camera.togglePause()
            }
            IconButton(systemImage: "arrow.clockwise", label: "Reconnect all cameras") { camera.start() }
            IconButton(
                systemImage: camera.fillsFrame ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward",
                label: camera.fillsFrame ? "Show whole picture" : "Crop pictures to fill tiles"
            ) { withAnimation(.easeInOut(duration: 0.2)) { camera.fillsFrame.toggle() } }
            IconButton(systemImage: "slider.horizontal.3", label: "Manage cameras") { camera.isManagerPresented = true }
        }
        .fixedSize()
    }

    private var refreshMenu: some View {
        Menu {
            Picker("Refresh Rate", selection: $camera.refreshInterval) {
                ForEach(CameraViewModel.refreshIntervals, id: \.self) { Text("Every \($0.formatted()) s").tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("\(camera.refreshInterval.formatted()) s", systemImage: "timer").font(.caption.weight(.medium))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.horizontal, Spacing.xs)
        .help("How often external cameras refresh")
    }
}

/// A camera without a picture on the wall: hidden, connecting, offline or waiting for a password.
private struct OffWallChip: View {
    @ObservedObject var camera: CameraViewModel
    let profile: CameraProfile
    @ObservedObject var feed: CameraFeed
    @State private var isShowingDetails = false

    private var isHidden: Bool { camera.isHidden(profile.id) }

    var body: some View {
        Button {
            if isHidden { camera.setHidden(false, for: profile.id) } else { isShowingDetails = true }
        } label: {
            HStack(spacing: Spacing.xxs + 2) {
                if isHidden {
                    Image(systemName: "eye.slash").imageScale(.small)
                } else {
                    Circle().fill(feed.phase.tone.color).frame(width: 6, height: 6)
                }
                Text(profile.name).fontWeight(.medium)
                Text(isHidden ? "Hidden" : feed.phase.label).foregroundStyle(.secondary)
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xxs + 1)
            .background(Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(isHidden ? "Show \(profile.name)" : "Show details")
        .onChange(of: isHidden) { isShowingDetails = false }
        .popover(isPresented: $isShowingDetails, arrowEdge: .top) {
            CameraIssue(camera: camera, profile: profile, feed: feed).padding(Spacing.md).frame(width: 340)
        }
    }
}

private struct CameraIssue: View {
    @ObservedObject var camera: CameraViewModel
    let profile: CameraProfile
    @ObservedObject var feed: CameraFeed
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(profile.name).font(.headline)
            switch feed.phase {
            case .needsPassword:
                Text("\(profile.trimmedHost) needs the password for \(profile.effectiveUsername).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                SecureField("Camera password", text: $password).textFieldStyle(.roundedBorder).onSubmit(signIn)
                actions { Button("Connect", action: signIn).buttonStyle(.borderedProminent).disabled(password.isEmpty) }
            case .failed(let message):
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Retrying automatically.").font(.caption).foregroundStyle(.secondary)
                actions { Button("Try now") { camera.retry(profile.id) }.buttonStyle(.borderedProminent) }
            case .connecting, .live, .reconnecting, .paused:
                Text(feed.phase.label).font(.callout).foregroundStyle(.secondary)
                actions { EmptyView() }
            }
        }
    }

    private func signIn() {
        camera.signIn(profile.id, password: password)
        password = ""
    }

    private func actions(@ViewBuilder primary: () -> some View) -> some View {
        HStack {
            Button("Hide camera") { camera.setHidden(true, for: profile.id) }
            Spacer()
            primary()
        }
    }
}

private struct CameraEmptyState: View {
    @ObservedObject var camera: CameraViewModel

    private var visible: [CameraProfile] { camera.cameras.filter { !camera.isHidden($0.id) } }

    var body: some View {
        if visible.isEmpty {
            message("All cameras are hidden", detail: "Select a camera below to show it.", systemImage: "eye.slash")
        } else if visible.contains(where: { camera.feed(for: $0.id).phase == .connecting }) {
            ZStack {
                SkeletonBlock(cornerRadius: Radius.sm).opacity(0.5)
                message("Connecting to cameras…", detail: nil, systemImage: "video")
            }
        } else if visible.count == 1, let only = visible.first {
            CameraIssue(camera: camera, profile: only, feed: camera.feed(for: only.id))
                .padding(Spacing.lg)
                .frame(width: 420)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.lg))
        } else {
            message("No camera is available", detail: "Select a camera below to see what went wrong.", systemImage: "video.slash")
        }
    }

    private func message(_ title: String, detail: String?, systemImage: String) -> some View {
        VStack(spacing: Spacing.sm) {
            Image(systemName: systemImage).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}
