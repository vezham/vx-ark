import Foundation
import SQLite3
import Security
import CommonCrypto

/// Firefox-family NSS password decoding adapted from Search (MIT; see THIRD-PARTY-NOTICES.md).
/// Modern Firefox profiles use a user-selected Firefox export.
enum GeckoPasswords {
    struct Source: Identifiable, Sendable {
        let name: String
        let directory: URL
        let requiresFirefoxExport: Bool
        var id: String { directory.path }
    }
    private enum Failure: Error { case unreadable, primaryPassword }

    static let exportHint = "In Firefox, open Passwords → … → Export Passwords. Delete the CSV after import. It’s unencrypted."

    // 142 is the earliest tested failure with logins.json. Keep direct import
    // for known earlier builds only. A missing version is not proof of compatibility.
    private static func usesLegacyFirefoxFormat(_ folder: URL) -> Bool {
        let info = folder.appendingPathComponent("compatibility.ini")
        guard info.resolvingSymlinksInPath().path == info.path,
              let metadata = try? info.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              metadata.isRegularFile == true, let size = metadata.fileSize, size <= 16384,
              let text = try? String(contentsOf: info, encoding: .utf8),
              let version = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("LastVersion=") }),
              let major = Int(version.dropFirst("LastVersion=".count).prefix(while: \.isNumber))
        else { return false }
        return (1..<142).contains(major)
    }

    static func sources() -> [Source] {
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let roots = [("Firefox", "Firefox/Profiles"), ("Zen", "zen/Profiles"), ("Zen", "Zen/Profiles"),
                     ("Floorp", "Floorp/Profiles"), ("LibreWolf", "librewolf/Profiles"),
                     ("Waterfox", "Waterfox/Profiles"), ("Mullvad", "MullvadBrowser/Profiles")]
        return roots.flatMap { name, path -> [Source] in
            let root = support.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            return ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).compactMap { path in
                let folder = path.resolvingSymlinksInPath().standardizedFileURL
                guard folder.deletingLastPathComponent() == root else { return nil }
                func exists(_ file: String) -> Bool {
                    FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
                }
                let firefox = name == "Firefox"
                let database = firefox && exists("logins.db")
                guard database || exists("logins.json") else { return nil }
                let export = firefox && (database || !usesLegacyFirefoxFormat(folder))
                guard export || exists("key4.db") else { return nil }
                return Source(name: "\(name) · \(folder.lastPathComponent)", directory: folder, requiresFirefoxExport: export)
            }
        }
    }

    static func run(_ source: Source) -> PasswordCSV.Report {
        var report = PasswordCSV.Report()
        guard !source.requiresFirefoxExport else { report.error = exportHint; return report }
        let keyFile = source.directory.appendingPathComponent("key4.db")
        let loginFile = source.directory.appendingPathComponent("logins.json")
        guard [keyFile, loginFile].allSatisfy({ $0.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == source.directory }) else {
            report.error = "Could not read this browser profile."; return report
        }
        let key: [UInt8]
        do { key = try masterKey(in: keyFile) }
        catch Failure.primaryPassword { report.error = "Ark couldn’t import these passwords directly. Export them as a CSV in your browser, then choose that file."; return report }
        catch { report.error = "Could not read this browser profile."; return report }
        guard let handle = try? FileHandle(forReadingFrom: loginFile) else { report.error = "Could not read this browser profile."; return report }
        defer { try? handle.close() }
        let limit = 16 * 1024 * 1024
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let logins = json["logins"] as? [[String: Any]] else { report.error = "The browser's password file is invalid or too large."; return report }
        for origin in json["disabledHosts"] as? [String] ?? [] {
            if Task.isCancelled { break }
            if let host = PasswordCSV.siteHost(origin) { report.neverSites.insert(host) }
        }
        for row in logins {
            if Task.isCancelled { break }
            guard let origin = row["hostname"] as? String, let url = URL(string: origin),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil, url.port == nil,
                  let encryptedUser = row["encryptedUsername"] as? String, encryptedUser.count <= 1_048_576,
                  let encryptedPassword = row["encryptedPassword"] as? String, encryptedPassword.count <= 1_048_576,
                  let user = decryptLogin(encryptedUser, master: key),
                  let password = decryptLogin(encryptedPassword, master: key), !password.isEmpty else { report.skipped += 1; continue }
            let status = PasswordVault.addImported(.init(host: host, account: user), password: password, scheme: scheme)
            if status == errSecSuccess { report.saved += 1 }
            else if status == errSecDuplicateItem { report.duplicates += 1 }
            else { report.skipped += 1 }
        }
        return report
    }

    private static func masterKey(in key4: URL) throws -> [UInt8] {

        var db: OpaquePointer?
        guard sqlite3_open_v2(key4.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw Failure.unreadable
        }
        defer { sqlite3_close(db) }

        // The global salt, and the check the empty password has to pass.
        var globalSalt: [UInt8] = []
        var item2: [UInt8] = []
        var meta: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT item1, item2 FROM metaData WHERE id = 'password'", -1, &meta, nil) == SQLITE_OK,
           sqlite3_step(meta) == SQLITE_ROW {
            globalSalt = blob(meta, 0)
            item2 = blob(meta, 1)
        }
        sqlite3_finalize(meta)
        guard !globalSalt.isEmpty, !item2.isEmpty else { throw Failure.unreadable }
        let password: [UInt8] = []
        guard let check = unwrap(item2, globalSalt: globalSalt, password: password),
              check.starts(with: Array("password-check".utf8))
        else { throw Failure.primaryPassword }

        // The wrapped key, in the nssPrivate row NSS marks with a fixed id.
        let wantedID = [0xf8] + [UInt8](repeating: 0, count: 14) + [0x01]
        var a11: [UInt8] = []
        var priv: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT a11, a102 FROM nssPrivate", -1, &priv, nil) == SQLITE_OK {
            while sqlite3_step(priv) == SQLITE_ROW {
                if blob(priv, 1) == wantedID { a11 = blob(priv, 0); break }
            }
        }
        sqlite3_finalize(priv)
        guard !a11.isEmpty, let key = unwrap(a11, globalSalt: globalSalt, password: password) else {
            throw Failure.unreadable
        }
        return key
    }

    /// One encrypted login field: base64 around a DER SEQUENCE of the key's
    /// id, the cipher with its IV, and the ciphertext. Newer profiles use
    /// AES-256-CBC, older ones 3DES-CBC; the DER says which.
    private static func decryptLogin(_ b64: String, master: [UInt8]) -> String? {
        guard let data = Data(base64Encoded: b64) else { return nil }
        let blob = [UInt8](data)
        guard let outer = tlv(blob, 0) else { return nil }
        let parts = items(outer.body)
        guard parts.count == 3 else { return nil }
        let cipher = items(parts[1].body)
        guard cipher.count == 2 else { return nil }
        let iv = cipher[1].body
        let ct = parts[2].body
        let plain: [UInt8]?
        let cipherOID = oid(cipher[0].body)
        if cipherOID == "2.16.840.1.101.3.4.1.42" {
            let realIV = iv.count == 14 ? [0x04, 0x0e] + iv : iv
            plain = decryptCBC(ct, algorithm: kCCAlgorithmAES128, key: master, iv: realIV, blockSize: kCCBlockSizeAES128)
        } else if cipherOID == "1.2.840.113549.3.7" {
            plain = decryptCBC(ct, algorithm: kCCAlgorithm3DES, key: Array(master.prefix(24)), iv: iv, blockSize: kCCBlockSize3DES)
        } else {
            return nil
        }
        return plain.flatMap { String(bytes: $0, encoding: .utf8) }
    }

    /// A key4.db entry — the check or the wrapped key — unwrapped with the
    /// empty password. Two ways it can be protected: PBES2 (PBKDF2-HMAC-SHA256
    /// then AES-256-CBC) in current Firefox, and PBE-SHA1-3DES before that.
    /// The DER around the ciphertext says which and carries the salts.
    private static func unwrap(_ blob: [UInt8], globalSalt: [UInt8], password: [UInt8]) -> [UInt8]? {
        guard let outer = tlv(blob, 0) else { return nil }
        let top = items(outer.body)
        guard top.count == 2 else { return nil }
        let algo = items(top[0].body)
        guard let algoOid = algo.first.map({ oid($0.body) }), algo.count == 2 else { return nil }
        let ciphertext = top[1].body

        if algoOid == "1.2.840.113549.1.5.13" {
            // PBES2. NSS feeds PBKDF2 the SHA-256 of the salt and the
            // password, and the real IV is the fourteen bytes it kept behind a
            // DER octet-string header.
            let params = items(algo[1].body)
            guard params.count == 2 else { return nil }
            let kdf = items(params[0].body)
            guard kdf.count == 2 else { return nil }
            let kp = items(kdf[1].body)
            guard kp.count >= 2 else { return nil }
            let entrySalt = kp[0].body
            // A corrupt file's count could be anything; NSS writes 10,000.
            guard kp[1].body.count <= 4 else { return nil }
            let rounds = integer(kp[1].body)
            guard (1...10_000_000).contains(rounds), !entrySalt.isEmpty else { return nil }
            let enc = items(params[1].body)
            guard enc.count == 2 else { return nil }
            let ck = sha256(globalSalt + password)
            guard let key = pbkdf2SHA256(ck, salt: entrySalt, rounds: rounds, length: 32) else { return nil }
            let iv = [0x04, 0x0e] + enc[1].body
            return decryptCBC(ciphertext, algorithm: kCCAlgorithmAES128, key: key, iv: iv, blockSize: kCCBlockSizeAES128)
        }
        if algoOid == "1.2.840.113549.1.12.5.1.3" {
            // PBE-SHA1-3DES. A chain of SHA-1 and HMAC-SHA-1 over the salts
            // ends in the 3DES key and its IV.
            let params = items(algo[1].body)
            guard let entrySalt = params.first?.body else { return nil }
            let hp = sha1(globalSalt + password)
            let chp = sha1(hp + entrySalt)
            var pes = entrySalt
            if pes.count < 20 { pes += [UInt8](repeating: 0, count: 20 - pes.count) } else { pes = Array(pes.prefix(20)) }
            let k1 = hmacSHA1(chp, pes + entrySalt)
            let tk = hmacSHA1(chp, pes)
            let k2 = hmacSHA1(chp, tk + entrySalt)
            let k = k1 + k2
            return decryptCBC(ciphertext, algorithm: kCCAlgorithm3DES, key: Array(k.prefix(24)), iv: Array(k.suffix(8)), blockSize: kCCBlockSize3DES)
        }
        return nil
    }

    // MARK: - the little that reads DER, and CommonCrypto

    /// One DER element at an offset: its tag, its content, and where the next
    /// begins. Enough to walk NSS's key and login structures, no more.
    private static func tlv(_ b: [UInt8], _ i: Int) -> (tag: UInt8, body: [UInt8], next: Int)? {
        guard i + 1 < b.count else { return nil }
        let tag = b[i]
        var j = i + 1
        var len = Int(b[j]); j += 1
        if len & 0x80 != 0 {
            // At most four bytes of length: nothing in key4.db is longer,
            // and more would overflow what they add up to.
            let n = len & 0x7f
            guard n > 0, n <= 4, j + n <= b.count else { return nil }
            len = 0
            for _ in 0..<n { len = (len << 8) | Int(b[j]); j += 1 }
        }
        guard len >= 0, j + len <= b.count else { return nil }
        return (tag, Array(b[j..<j + len]), j + len)
    }

    /// The elements of a constructed value, in order.
    private static func items(_ body: [UInt8]) -> [(tag: UInt8, body: [UInt8])] {
        var out: [(UInt8, [UInt8])] = []
        var i = 0
        while let one = tlv(body, i) { out.append((one.tag, one.body)); i = one.next }
        return out
    }

    /// An object identifier as its dotted string.
    private static func oid(_ body: [UInt8]) -> String {
        guard let first = body.first else { return "" }
        var parts = [Int(first) / 40, Int(first) % 40]
        var value = 0
        for byte in body.dropFirst() {
            guard value <= (Int.max >> 7) else { return "" }
            value = (value << 7) | Int(byte & 0x7f)
            if byte & 0x80 == 0 { parts.append(value); value = 0 }
        }
        return parts.map(String.init).joined(separator: ".")
    }

    /// An unsigned integer, as key4.db's are small.
    private static func integer(_ body: [UInt8]) -> Int {
        body.reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func sha256(_ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(b, CC_LONG(b.count), &out)
        return out
    }

    private static func sha1(_ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CC_SHA1(b, CC_LONG(b.count), &out)
        return out
    }

    private static func hmacSHA1(_ key: [UInt8], _ message: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA1), key, key.count, message, message.count, &out)
        return out
    }

    private static func pbkdf2SHA256(_ pass: [UInt8], salt: [UInt8], rounds: Int, length: Int) -> [UInt8]? {
        guard !pass.isEmpty, !salt.isEmpty, rounds > 0, rounds <= Int(UInt32.max) else { return nil }
        var out = [UInt8](repeating: 0, count: length)
        let status = pass.withUnsafeBufferPointer { p in
            salt.withUnsafeBufferPointer { s in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    UnsafeRawPointer(p.baseAddress!).assumingMemoryBound(to: Int8.self), pass.count,
                    s.baseAddress!, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                    &out, length
                )
            }
        }
        return status == kCCSuccess ? out : nil
    }

    /// CBC decryption with PKCS#7 padding stripped, for AES-256 or 3DES.
    private static func decryptCBC(_ data: [UInt8], algorithm: Int, key: [UInt8], iv: [UInt8], blockSize: Int) -> [UInt8]? {
        // CommonCrypto reads a whole block of IV, whatever the array holds.
        guard !data.isEmpty, iv.count == blockSize else { return nil }
        var out = [UInt8](repeating: 0, count: data.count + blockSize)
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCDecrypt), CCAlgorithm(algorithm), CCOptions(kCCOptionPKCS7Padding),
            key, key.count, iv,
            data, data.count,
            &out, out.count, &moved
        )
        guard status == kCCSuccess else { return nil }
        return Array(out.prefix(moved))
    }

    private static func blob(_ statement: OpaquePointer?, _ column: Int32) -> [UInt8] {
        guard sqlite3_column_bytes(statement, column) <= 1_048_576,
              let bytes = sqlite3_column_blob(statement, column) else { return [] }
        return [UInt8](Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column))))
    }
}
