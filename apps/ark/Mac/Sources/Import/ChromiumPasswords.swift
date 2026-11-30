import Foundation
import Security
import SQLite3
import CommonCrypto

/// Chromium password import adapted from Search (MIT; see THIRD-PARTY-NOTICES.md).
/// No keychain key or password is read while discovering sources.
enum ChromiumPasswords {
    struct Source: Identifiable, Sendable {
        let name: String
        let directory: URL
        let service: String
        let account: String
        var id: String { directory.path }
    }

    static func sources() -> [Source] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let known: [(String, String, String, String)] = [
            ("Arc", "Arc/User Data", "Arc Safe Storage", "Arc"),
            ("Dia", "Dia/User Data", "Dia Safe Storage", "Dia"),
            ("Chrome", "Google/Chrome", "Chrome Safe Storage", "Chrome"),
            ("Brave", "BraveSoftware/Brave-Browser", "Brave Safe Storage", "Brave"),
            ("Edge", "Microsoft Edge", "Microsoft Edge Safe Storage", "Microsoft Edge"),
            ("Vivaldi", "Vivaldi", "Vivaldi Safe Storage", "Vivaldi"),
            ("Chromium", "Chromium", "Chromium Safe Storage", "Chromium"),
            ("Chrome Beta", "Google/Chrome Beta", "Chrome Safe Storage", "Chrome"),
            ("Chrome Dev", "Google/Chrome Dev", "Chrome Safe Storage", "Chrome"),
            ("Chrome Canary", "Google/Chrome Canary", "Chrome Safe Storage", "Chrome"),
            ("Opera", "com.operasoftware.Opera", "Opera Safe Storage", "Opera"),
            ("Opera GX", "com.operasoftware.OperaGX", "Opera Safe Storage", "Opera"),
            ("Helium", "net.imput.helium", "Helium Storage Key", "Helium"),
            ("Comet", "Comet", "Comet Safe Storage", "Comet"),
            ("Thorium", "Thorium", "Thorium Safe Storage", "Thorium"),
            ("Naver Whale", "Naver/Whale", "Whale Safe Storage", "Whale"),
            ("Island", "Island", "Island Safe Storage", "Island"),
            ("Sidekick", "Sidekick", "Sidekick Safe Storage", "Sidekick"),
            ("Ardia", "com.ardia.browser/Chromium", "Ardia Safe Storage", "Ardia"),
        ]
        return known.flatMap { name, path, service, account -> [Source] in
            let browser = root.appendingPathComponent(path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
            let directories = [browser] + ((try? FileManager.default.contentsOfDirectory(at: browser, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            return directories.compactMap { folder in
                let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
                guard resolved == browser || resolved.deletingLastPathComponent() == browser,
                      ["Login Data", "Login Data For Account"].contains(where: {
                          FileManager.default.fileExists(atPath: resolved.appendingPathComponent($0).path)
                      }) else { return nil }
                let suffix = resolved == browser ? "" : " · \(resolved.lastPathComponent)"
                return Source(name: name + suffix, directory: resolved, service: service, account: account)
            }
        }
    }

    static func run(_ source: Source) -> PasswordCSV.Report {
        var report = PasswordCSV.Report()
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: source.service,
            kSecAttrAccount as String: source.account, kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ] as CFDictionary, &result)
        guard status == errSecSuccess, let bytes = result as? Data,
              let password = String(data: bytes, encoding: .utf8),
              let key = DiaSidebarDatabase.stretchedKey(passphrase: password) else {
            report.error = "Could not access the browser’s Safe Storage key."
            return report
        }
        var opened = false
        for filename in ["Login Data", "Login Data For Account"] {
            if Task.isCancelled { break }
            let file = source.directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: file.path),
                  file.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == source.directory else { continue }
            var db: OpaquePointer?
            guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { sqlite3_close(db); continue }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 1000)
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT origin_url, username_value, password_value, blacklisted_by_user FROM logins", -1, &statement, nil) == SQLITE_OK,
                  let statement else { continue }
            defer { sqlite3_finalize(statement) }
            opened = true
            while !Task.isCancelled && sqlite3_step(statement) == SQLITE_ROW {
                guard let origin = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) else { report.skipped += 1; continue }
                if sqlite3_column_int(statement, 3) != 0 {
                    if let host = PasswordCSV.siteHost(origin) { report.neverSites.insert(host) }
                    continue
                }
                guard
                      let url = URL(string: origin), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil, url.port == nil,
                      sqlite3_column_bytes(statement, 2) <= 1_048_576,
                      let blob = sqlite3_column_blob(statement, 2) else { report.skipped += 1; continue }
                let encrypted = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 2)))
                guard let secret = decrypt(encrypted, key: key), !secret.isEmpty else { report.skipped += 1; continue }
                let user = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                let saved = PasswordVault.addImported(.init(host: host, account: user), password: secret, scheme: scheme)
                if saved == errSecSuccess { report.saved += 1 }
                else if saved == errSecDuplicateItem { report.duplicates += 1 }
                else { report.skipped += 1 }
            }
        }
        if !opened && !Task.isCancelled { report.error = "Could not read the browser’s password database." }
        return report
    }

    private static func decrypt(_ blob: Data, key: [UInt8]) -> String? {
        guard blob.count > 3, blob.prefix(3) == Data("v10".utf8) else { return nil }
        let body = [UInt8](blob.dropFirst(3)), iv = [UInt8](repeating: 0x20, count: 16)
        var output = [UInt8](repeating: 0, count: body.count + kCCBlockSizeAES128), length = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES128), CCOptions(kCCOptionPKCS7Padding),
                             key, key.count, iv, body, body.count, &output, output.count, &length)
        guard status == kCCSuccess else { return nil }
        let plain = Data(output.prefix(length))
        if let text = String(data: plain, encoding: .utf8) { return text }
        return plain.count > 32 ? String(data: plain.dropFirst(32), encoding: .utf8) : nil
    }
}
