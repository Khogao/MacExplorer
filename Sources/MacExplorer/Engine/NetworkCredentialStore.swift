import Foundation
import Security

public protocol NetworkCredentialStoring: Sendable {
    func loadPassword(for locationID: UUID, account: String) -> String?
    @discardableResult func savePassword(_ password: String, for locationID: UUID, account: String) -> Bool
    func deletePassword(for locationID: UUID, account: String)
}

public struct KeychainNetworkCredentialStore: NetworkCredentialStoring {
    private let service: String

    public init(service: String = "com.khogao.MacExplorer.nas") {
        self.service = service
    }

    private func keychainAccount(locationID: UUID, account: String) -> String {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(locationID.uuidString):\(cleanAccount)"
    }

    public func loadPassword(for locationID: UUID, account: String) -> String? {
        let accountKey = keychainAccount(locationID: locationID, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8),
              !password.isEmpty else {
            return nil
        }
        return password
    }

    @discardableResult
    public func savePassword(_ password: String, for locationID: UUID, account: String) -> Bool {
        let accountKey = keychainAccount(locationID: locationID, account: account)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        guard !password.isEmpty, let data = password.data(using: .utf8) else {
            return true
        }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    public func deletePassword(for locationID: UUID, account: String) {
        let accountKey = keychainAccount(locationID: locationID, account: account)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        SecItemDelete(deleteQuery as CFDictionary)
    }
}

public final class InMemoryNetworkCredentialStore: NetworkCredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    private func storageKey(locationID: UUID, account: String) -> String {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(locationID.uuidString):\(cleanAccount)"
    }

    public func loadPassword(for locationID: UUID, account: String) -> String? {
        let key = storageKey(locationID: locationID, account: account)
        return lock.withLock { storage[key] }
    }

    @discardableResult
    public func savePassword(_ password: String, for locationID: UUID, account: String) -> Bool {
        let key = storageKey(locationID: locationID, account: account)
        lock.withLock {
            if password.isEmpty {
                storage.removeValue(forKey: key)
            } else {
                storage[key] = password
            }
        }
        return true
    }

    public func deletePassword(for locationID: UUID, account: String) {
        let key = storageKey(locationID: locationID, account: account)
        lock.withLock {
            _ = storage.removeValue(forKey: key)
        }
    }
}
