import Foundation
import Security
import LocalAuthentication

/// API keys live in the macOS Keychain. Nothing secret is ever written
/// to the repo, UserDefaults, or logs.
enum KeychainStore {
    private static let vault = KeychainVault(service: Bundle.main.bundleIdentifier?.hasPrefix("com.meeting-scribe.qa") == true ? "com.meeting-scribe.qa.llm" : "com.meeting-scribe.llm")

    static func contains(account: String) -> Bool { vault.contains(account: account) }
    static func read(account: String) -> String? { vault.read(account: account) }
    @discardableResult static func save(_ secret: String, account: String) -> Bool { vault.save(secret, account: account) }
    @discardableResult static func delete(account: String) -> Bool { vault.delete(account: account) }
}

/// OS boundary with an explicit namespace; status checks never request secret data.
struct KeychainVault: Sendable {
    let service: String

    @discardableResult
    func save(_ secret: String, account: String) -> Bool {
        guard let data = secret.data(using: .utf8) else { return false }
        let query = baseQuery(account)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    func read(account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func contains(account: String) -> Bool {
        var query = baseQuery(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var metadata: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &metadata) == errSecSuccess
    }

    @discardableResult func delete(account: String) -> Bool {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseAuthenticationContext as String: context
        ]
    }
}
