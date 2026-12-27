import Foundation

struct CameraRepository {
    private static let profilesKey = "cc2.cameras.v1"
    private static let tilesKey = "cc2.cameraTiles.v1"
    private static let selectedKey = "cc2.selectedCameraID.v1"
    private static let sharedKey = "cc2.sharedCameraID.v1"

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

    func loadSharedID() -> UUID? {
        defaults.string(forKey: Self.sharedKey).flatMap(UUID.init(uuidString:))
    }

    func saveSharedID(_ id: UUID?) {
        defaults.set(id?.uuidString, forKey: Self.sharedKey)
    }
}
