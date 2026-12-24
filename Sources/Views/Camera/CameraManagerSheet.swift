import SwiftUI

private struct CameraDraft: Equatable {
    var id: UUID?
    var name = ""
    var brand = CameraBrand.hikvision
    var ip = ""
    var port = String(CameraBrand.hikvision.defaultPort)
    var username = "admin"
    var password = ""
    var channel = String(CameraBrand.hikvision.defaultChannel)
    var subtype = 0
    var customURL = ""

    init() {}

    init(_ profile: CameraProfile) {
        id = profile.id
        name = profile.name
        brand = profile.brand
        ip = profile.ip
        port = String(profile.port)
        username = profile.username
        password = profile.password
        channel = String(profile.channel)
        subtype = profile.subtype
        customURL = profile.customURL
    }

    var profile: CameraProfile {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return CameraProfile(
            id: id ?? UUID(),
            name: trimmedName.isEmpty ? brand.rawValue : trimmedName,
            brand: brand,
            ip: ip.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(port) ?? brand.defaultPort,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            channel: Int(channel) ?? brand.defaultChannel,
            subtype: subtype,
            customURL: customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    var canSave: Bool {
        brand.requiresHost ? !ip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : true
    }

    mutating func applyBrandDefaults() {
        port = String(brand.defaultPort)
        channel = String(brand.defaultChannel)
        if name.isEmpty || CameraBrand.allCases.map(\.rawValue).contains(name) { name = brand.rawValue }
    }
}

struct CameraManagerSheet: View {
    @ObservedObject var camera: CameraViewModel
    let printerHost: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CameraDraft()

    private var generatedURL: String { draft.profile.streamURL(printerHost: printerHost) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SheetHeader(title: String(localized: "Cameras")) {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: Spacing.lg) {
                cameraList.frame(width: 220)
                form.card()
            }
            .frame(height: 420)
        }
        .padding(Spacing.lg)
        .frame(width: 740)
        .onAppear { draft = camera.activeCamera.map(CameraDraft.init) ?? CameraDraft() }
    }

    private var cameraList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ScrollView {
                VStack(spacing: Spacing.xxs) {
                    ForEach(camera.cameras) { profile in
                        let isEditing = draft.id == profile.id
                        Button { draft = CameraDraft(profile) } label: {
                            HStack(spacing: Spacing.xs) {
                                Circle()
                                    .fill(camera.feed(for: profile.id).hasPicture ? Tone.positive.color : Color.secondary.opacity(0.35))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name).font(.callout.weight(.semibold)).lineLimit(1)
                                    Text(profile.brand == .cc2Internal ? profile.brand.title : "\(profile.brand.title) · \(profile.ip.isEmpty ? Format.unavailable : profile.ip)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xs)
                            .background(isEditing ? Surface.selection : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: Radius.sm))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isEditing ? .isSelected : [])
                    }
                }
            }
            Button { draft = CameraDraft() } label: { Label("Add camera", systemImage: "plus") }.buttonStyle(.bordered)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(draft.id == nil ? "New camera" : "Camera settings").font(.headline)

            LabeledField("Type") {
                Picker("Type", selection: $draft.brand) {
                    ForEach(CameraBrand.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: draft.brand) { draft.applyBrandDefaults() }
            }

            HStack(spacing: Spacing.sm) {
                LabeledField("Name") { TextField("Bed camera", text: $draft.name).textFieldStyle(.roundedBorder) }
                if draft.brand != .customRTSP {
                    LabeledField(draft.brand == .cc2Internal ? "IP (printer's own if empty)" : "IP address") {
                        TextField("192.168.1.200", text: $draft.ip).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    }
                }
            }

            if draft.brand == .customRTSP {
                LabeledField("RTSP address") {
                    TextField("rtsp://user:pass@192.168.1.200:554/stream", text: $draft.customURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
            } else if draft.brand.usesCredentials {
                credentialFields
            }

            urlPreview

            Spacer(minLength: 0)

            HStack {
                if let id = draft.id, camera.cameras.count > 1 {
                    Button("Delete", role: .destructive) {
                        camera.delete(id)
                        draft = camera.activeCamera.map(CameraDraft.init) ?? CameraDraft()
                    }
                }
                Spacer()
                Button(draft.id == nil ? "Add" : "Save") {
                    let profile = draft.profile
                    camera.save(profile)
                    draft = CameraDraft(profile)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
    }

    private var credentialFields: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                LabeledField("User name") { TextField("admin", text: $draft.username).textFieldStyle(.roundedBorder) }
                LabeledField("Password") { SecureField("Camera password", text: $draft.password).textFieldStyle(.roundedBorder) }
            }
            HStack(spacing: Spacing.sm) {
                LabeledField("Port") { TextField("554", text: $draft.port).textFieldStyle(.roundedBorder).frame(width: 90) }
                LabeledField(draft.brand == .hikvision ? "Channel (101 main, 102 sub)" : "Channel") {
                    TextField("1", text: $draft.channel).textFieldStyle(.roundedBorder).frame(width: 110)
                }
                if draft.brand == .dahua {
                    LabeledField("Stream") {
                        Picker("Stream", selection: $draft.subtype) {
                            Text("Main").tag(0)
                            Text("Sub").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 150)
                    }
                }
                Spacer()
            }
            Text("Pictures always come from the main stream at the highest resolution the camera offers.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var urlPreview: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack {
                Text("Stream address").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: "Copy", text: generatedURL)
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
            CodeBlock(text: generatedURL)
        }
    }
}
