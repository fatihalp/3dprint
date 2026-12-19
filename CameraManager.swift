import AppKit
import Foundation
import SwiftUI

// MARK: - Camera Brand & Profile Models

enum CameraBrand: String, CaseIterable, Codable, Identifiable {
    case hikvision = "Hikvision"
    case dahua = "Dahua"
    case cc2Internal = "CC2 Internal"
    case customRTSP = "Custom RTSP"

    var id: String { rawValue }

    var defaultPort: Int {
        switch self {
        case .hikvision, .dahua, .customRTSP: return 554
        case .cc2Internal: return 8080
        }
    }

    var defaultChannel: Int {
        switch self {
        case .hikvision: return 101
        case .dahua: return 1
        case .cc2Internal, .customRTSP: return 1
        }
    }
}

struct CameraProfile: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var brand: CameraBrand
    var ip: String
    var port: Int = 554
    var username: String = "admin"
    var password: String = ""
    var channel: Int = 101
    var subtype: Int = 0
    var customURL: String = ""

    /// Auto-built RTSP URL (displayed to user and used for RTSP/ffmpeg capture)
    func rtspURL(printerIP: String) -> String {
        let cleanIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let creds: String
        if !user.isEmpty && !password.isEmpty {
            creds = "\(user):\(password)@"
        } else if !user.isEmpty {
            creds = "\(user)@"
        } else {
            creds = ""
        }

        switch brand {
        case .hikvision:
            return "rtsp://\(creds)\(cleanIP):\(port)/Streaming/Channels/\(channel)"
        case .dahua:
            return "rtsp://\(creds)\(cleanIP):\(port)/cam/realmonitor?channel=\(channel)&subtype=\(subtype)"
        case .cc2Internal:
            let targetIP = cleanIP.isEmpty ? printerIP.trimmingCharacters(in: .whitespacesAndNewlines) : cleanIP
            return "http://\(targetIP):\(port > 0 ? port : 8080)/mjpeg"
        case .customRTSP:
            return customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// URL-encoded RTSP URL safe for ffmpeg when passwords contain '@' or special characters
    func ffmpegRTSPURL(printerIP: String) -> String {
        if brand == .customRTSP {
            return customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let cleanIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encUser = username.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: allowed) ?? username
        let encPass = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? password
        let creds: String
        if !encUser.isEmpty && !encPass.isEmpty {
            creds = "\(encUser):\(encPass)@"
        } else if !encUser.isEmpty {
            creds = "\(encUser)@"
        } else {
            creds = ""
        }

        switch brand {
        case .hikvision:
            return "rtsp://\(creds)\(cleanIP):\(port)/Streaming/Channels/\(channel)"
        case .dahua:
            return "rtsp://\(creds)\(cleanIP):\(port)/cam/realmonitor?channel=\(channel)&subtype=\(subtype)"
        case .cc2Internal:
            let targetIP = cleanIP.isEmpty ? printerIP.trimmingCharacters(in: .whitespacesAndNewlines) : cleanIP
            return "http://\(targetIP):\(port > 0 ? port : 8080)/mjpeg"
        case .customRTSP:
            return customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Fast HTTP Digest JPEG snapshot URL (native on Hikvision & Dahua, requires zero external tools)
    func httpSnapshotURL() -> URL? {
        let cleanIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIP.isEmpty else { return nil }
        switch brand {
        case .hikvision:
            return URL(string: "http://\(cleanIP)/ISAPI/Streaming/channels/\(channel)/picture")
        case .dahua:
            return URL(string: "http://\(cleanIP)/cgi-bin/snapshot.cgi?channel=\(channel)")
        case .cc2Internal, .customRTSP:
            return nil
        }
    }
}

// MARK: - Persistence Store

enum CameraStore {
    private static let key = "cc2.cameras.v1"
    private static let selectedKey = "cc2.selectedCameraID.v1"

    static func load(defaultPrinterIP: String) -> [CameraProfile] {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([CameraProfile].self, from: data),
           !decoded.isEmpty {
            return decoded
        }

        // Migrate existing default Hikvision + CC2 cameras
        let env = ProcessInfo.processInfo.environment
        let defaultHost = (env["CAMERA_HOST"] ?? "http://192.168.99.46")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let defaultUser = env["CAMERA_USER"] ?? "admin"
        let defaultPass = KeychainHelper.readPassword(service: "filament-camera", account: defaultUser) ?? ""

        let initial = [
            CameraProfile(
                name: "External",
                brand: .hikvision,
                ip: defaultHost,
                port: 554,
                username: defaultUser,
                password: defaultPass,
                channel: 101,
                subtype: 0
            ),
            CameraProfile(
                name: "CC2 Cam",
                brand: .cc2Internal,
                ip: "",
                port: 8080,
                username: "",
                password: "",
                channel: 1,
                subtype: 0
            )
        ]
        save(initial)
        return initial
    }

    static func save(_ cameras: [CameraProfile]) {
        if let data = try? JSONEncoder().encode(cameras) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func loadSelectedID() -> UUID? {
        guard let str = UserDefaults.standard.string(forKey: selectedKey) else { return nil }
        return UUID(uuidString: str)
    }

    static func saveSelectedID(_ id: UUID?) {
        UserDefaults.standard.set(id?.uuidString, forKey: selectedKey)
    }
}

// MARK: - Optional ffmpeg RTSP Frame Grabber

enum RTSPGrabber {
    static func findFFmpeg() -> String? {
        for path in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func fetchFrame(rtspURL: String) async throws -> Data {
        guard let ffmpeg = findFFmpeg() else {
            throw NSError(
                domain: "RTSPGrabber",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Direct RTSP capture requires ffmpeg (install via: brew install ffmpeg). Hikvision & Dahua cameras work automatically via HTTP snapshot without ffmpeg."]
            )
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: ffmpeg)
                proc.arguments = [
                    "-hide_banner",
                    "-loglevel", "error",
                    "-rtsp_transport", "tcp",
                    "-i", rtspURL,
                    "-frames:v", "1",
                    "-f", "image2pipe",
                    "-vcodec", "mjpeg",
                    "-"
                ]
                let stdout = Pipe()
                let stderr = Pipe()
                proc.standardOutput = stdout
                proc.standardError = stderr
                do {
                    try proc.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let outData = stdout.fileHandleForReading.readDataToEndOfFile()
                let errData = stderr.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 && !outData.isEmpty {
                    continuation.resume(returning: outData)
                } else {
                    let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(throwing: NSError(
                        domain: "RTSPGrabber",
                        code: Int(proc.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: (msg?.isEmpty == false) ? msg! : "RTSP capture failed (exit \(proc.terminationStatus))"]
                    ))
                }
            }
        }
    }
}

// MARK: - Spacious Camera Manager Sheet (Hikvision / Dahua / CC2 / Custom RTSP)

struct CameraManagerSheet: View {
    @ObservedObject var camera: CameraViewModel
    let printerIP: String
    @Binding var isPresented: Bool

    @State private var editingID: UUID?
    @State private var name: String = ""
    @State private var brand: CameraBrand = .hikvision
    @State private var ip: String = ""
    @State private var port: String = "554"
    @State private var username: String = "admin"
    @State private var password: String = ""
    @State private var channel: String = "101"
    @State private var subtype: Int = 0
    @State private var customURL: String = ""
    @State private var copiedURL = false

    private var previewProfile: CameraProfile {
        CameraProfile(
            id: editingID ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(brand.rawValue) (\(ip))" : name.trimmingCharacters(in: .whitespacesAndNewlines),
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

    private var generatedRTSP: String {
        previewProfile.rtspURL(printerIP: printerIP)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack {
                HStack(spacing: 12) {
                    Image(systemName: "video.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.accentColor)
                        .frame(width: 40, height: 40)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Camera Manager")
                            .font(.system(size: 20, weight: .semibold))
                        Text("Hikvision, Dahua, CC2 Internal & Custom RTSP")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Button("Done") { isPresented = false }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }

            Divider().opacity(0.35)

            HStack(alignment: .top, spacing: 20) {
                // Left: Saved Cameras List
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("CAMERAS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(action: { startNewCamera() }) {
                            Label("Add New", systemImage: "plus")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(camera.cameras) { cam in
                                let isSelected = (editingID == cam.id)
                                let isActive = (camera.selectedCameraID == cam.id)
                                Button(action: { loadIntoForm(cam) }) {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(isActive ? Color.green : Color.secondary.opacity(0.35))
                                            .frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cam.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text(cam.brand == .cc2Internal ? "CC2 Internal" : "\(cam.brand.rawValue) · \(cam.ip.isEmpty ? "—" : cam.ip)")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(width: 210)

                Divider().opacity(0.35)

                // Right: Add / Edit Form
                VStack(alignment: .leading, spacing: 14) {
                    Text(editingID == nil ? "Add Camera" : "Edit Camera")
                        .font(.system(size: 15, weight: .semibold))

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Camera Brand")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.secondary)
                        Picker("", selection: $brand) {
                            ForEach(CameraBrand.allCases) { b in
                                Text(b.rawValue).tag(b)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: brand) { newBrand in
                            port = String(newBrand.defaultPort)
                            channel = String(newBrand.defaultChannel)
                            if name.isEmpty || CameraBrand.allCases.map(\.rawValue).contains(name) {
                                name = newBrand.rawValue
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Name")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("e.g. Bed Cam", text: $name)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14))
                                .controlSize(.large)
                        }

                        if brand != .customRTSP {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(brand == .cc2Internal ? "Printer IP (blank = auto)" : "Camera IP Address")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                TextField("192.168.1.200", text: $ip)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 14, design: .monospaced))
                                    .controlSize(.large)
                            }
                        }
                    }

                    if brand == .customRTSP {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("RTSP URL")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("rtsp://user:pass@192.168.1.200:554/stream", text: $customURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 13.5, design: .monospaced))
                                .controlSize(.large)
                        }
                    } else if brand == .hikvision || brand == .dahua {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Username")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                TextField("admin", text: $username)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 14, design: .monospaced))
                                    .controlSize(.large)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Password (visible)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                TextField("Camera password", text: $password)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 14, design: .monospaced))
                                    .controlSize(.large)
                            }
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("RTSP Port")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                TextField("554", text: $port)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 14, design: .monospaced))
                                    .frame(width: 90)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(brand == .hikvision ? "Channel (101=Main, 102=Sub)" : "Channel (1, 2...)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.secondary)
                                TextField(brand == .hikvision ? "101" : "1", text: $channel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 14, design: .monospaced))
                                    .frame(width: 110)
                            }
                            if brand == .dahua {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("Stream")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.secondary)
                                    Picker("", selection: $subtype) {
                                        Text("Main (0)").tag(0)
                                        Text("Sub (1)").tag(1)
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .frame(width: 150)
                                }
                            }
                            Spacer()
                        }
                    }

                    // Auto-generated RTSP URL preview
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Generated Stream URL")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button(copiedURL ? "Copied" : "Copy URL") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(generatedRTSP, forType: .string)
                                copiedURL = true
                                Task {
                                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                                    copiedURL = false
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.accentColor)
                        }
                        Text(generatedRTSP)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 10) {
                        if let id = editingID, camera.cameras.count > 1 {
                            Button("Delete", role: .destructive) {
                                camera.deleteCamera(id: id, printerIP: printerIP)
                                if let first = camera.cameras.first {
                                    loadIntoForm(first)
                                } else {
                                    startNewCamera()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }

                        Spacer()

                        Button(editingID == nil ? "Add & Use Camera" : "Save & Use Camera") {
                            let saved = previewProfile
                            camera.saveCamera(saved, activate: true, printerIP: printerIP)
                            editingID = saved.id
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(brand != .cc2Internal && brand != .customRTSP && ip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: 390)
        }
        .padding(24)
        .frame(width: 720)
        .onAppear {
            if let active = camera.activeCamera {
                loadIntoForm(active)
            } else if let first = camera.cameras.first {
                loadIntoForm(first)
            } else {
                startNewCamera()
            }
        }
    }

    private func startNewCamera() {
        editingID = nil
        brand = .hikvision
        name = ""
        ip = ""
        port = "554"
        username = "admin"
        password = ""
        channel = "101"
        subtype = 0
        customURL = ""
    }

    private func loadIntoForm(_ cam: CameraProfile) {
        editingID = cam.id
        name = cam.name
        brand = cam.brand
        ip = cam.ip
        port = String(cam.port)
        username = cam.username
        password = cam.password
        channel = String(cam.channel)
        subtype = cam.subtype
        customURL = cam.customURL
    }
}
