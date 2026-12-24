import Foundation

enum CameraBrand: String, CaseIterable, Codable, Identifiable {
    case hikvision = "Hikvision"
    case dahua = "Dahua"
    case cc2Internal = "CC2 Internal"
    case customRTSP = "Custom RTSP"

    var id: String { rawValue }

    /// The raw values are stored with the cameras; people read these.
    var title: String {
        switch self {
        case .hikvision, .dahua: return rawValue
        case .cc2Internal: return "Yazıcı"
        case .customRTSP: return "RTSP"
        }
    }

    var defaultPort: Int {
        self == .cc2Internal ? 8080 : 554
    }

    var defaultChannel: Int {
        self == .hikvision ? 101 : 1
    }

    var usesCredentials: Bool {
        self == .hikvision || self == .dahua
    }

    var requiresHost: Bool {
        usesCredentials
    }
}

struct CameraProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var brand: CameraBrand
    var ip: String
    var port = 554
    var username = "admin"
    var password = ""
    var channel = 101
    var subtype = 0
    var customURL = ""

    static let keychainService = "filament-camera"

    static func cc2Internal() -> CameraProfile {
        CameraProfile(name: "CC2 Cam", brand: .cc2Internal, ip: "", port: CameraBrand.cc2Internal.defaultPort, username: "", channel: 1)
    }

    var trimmedHost: String { ip.trimmingCharacters(in: .whitespacesAndNewlines) }

    var effectiveUsername: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "admin" : trimmed
    }

    var isConfigured: Bool {
        brand.requiresHost ? !trimmedHost.isEmpty : true
    }

    func resolvedPassword() -> String? {
        if !password.isEmpty { return password }
        return KeychainPasswords.read(service: Self.keychainService, account: effectiveUsername)
    }

    func streamURL(printerHost: String) -> String {
        switch brand {
        case .hikvision:
            return "rtsp://\(credentialPrefix)\(trimmedHost):\(port)/Streaming/Channels/\(channel)"
        case .dahua:
            return "rtsp://\(credentialPrefix)\(trimmedHost):\(port)/cam/realmonitor?channel=\(channel)&subtype=\(subtype)"
        case .cc2Internal:
            let host = trimmedHost.isEmpty ? printerHost.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedHost
            return "http://\(host):\(port > 0 ? port : brand.defaultPort)/mjpeg"
        case .customRTSP:
            return customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// The same camera on its main stream, which carries the full resolution of the sensor.
    var onMainStream: CameraProfile {
        var main = self
        switch brand {
        case .hikvision: main.channel = channel < 100 ? channel * 100 + 1 : channel / 100 * 100 + 1
        case .dahua: main.subtype = 0
        case .cc2Internal, .customRTSP: break
        }
        return main
    }

    /// Lists the picture sizes a Hikvision camera supports. Other brands send their largest picture without being asked.
    var capabilitiesURL: URL? {
        guard brand == .hikvision, !trimmedHost.isEmpty else { return nil }
        return URL(string: "http://\(trimmedHost)/ISAPI/Streaming/channels/\(channel)/capabilities")
    }

    func snapshotURL(size: SnapshotSize? = nil) -> URL? {
        guard !trimmedHost.isEmpty else { return nil }
        switch brand {
        case .hikvision:
            let query = size.map { "?videoResolutionWidth=\($0.width)&videoResolutionHeight=\($0.height)" } ?? ""
            return URL(string: "http://\(trimmedHost)/ISAPI/Streaming/channels/\(channel)/picture\(query)")
        case .dahua: return URL(string: "http://\(trimmedHost)/cgi-bin/snapshot.cgi?channel=\(channel)")
        case .cc2Internal, .customRTSP: return nil
        }
    }

    private var credentialPrefix: String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let user = effectiveUsername.addingPercentEncoding(withAllowedCharacters: allowed) ?? effectiveUsername
        guard !password.isEmpty else { return "\(user)@" }
        let secret = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? password
        return "\(user):\(secret)@"
    }
}

struct SnapshotSize: Hashable, Sendable {
    let width: Int
    let height: Int

    /// Reads the largest size from `<videoResolutionWidth opt="1280,1920">` and its matching height list.
    static func largest(inHikvisionCapabilities xml: String) -> SnapshotSize? {
        func options(_ tag: String) -> [Int] {
            guard let start = xml.range(of: "<\(tag) opt=\""),
                  let end = xml.range(of: "\"", range: start.upperBound..<xml.endIndex) else { return [] }
            return xml[start.upperBound..<end.lowerBound].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        let widths = options("videoResolutionWidth"), heights = options("videoResolutionHeight")
        guard widths.count == heights.count else { return nil }
        return zip(widths, heights).map(SnapshotSize.init).max { $0.width * $0.height < $1.width * $1.height }
    }
}

struct CameraRepository {
    private static let profilesKey = "cc2.cameras.v1"
    private static let tilesKey = "cc2.cameraTiles.v1"
    private static let selectedKey = "cc2.selectedCameraID.v1"

    private let defaults = UserDefaults.standard

    func loadProfiles() -> [CameraProfile] {
        if let data = defaults.data(forKey: Self.profilesKey),
           let profiles = try? JSONDecoder().decode([CameraProfile].self, from: data),
           !profiles.isEmpty {
            return profiles
        }
        let seeded = [CameraProfile.cc2Internal()]
        save(seeded)
        return seeded
    }

    func save(_ profiles: [CameraProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: Self.profilesKey)
    }

    func loadTilePreferences() -> [UUID: CameraTilePreference] {
        guard let data = defaults.data(forKey: Self.tilesKey) else { return [:] }
        return (try? JSONDecoder().decode([UUID: CameraTilePreference].self, from: data)) ?? [:]
    }

    func save(_ preferences: [UUID: CameraTilePreference]) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: Self.tilesKey)
    }

    func loadSelectedID() -> UUID? {
        defaults.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:))
    }

    func saveSelectedID(_ id: UUID?) {
        defaults.set(id?.uuidString, forKey: Self.selectedKey)
    }
}

enum KeychainPasswords {
    private static let environmentKey = "CAMERA_PASSWORD"
    private static let securityTool = "/usr/bin/security"

    static func read(service: String, account: String) -> String? {
        if let override = ProcessInfo.processInfo.environment[environmentKey], !override.isEmpty {
            return override
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: securityTool)
        process.arguments = ["find-generic-password", "-s", service, "-a", account, "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let password = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        return password.isEmpty ? nil : password
    }
}
