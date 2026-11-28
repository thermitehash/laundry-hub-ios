import Foundation
import Security

/// Generic-password Keychain storage shared with the widget and intents
/// through a keychain access group. Falls back to the app's default group
/// when the entitlement is missing (unsigned simulator builds, unit tests).
public struct KeychainStore: Sendable {
    public let service: String
    public let accessGroup: String?

    public init(service: String, accessGroup: String?) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func data(_ key: String) -> Data? {
        for group in groups {
            var query = baseQuery(key, group: group)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess { return result as? Data }
        }
        return nil
    }

    @discardableResult
    public func set(_ data: Data, for key: String) -> Bool {
        for group in groups {
            let query = baseQuery(key, group: group)
            SecItemDelete(query as CFDictionary)
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecSuccess { return true }
            if status != errSecMissingEntitlement { return false }
        }
        return false
    }

    public func remove(_ key: String) {
        for group in groups { SecItemDelete(baseQuery(key, group: group) as CFDictionary) }
    }

    public func codable<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        data(key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    @discardableResult
    public func setCodable<T: Encodable>(_ value: T, for key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return set(data, for: key)
    }

    private var groups: [String?] { accessGroup.map { [$0, nil] } ?? [nil] }

    private func baseQuery(_ key: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }
}
