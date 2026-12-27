import CoreImage.CIFilterBuiltins
import SwiftUI

struct RemoteSheet: View {
    @ObservedObject var remote: RemoteViewModel
    @ObservedObject var watch: PrintWatchViewModel
    @ObservedObject var camera: CameraViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var setupKey = ""
    @State private var geminiKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SheetHeader(title: String(localized: "Phone and AI watch"), subtitle: String(localized: "This Mac must stay on and near the printer.")) {}
            phone.card()
            ai.card()
            if camera.cameras.count > 1 { cameraPicker }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large)
            }
        }
        .padding(Spacing.lg)
        .frame(width: 520)
    }

    private var phone: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Phone") { StatusPill(text: linkText, tone: linkTone) }
            if let pairing = remote.pairing {
                HStack(alignment: .top, spacing: Spacing.md) {
                    QRCode(text: pairing.phoneCode).frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("Scan this code in the phone app. Whoever has it can see the camera and the printer.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        CopyButton(title: "Copy code", text: pairing.phoneCode)
                        Button("New code (signs out phones)") { remote.renewCode() }
                        Button("Disconnect") { remote.disconnect() }
                    }
                    .disabled(remote.isBusy)
                }
            } else {
                TextField("Relay server", text: $server, prompt: Text(verbatim: "https://relay.example.com"))
                SecureField("Setup key", text: $setupKey).onSubmit(connect)
                HStack {
                    Text("Your own relay server passes the picture and status on, so no fixed IP address is needed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Connect", action: connect)
                        .buttonStyle(.borderedProminent)
                        .disabled(remote.isBusy || server.isEmpty || setupKey.isEmpty)
                }
            }
            if let message = remote.errorMessage { Text(message).font(.callout).foregroundStyle(Tone.warning.color) }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var ai: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ToggleRow(
                title: "AI watch (Gemini)",
                subtitle: "Looks every 2 minutes while a print starts, then less and less, at most every 30 minutes while all is well. Each check sends one camera picture and the print's progress to Google.",
                value: watch.isEnabled
            ) { watch.setEnabled($0) }
            if watch.hasKey {
                HStack {
                    Label("API key saved in the keychain", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove key") { watch.saveKey(nil) }
                }
            } else {
                HStack {
                    SecureField("Gemini API key", text: $geminiKey).onSubmit(saveKey)
                    Button("Save", action: saveKey).disabled(geminiKey.isEmpty)
                }
            }
            TextField("Model", text: $watch.model, prompt: Text(verbatim: GeminiInspector.defaultModel))
            if let message = watch.errorMessage { Text(message).font(.callout).foregroundStyle(Tone.warning.color) }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var cameraPicker: some View {
        Picker("Camera for phone and AI", selection: Binding(get: { camera.sharedCamera?.id }, set: { if let id = $0 { camera.share(id) } })) {
            ForEach(camera.cameras) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private var linkText: String {
        switch remote.link {
        case .off: return String(localized: "Not connected")
        case .connecting: return String(localized: "Connecting…")
        case .online: return remote.isWatched ? String(localized: "A phone is watching") : String(localized: "Connected")
        case .failed(let message): return message
        }
    }

    private var linkTone: Tone {
        switch remote.link {
        case .off: return .neutral
        case .connecting: return .info
        case .online: return .positive
        case .failed: return .warning
        }
    }

    private func connect() {
        remote.connect(server: server, setupKey: setupKey)
        setupKey = ""
    }

    private func saveKey() {
        watch.saveKey(geminiKey)
        geminiKey = ""
    }
}

private struct QRCode: View {
    let text: String

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .padding(Spacing.xs)
                .background(.white, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityLabel("Pairing code")
        }
    }

    private var image: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
