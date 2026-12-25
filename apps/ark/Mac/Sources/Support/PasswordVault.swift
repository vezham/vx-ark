import Foundation
import Security

/// Ark-owned passwords in the login keychain. Secrets are fetched only on explicit request.
/// The account and host are attributes; no password is placed in user defaults or snapshots.
enum PasswordVault {
    struct Entry: Identifiable, Hashable, Sendable {
        let host: String
        let account: String
        var id: String { host + "\u{1}" + account }
    }

    private static let service = "app.vezham.ark.passwords"

    static func matches(_ entry: Entry, site: PasswordSite.Origin) -> Bool {
        PasswordSite.sameSite(entry.host, site.key) && (site.scheme == "https" || permitsHTTP(entry))
    }

    private static func identity(_ entry: Entry) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: entry.id]
    }

    static func list() -> Result<[Entry], OSStatusError> {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return .success([]) }
        guard status == errSecSuccess else { return .failure(.init(status)) }
        guard let rows = result as? [[String: Any]] else { return .failure(.init(errSecDecode)) }
        return .success(rows.compactMap { row in
            guard let id = row[kSecAttrAccount as String] as? String,
                  let split = id.firstIndex(of: "\u{1}") else { return nil }
            return Entry(host: String(id[..<split]), account: String(id[id.index(after: split)...]))
        }.sorted { ($0.host, $0.account) < ($1.host, $1.account) })
    }

    static func password(for entry: Entry) -> Result<String, OSStatusError> {
        var query = identity(entry)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return .failure(.init(status)) }
        guard let data = result as? Data, let password = String(data: data, encoding: .utf8) else { return .failure(.init(errSecDecode)) }
        return .success(password)
    }

    /// Older and manually added entries default to HTTPS-only.
    static func permitsHTTP(_ entry: Entry) -> Bool {
        var query = identity(entry)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let attributes = result as? [String: Any] else { return false }
        return (attributes[kSecAttrDescription as String] as? String) == "http"
    }

    /// Compare an already-entered password only when Keychain can answer without UI.
    /// Failure or an item owned by another signature leaves the save offer available.
    static func matchesWithoutPrompt(_ entry: Entry, password: String) -> Bool {
        guard let candidate = password.data(using: .utf8) else { return false }
        var query = identity(entry)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return false }
        return data == candidate
    }

    static func save(_ entry: Entry, password: String, scheme: String = "https") -> OSStatus {
        guard !entry.host.isEmpty, !password.isEmpty, !entry.host.contains("\u{1}"),
              !entry.account.contains("\u{1}"), ["http", "https"].contains(scheme),
              let data = password.data(using: .utf8) else { return errSecParam }
        let key = identity(entry)
        // A manual entry defaults to HTTPS; a page save records its actual scheme.
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrDescription as String: scheme]
        let status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        var item = key.merging(fields) { _, value in value }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil)
    }

    static func remove(_ entry: Entry) -> OSStatus { SecItemDelete(identity(entry) as CFDictionary) }

    /// Imported entries never overwrite an existing account. Remember the source
    /// scheme so a future autofill implementation can distinguish HTTP from HTTPS.
    static func addImported(_ entry: Entry, password: String, scheme: String) -> OSStatus {
        guard !entry.host.isEmpty, !entry.host.contains("\u{1}"), !entry.account.contains("\u{1}"),
              !password.isEmpty, ["http", "https"].contains(scheme), let data = password.data(using: .utf8)
        else { return errSecParam }
        var item = identity(entry)
        item[kSecValueData as String] = data
        item[kSecAttrDescription as String] = scheme
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil)
    }
}

struct OSStatusError: LocalizedError {
    let status: OSStatus
    init(_ status: OSStatus) { self.status = status }
    var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)" }
}
