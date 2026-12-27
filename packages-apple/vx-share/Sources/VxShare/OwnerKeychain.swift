import CryptoKit
import Foundation
import Security

/// Synchronizable items use the signed app's default access group. Never fall back to a file or receipt.
struct OwnerKeychain: Sendable {
    let container: String
    let user: String
    let receipt: String

    func account(for id: SnapshotID) -> String {
        "\(user)/\(receipt)/\(id.name)"
    }

    private func query(_ id: SnapshotID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "VxShare.\(container)",
            kSecAttrAccount as String: account(for: id),
            kSecAttrSynchronizable as String: true,
            kSecUseDataProtectionKeychain as String: true
        ]
    }

    func insert(_ link: SnapshotLink) throws {
        var item = query(link.reference)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        item[kSecValueData as String] = link.key.withUnsafeBytes { Data($0) }
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { throw ShareError.conflict }
        guard status == errSecSuccess else { throw ShareError.keychain }
    }

    func load(_ id: SnapshotID) throws -> SnapshotLink {
        var item = query(id)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { throw ShareError.keyUnavailable(id.compact) }
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            throw ShareError.keychain
        }
        return try SnapshotLink(reference: id, key: SymmetricKey(data: data))
    }

    func remove(_ id: SnapshotID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ShareError.keychain }
    }
}
