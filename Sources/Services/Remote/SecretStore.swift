import Foundation
import Security

/// Secrets of the phone and AI features, in the login keychain.
enum SecretStore {
    enum Item: String {
        case geminiKey = "3dprint-gemini"
        case relayPairing = "3dprint-relay"
    }

    private static let account = "3dprint"

    static func read(_ item: Item) -> Data? {
        var query = attributes(item)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func save(_ data: Data?, as item: Item) throws {
        guard let data else {
            SecItemDelete(attributes(item) as CFDictionary)
            return
        }
        var status = SecItemUpdate(attributes(item) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = attributes(item)
            query[kSecValueData] = data
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            throw OperationError(message: String(localized: "The keychain refused to save: \(reason)"))
        }
    }

    private static func attributes(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: item.rawValue, kSecAttrAccount: account]
    }
}
