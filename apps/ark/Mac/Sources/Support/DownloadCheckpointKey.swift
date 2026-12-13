import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// WebKit resume data may include authenticated request headers. Only ciphertext
/// goes into the local downloads list, with a device-only key in the login Keychain.
@MainActor
enum DownloadCheckpointKey {
    private static var cached: SymmetricKey?

    static func seal(_ data: Data) -> Data? {
        guard let key = key(create: true) else { return nil }
        return try? AES.GCM.seal(data, using: key).combined
    }

    static func open(_ data: Data) -> Data? {
        guard let key = key(create: false), let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    private static func key(create: Bool) -> SymmetricKey? {
        if let cached { return cached }
        #if DEBUG
        // Disposable QA processes share a temporary key without accessing the login Keychain.
        let env = ProcessInfo.processInfo.environment
        if env["ARK_COLUMNS_CHECK"] != nil {
            guard let encoded = env["ARK_QA_DOWNLOAD_KEY"], let bytes = Data(base64Encoded: encoded),
                  bytes.count == 32 else { return nil }
            return SymmetricKey(data: bytes)
        }
        #endif
        guard let identifier = Bundle.main.bundleIdentifier else { return nil }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: identifier + ".download-resume",
            kSecAttrAccount as String: "local"
        ]
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = identity
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
            cached = SymmetricKey(data: bytes)
        } else if status == errSecItemNotFound, create {
            let key = SymmetricKey(size: .bits256)
            var attributes = identity
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            if SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess { cached = key }
        }
        return cached
    }
}
