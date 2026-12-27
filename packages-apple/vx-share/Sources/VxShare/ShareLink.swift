import CryptoKit
import Foundation

public enum ShareError: LocalizedError {
    case invalid, unavailable, oversized, account, accountRestricted, accountUnavailable, conflict

    case keyUnavailable(String)
    case keychain

    public var errorDescription: String? {
        switch self {
        case .keyUnavailable: "This link’s key is missing on this device. Check iCloud Keychain, retry on the original device, or revoke the link."
        case .keychain: "Couldn’t access the sharing key. Unlock your device and try again."
        case .invalid: "Check the complete sharing link, including the part after #."
        case .unavailable: "This link was revoked or is unavailable."
        case .oversized: "This collection is too large for a link. Share it as a file instead."
        case .account: "Sign in to iCloud to manage links."
        case .accountRestricted: "This device restricts iCloud access. Check its restrictions before managing links."
        case .accountUnavailable: "iCloud is temporarily unavailable. Check Apple Account alerts in Settings and try again."
        case .conflict: "This link changed on another device. Close and reopen the sharing panel."
        }
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
    }

    init(canonical value: String, count: Int) throws {
        let length = (count * 8 + 5) / 6
        let padding = String(repeating: "=", count: (4 - length % 4) % 4)
        guard value.utf8.count == length,
              let data = Data(base64Encoded: value.replacingOccurrences(of: "_", with: "/")
                .replacingOccurrences(of: "-", with: "+") + padding),
              data.count == count, data.base64URL == value else { throw ShareError.invalid }
        self = data
    }
}

/// The same UUID has a compact path representation and a stable authenticated name.
struct SnapshotID: Sendable, Equatable {
    let product: String
    private let bytes: Data

    init(product: String, compact: String? = nil) throws {
        guard product.wholeMatch(of: #/[a-z][a-z0-9]{0,23}/#) != nil else { throw ShareError.invalid }
        self.product = product
        if let compact {
            bytes = try Data(canonical: compact, count: 16)
        } else {
            var uuid = UUID().uuid
            bytes = withUnsafeBytes(of: &uuid) { Data($0) }
        }
    }

    var compact: String { bytes.base64URL }
    var name: String { product + "-" + bytes.map { String(format: "%02x", $0) }.joined() }
}

public struct SnapshotLink: Sendable {
    let reference: SnapshotID
    let key: SymmetricKey
    public var id: String { reference.name }
    public static let maximumBytes = 700_000

    public init(product: String) throws {
        reference = try SnapshotID(product: product)
        key = SymmetricKey(size: .bits256)
    }

    init(reference: SnapshotID, key: SymmetricKey) throws {
        guard key.bitCount == 256 else { throw ShareError.invalid }
        self.reference = reference
        self.key = key
    }

    public var url: URL {
        let secret = key.withUnsafeBytes { Data($0).base64URL }
        return URL(string: "https://go.vezham.app/\(reference.product)/\(reference.compact)#\(secret)")!
    }

    public init(_ value: String, product: String) throws {
        let prefix = "https://go.vezham.app/\(product)/"
        guard value.hasPrefix(prefix), value.utf8.count == prefix.utf8.count + 22 + 1 + 43 else {
            throw ShareError.invalid
        }
        let parts = value.dropFirst(prefix.count).split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw ShareError.invalid }
        reference = try SnapshotID(product: product, compact: String(parts[0]))
        key = try SymmetricKey(data: Data(canonical: String(parts[1]), count: 32))
        guard url.absoluteString == value else { throw ShareError.invalid }
    }

    public func seal(_ data: Data) throws -> Data {
        guard data.count <= Self.maximumBytes else { throw ShareError.oversized }
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(id.utf8))
        guard let combined = box.combined else { throw ShareError.invalid }
        return combined
    }

    public func open(_ bytes: Data) throws -> Data {
        guard (28...Self.maximumBytes + 28).contains(bytes.count) else { throw ShareError.invalid }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key, authenticating: Data(id.utf8))
        } catch { throw ShareError.invalid }
    }
}
