import SwiftUI

struct CameraPane: View {
    @ObservedObject var camera: CameraViewModel
    @State private var isHovering = false

    private var isCC2Camera: Bool { camera.activeCamera?.brand == .cc2Internal }

    private var statusTone: Tone {
        switch camera.phase {
        case .live: return .positive
        case .connecting: return .info
        case .paused, .needsPassword: return .warning
        case .failed: return .critical
        }
    }

    private var statusText: String {
        switch camera.phase {
        case .live: return "Live"
        case .connecting: return "Connecting"
        case .paused: return "Paused"
        case .needsPassword: return "Locked"
        case .failed: return "Error"
        }
    }

    var body: some View {
        ZStack {
            Color.black
            feed
            VStack {
                HStack {
                    Spacer()
                    liveBadge
                }
                Spacer()
                if let toast = camera.toast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xs)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.opacity)
                }
                controlBar
            }
            .padding(Spacing.md)
        }
        .environment(\.colorScheme, .dark)
        .onHover { hovering in withAnimation(.easeInOut(duration: 0.2)) { isHovering = hovering } }
    }

    @ViewBuilder
    private var feed: some View {
        if let image = camera.image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: camera.fillsFrame ? .fill : .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .accessibilityLabel("Printer camera feed")
        } else {
            switch camera.phase {
            case .needsPassword:
                PasswordPrompt(camera: camera)
            case .failed(let message):
                CameraErrorState(message: message) { camera.refresh() }
            case .connecting, .live, .paused:
                CameraSkeleton(isPaused: camera.phase == .paused)
            }
        }
    }

    private var liveBadge: some View {
        HStack(spacing: Spacing.xs) {
            Circle().fill(statusTone.color).frame(width: 7, height: 7)
            Text(statusText).font(.caption.weight(.medium))
            if camera.phase == .live, let updated = camera.lastFrameAt {
                Text(Format.clockWithSeconds(updated)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs - 2)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Camera status: \(statusText)")
    }

    private var controlBar: some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(camera.cameras) { profile in
                chip(profile.name, isActive: camera.selectedID == profile.id) { camera.select(profile.id) }
            }
            IconButton(systemImage: "plus.circle", label: "Manage cameras") { camera.isManagerPresented = true }
            Divider().frame(height: 14).padding(.horizontal, Spacing.xxs)

            if !isCC2Camera {
                ForEach(CameraViewModel.refreshIntervals, id: \.self) { seconds in
                    chip(seconds < 1 ? "\(seconds)s" : "\(Int(seconds))s", isActive: camera.refreshInterval == seconds) {
                        camera.refreshInterval = seconds
                    }
                }
                Divider().frame(height: 14).padding(.horizontal, Spacing.xxs)
            }

            IconButton(systemImage: camera.phase == .paused ? "play.fill" : "pause.fill", label: camera.phase == .paused ? "Resume" : "Pause") {
                camera.togglePause()
            }
            IconButton(systemImage: "arrow.clockwise", label: "Refresh") { camera.refresh() }
            IconButton(
                systemImage: camera.fillsFrame ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                label: camera.fillsFrame ? "Fit to window" : "Fill window"
            ) { withAnimation(.easeInOut(duration: 0.2)) { camera.fillsFrame.toggle() } }
            IconButton(systemImage: "camera", label: "Save snapshot", isDisabled: !camera.canSaveSnapshot) { camera.saveSnapshot() }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs - 2)
        .background(.ultraThinMaterial, in: Capsule())
        .opacity(isHovering || camera.phase != .live ? 1 : 0.45)
    }

    private func chip(_ title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.xxs)
                .background(isActive ? Color.white.opacity(0.18) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct CameraSkeleton: View {
    let isPaused: Bool

    var body: some View {
        ZStack {
            SkeletonBlock(cornerRadius: 0).opacity(0.5)
            VStack(spacing: Spacing.sm) {
                Image(systemName: isPaused ? "pause.circle" : "video")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                Text(isPaused ? "Camera paused" : "Connecting to camera…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CameraErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "video.slash").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text("Camera unavailable").font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .textSelection(.enabled)
            Button("Try again", action: retry).buttonStyle(.borderedProminent)
        }
        .padding(Spacing.lg)
    }
}

private struct PasswordPrompt: View {
    @ObservedObject var camera: CameraViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "lock.shield").font(.title).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Camera sign in").font(.title3.weight(.semibold))
                    Text("\(camera.activeCamera?.trimmedHost ?? "") · \(camera.activeCamera?.effectiveUsername ?? "")")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            LabeledField("Password") {
                SecureField("Camera password", text: $camera.passwordDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { camera.submitPassword() }
            }
            HStack {
                Spacer()
                Button("Connect camera") { camera.submitPassword() }
                    .buttonStyle(.borderedProminent)
                    .disabled(camera.passwordDraft.isEmpty)
            }
        }
        .controlSize(.large)
        .padding(Spacing.lg)
        .frame(width: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }
}
