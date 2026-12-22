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
            SheetHeader(systemImage: "video.fill", title: "Camera manager", subtitle: "Hikvision, Dahua, CC2 internal and custom RTSP") {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large)
            }
            Divider()
            HStack(alignment: .top, spacing: Spacing.lg) {
                cameraList.frame(width: 220)
                Divider()
                form
            }
            .frame(height: 400)
        }
        .padding(Spacing.lg)
        .frame(width: 740)
        .onAppear { draft = camera.activeCamera.map(CameraDraft.init) ?? CameraDraft() }
    }

    private var cameraList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SectionHeader("Cameras") {
                Button { draft = CameraDraft() } label: { Label("Add", systemImage: "plus") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            ScrollView {
                VStack(spacing: Spacing.xxs) {
                    ForEach(camera.cameras) { profile in
                        let isEditing = draft.id == profile.id
                        Button { draft = CameraDraft(profile) } label: {
                            HStack(spacing: Spacing.xs) {
                                Circle()
                                    .fill(camera.selectedID == profile.id ? Color.green : Color.secondary.opacity(0.35))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name).font(.callout.weight(.semibold)).lineLimit(1)
                                    Text(profile.brand == .cc2Internal ? profile.brand.rawValue : "\(profile.brand.rawValue) · \(profile.ip.isEmpty ? Format.unavailable : profile.ip)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xs)
                            .background(isEditing ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.sm))
                            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(isEditing ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1))
                            .contentShape(RoundedRectangle(cornerRadius: Radius.sm))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isEditing ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(draft.id == nil ? "Add camera" : "Edit camera").font(.headline)

            LabeledField("Camera brand") {
                Picker("Camera brand", selection: $draft.brand) {
                    ForEach(CameraBrand.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: draft.brand) { draft.applyBrandDefaults() }
            }

            HStack(spacing: Spacing.sm) {
                LabeledField("Name") { TextField("e.g. Bed cam", text: $draft.name).textFieldStyle(.roundedBorder) }
                if draft.brand != .customRTSP {
                    LabeledField(draft.brand == .cc2Internal ? "Printer IP (blank = same as printer)" : "Camera IP address") {
                        TextField("192.168.1.200", text: $draft.ip).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    }
                }
            }

            if draft.brand == .customRTSP {
                LabeledField("RTSP URL") {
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
                Button(draft.id == nil ? "Add & use camera" : "Save & use camera") {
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
                LabeledField("Username") { TextField("admin", text: $draft.username).textFieldStyle(.roundedBorder) }
                LabeledField("Password") { SecureField("Camera password", text: $draft.password).textFieldStyle(.roundedBorder) }
            }
            HStack(spacing: Spacing.sm) {
                LabeledField("RTSP port") { TextField("554", text: $draft.port).textFieldStyle(.roundedBorder).frame(width: 90) }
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
        }
    }

    private var urlPreview: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack {
                Text("Generated stream URL").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: "Copy URL", text: generatedURL)
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
            Text(generatedURL)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
                .padding(Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.sm))
        }
    }
}
