import Foundation
import Security

// MARK: - KeychainStore
//
// Minimal wrapper around the Security framework's keychain APIs for
// storing the `accessToken` / `refreshToken` pair (plus the
// session-bound metadata). API doc explicitly calls out:
//   "Store accessToken and refreshToken in Keychain (never UserDefaults)."
// — so this is the canonical place for that.
//
// Every member is `nonisolated`. The project default is MainActor
// isolation; since this struct is stateless and the underlying Security
// APIs are thread-safe, opting members out of MainActor lets the auth
// session and other services consume it from any context (including
// nonisolated init default values).

enum KeychainError: Error, LocalizedError {
    case unhandled(OSStatus)
    case dataConversion

    var errorDescription: String? {
        switch self {
        case .unhandled(let status):
            return "Keychain error (status \(status))."
        case .dataConversion:
            return "Couldn't convert data to/from keychain format."
        }
    }
}

struct KeychainStore: Sendable {
    /// Logical identifier for the service the keychain entry belongs
    /// to. Using the bundle id is the standard convention; lets
    /// multiple builds (Debug/Release/TestFlight) share data when they
    /// share a bundle id, and keeps it isolated otherwise.
    private let service: String

    nonisolated init(service: String? = nil) {
        self.service = service ?? Bundle.main.bundleIdentifier ?? "com.mclime.app"
    }

    // MARK: - Codable Read / Write

    /// Stores `value` under `key`, encoding it as JSON. Overwrites any
    /// existing entry. Items are written with `kSecAttrAccessibleAfterFirstUnlock`
    /// so they're available to background refreshes after the user has
    /// unlocked the device once (typical for auth tokens).
    nonisolated func set<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try JSONEncoder().encode(value)
        try setData(data, forKey: key)
    }

    /// Reads the entry stored under `key` and decodes it. Returns
    /// `nil` if no entry exists. Throws on decode / unexpected status.
    nonisolated func get<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        guard let data = try getData(forKey: key) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    nonisolated func delete(forKey key: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        // `errSecItemNotFound` is fine — caller asked us to ensure the
        // entry doesn't exist, and it doesn't.
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandled(status)
        }
    }

    // MARK: - Internal

    nonisolated private func setData(_ data: Data, forKey key: String) throws {
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]

        // Try update first (faster path when the entry already exists),
        // fall back to add if there's nothing there yet.
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var addQuery = baseQuery
            for (k, v) in attributes { addQuery[k] = v }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandled(addStatus)
            }
        default:
            throw KeychainError.unhandled(updateStatus)
        }
    }

    nonisolated private func getData(forKey key: String) throws -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unhandled(status)
        }
    }
}
