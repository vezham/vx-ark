import Foundation
import CryptoKit
import CommonCrypto
import SQLite3

/// Dia sidebar database primitives, adapted from Search (MIT; see THIRD-PARTY-NOTICES.md).
/// The caller must read bounded files and obtain the key only during an explicit import.
enum DiaSidebarDatabase {
    static let page = 4096
    static let reserve = 80
    private static let saltKey = Data(base64Encoded: "iOe1Ue/XtonbieE/5m1nAgewvWQlePHRcKnoU10EyOM=")!

    /// Chromium's macOS Safe Storage derivation. The passphrase is obtained only
    /// by the caller performing an explicit import and is never persisted here.
    static func stretchedKey(passphrase: String) -> [UInt8]? {
        let password = Array(passphrase.utf8)
        guard !password.isEmpty else { return nil }
        let salt = Array("saltysalt".utf8)
        var output = [UInt8](repeating: 0, count: 16)
        let status = password.withUnsafeBufferPointer { pass in
            salt.withUnsafeBufferPointer { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                    UnsafeRawPointer(pass.baseAddress!).assumingMemoryBound(to: Int8.self), password.count,
                    bytes.baseAddress!, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                    &output, output.count)
            }
        }
        return status == kCCSuccess ? output : nil
    }

    /// A database's key: HKDF-SHA256 over Chromium's stretched Safe Storage
    /// key, salted with HMAC-SHA256 of the label under Dia's salt key; the
    /// label is "profile/<folder>/tabs".
    static func key(root: [UInt8], profile: String) -> Data {
        let label = Data("profile/\(profile)/tabs".utf8)
        let salt = Data(HMAC<SHA256>.authenticationCode(for: label, using: SymmetricKey(data: saltKey)))
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(root)), salt: salt, info: label, outputByteCount: 32)
        return key.withUnsafeBytes { Data($0) }
    }

    /// The database as plain SQLite, with the committed pages of its write-
    /// ahead log laid over it (Dia keeps it open, and what changed last is
    /// often only there). SQLCipher page authentication and WAL checksums are
    /// verified before accepting the snapshot.
    static func decrypt(main: Data, wal: Data?, key: Data) -> Data? {
        let limit = 256 << 20
        guard main.count <= limit, main.count >= page, main.count % page == 0, key.count == 32 else { return nil }
        let salt = main.prefix(16).map { $0 ^ 0x3a }
        var authenticationKey = [UInt8](repeating: 0, count: 32)
        let derivation = key.withUnsafeBytes { password in
            salt.withUnsafeBufferPointer { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                    password.baseAddress!.assumingMemoryBound(to: Int8.self), key.count,
                    bytes.baseAddress!, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), 2,
                    &authenticationKey, authenticationKey.count)
            }
        }
        guard derivation == kCCSuccess else { return nil }
        let macKey = SymmetricKey(data: authenticationKey)
        var pages: [Int: Data] = [:]
        var count = main.count / page
        for index in 0..<count { pages[index + 1] = main.subdata(in: index * page..<(index + 1) * page) }
        if let wal, !wal.isEmpty {
            guard wal.count <= limit, wal.count >= 32, [0x377f0682, 0x377f0683].contains(int(wal, 0)),
                  int(wal, 4) == 3_007_000, int(wal, 8) == page else { return nil }
            let bigEndian = int(wal, 0) == 0x377f0683
            var checksum = walChecksum(wal, range: 0..<24, bigEndian: bigEndian, seed: (0, 0))
            guard checksum.0 == UInt32(int(wal, 24)), checksum.1 == UInt32(int(wal, 28)) else { return nil }
            let salt = wal.subdata(in: 16..<24)
            var pending: [Int: Data] = [:]
            var at = 32
            // A frame: its page's number, the database's size after it when
            // it ends a transaction, the log's salt, then the page. Frames of
            // an older log carry another salt; frames after the last commit
            // belong to a transaction never finished.
            while at + 24 + page <= wal.count, wal.subdata(in: at + 8..<at + 16) == salt {
                let number = int(wal, at)
                guard number >= 1, number <= limit / page else { break }
                var next = walChecksum(wal, range: at..<(at + 8), bigEndian: bigEndian, seed: checksum)
                next = walChecksum(wal, range: (at + 24)..<(at + 24 + page), bigEndian: bigEndian, seed: next)
                guard next.0 == UInt32(int(wal, at + 16)), next.1 == UInt32(int(wal, at + 20)) else { break }
                checksum = next
                pending[number] = wal.subdata(in: at + 24..<at + 24 + page)
                let size = int(wal, at + 4)
                if size > 0 {
                    pages.merge(pending) { $1 }
                    pending = [:]
                    count = size
                }
                at += 24 + page
            }
        }
        guard count >= 1, count <= limit / page, count <= pages.count else { return nil }
        var out = Data(capacity: count * page)
        for number in 1...count {
            guard let encrypted = pages[number], let plain = decrypt(page: encrypted, number: number, key: key, macKey: macKey) else { return nil }
            out.append(plain)
        }
        // The right key makes the first page SQLite's header: pages of 4096,
        // 80 bytes reserved, the payload fractions 64, 32, 32.
        guard out.count >= 100, out[16] == 0x10, out[17] == 0, out[20] == UInt8(reserve),
              out[21] == 64, out[22] == 32, out[23] == 32 else { return nil }
        // The committed WAL pages are already merged into this standalone copy.
        // SQLite must not look for a separate WAL when opening the decrypted snapshot.
        out[18] = 1
        out[19] = 1
        return out
    }

    private static func decrypt(page data: Data, number: Int, key: Data, macKey: SymmetricKey) -> Data? {
        // The first page starts with the key's salt where SQLite's own
        // header would be; the rest are encrypted whole.
        let start = number == 1 ? 16 : 0
        var authenticated = data.subdata(in: start..<page - 64)
        var pageNumber = UInt32(number).littleEndian
        withUnsafeBytes(of: &pageNumber) { authenticated.append(contentsOf: $0) }
        guard HMAC<SHA512>.isValidAuthenticationCode(data.suffix(64), authenticating: authenticated, using: macKey) else { return nil }
        let body = data.subdata(in: start..<page - reserve)
        let iv = data.subdata(in: page - reserve..<page - reserve + 16)
        var plain = Data(count: body.count)
        var moved = 0
        let status = plain.withUnsafeMutableBytes { out in
            body.withUnsafeBytes { input in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0, k.baseAddress, key.count, v.baseAddress,
                                input.baseAddress, body.count, out.baseAddress, body.count, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess, moved == body.count else { return nil }
        return (number == 1 ? Data("SQLite format 3\0".utf8) : Data()) + plain + Data(count: reserve)
    }

    private static func int(_ data: Data, _ at: Int) -> Int {
        data.subdata(in: at..<at + 4).reduce(0) { $0 << 8 | Int($1) }
    }

    private static func walChecksum(_ data: Data, range: Range<Int>, bigEndian: Bool,
                                    seed: (UInt32, UInt32)) -> (UInt32, UInt32) {
        var (first, second) = seed
        func word(_ offset: Int) -> UInt32 {
            let bytes = (0..<4).map { UInt32(data[offset + $0]) }
            return bigEndian ? (bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3])
                : (bytes[3] << 24 | bytes[2] << 16 | bytes[1] << 8 | bytes[0])
        }
        for offset in stride(from: range.lowerBound, to: range.upperBound, by: 8) {
            first = first &+ word(offset) &+ second
            second = second &+ word(offset + 4) &+ first
        }
        return (first, second)
    }

    /// Parse a decrypted snapshot without modifying the source database.
    static func spaces(from plain: Data, profile: String) -> [ImportedData.Space]? {
        guard plain.count >= 100, plain.count <= 256 << 20 else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_MEMORY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        guard let buffer = sqlite3_malloc64(UInt64(plain.count)) else { return nil }
        plain.withUnsafeBytes { bytes in _ = memcpy(buffer, bytes.baseAddress!, plain.count) }
        let bytes = buffer.assumingMemoryBound(to: UInt8.self)
        // SQLite's in-memory deserializer requires rollback-mode header bytes;
        // committed WAL pages have already been merged into the snapshot.
        bytes[18] = 1
        bytes[19] = 1
        let flags = UInt32(SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_READONLY)
        guard sqlite3_deserialize(db, "main", bytes, Int64(plain.count), Int64(plain.count), flags) == SQLITE_OK else { return nil }
        func rows(_ sql: String) -> [[String: String]]? {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            var result: [[String: String]] = []
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW, result.count < 200_000 {
                var row: [String: String] = [:]
                for i in 0..<sqlite3_column_count(stmt) {
                    if let name = sqlite3_column_name(stmt, i), let value = sqlite3_column_text(stmt, i) {
                        row[String(cString: name)] = String(cString: value)
                    }
                }
                result.append(row)
                status = sqlite3_step(stmt)
            }
            return status == SQLITE_DONE ? result : nil
        }
        guard let nodes = rows("SELECT id, kind, entity_id, parent_id, space_id FROM nodes WHERE deleted_at IS NULL ORDER BY \"order\", id"),
              let groups = rows("SELECT id, title FROM tab_groups"),
              let panes = rows("SELECT p.id AS id, p.custom_title AS custom, w.url AS url, w.title AS title FROM content_panes p JOIN web_contents w ON w.content_pane_id = p.id"),
              let allSpaces = rows("SELECT id, title, theme FROM spaces ORDER BY creation_date, id")
                ?? rows("SELECT id, title FROM spaces ORDER BY creation_date, id") else { return nil }
        var children: [String: [[String: String]]] = [:]
        for node in nodes { if let parent = node["parent_id"] { children[parent, default: []].append(node) } }
        var groupsByID: [String: String] = [:]
        for group in groups { if let id = group["id"], groupsByID[id] == nil { groupsByID[id] = group["title"] ?? "Folder" } }
        var panesByID: [String: [String: String]] = [:]
        for pane in panes { if let id = pane["id"], panesByID[id] == nil { panesByID[id] = pane } }
        return allSpaces.prefix(200).compactMap { space in
            guard let spaceID = space["id"], !spaceID.isEmpty else { return nil }
            var pins: [ImportedData.Space.Pin] = []
            var folders: [ImportedData.Space.Folder] = []
            var favorites: [(title: String, url: URL)] = []
            var visited = Set<String>()
            func walk(_ node: [String: String], parent: String?, depth: Int, favorite: Bool) {
                guard depth < 64, pins.count + favorites.count < 5000, let nodeID = node["id"], visited.insert(nodeID).inserted else { return }
                let entityID = node["entity_id"] ?? ""
                switch node["kind"] {
                case "content_pane":
                    guard let pane = panesByID[entityID], let raw = pane["url"], let url = URL(string: raw),
                          ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false,
                          url.user == nil, url.password == nil else { return }
                    let title = [pane["custom"], pane["title"]].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? url.host() ?? raw
                    if favorite { favorites.append((title, url)) }
                    else { pins.append(.init(title: title, url: url, folderID: parent)) }
                case "group":
                    let folderID = "dia-node-\(nodeID)"
                    if !favorite { folders.append(.init(sourceID: folderID, name: groupsByID[entityID] ?? "Folder", parentID: parent, isExpanded: nil)) }
                    for child in children[nodeID] ?? [] { walk(child, parent: favorite ? nil : folderID, depth: depth + 1, favorite: favorite) }
                case "tab":
                    for child in children[nodeID] ?? [] { walk(child, parent: parent, depth: depth + 1, favorite: favorite) }
                default: break
                }
            }
            for container in nodes where container["space_id"] == spaceID && ["favorites", "pinned_container"].contains(container["kind"] ?? "") {
                for child in children[container["id"] ?? ""] ?? [] {
                    walk(child, parent: nil, depth: 0, favorite: container["kind"] == "favorites")
                }
            }
            // Search groups Dia's named themes by colour; use Ark's equivalent hue.
            let hue: Double?
            switch space["theme"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "blue", "sky", "cyan", "teal": hue = 208
            case "green", "sage", "mint": hue = 135
            case "orange", "yellow", "peach", "amber": hue = 24
            case "red", "pink", "coral", "rose", "plum": hue = 340
            case "purple", "violet", "lavender", "indigo": hue = 276
            default: hue = nil
            }
            return ImportedData.Space(sourceID: "dia:\(profile):\(spaceID)", name: space["title"] ?? "Space", pinned: pins, folders: folders, open: [], favorites: favorites, themeHue: hue)
        }
    }
}
