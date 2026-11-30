import Foundation
import Security

/// Password CSV parsing adapted from Search (MIT; see THIRD-PARTY-NOTICES.md).
/// Reads only a user-selected file and never writes a copy of it.
enum PasswordCSV {
    struct Report: Sendable {
        var saved = 0
        var duplicates = 0
        var skipped = 0
        var neverSites: Set<String> = []
        var error: String?
    }

    static func siteHost(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return host
    }

    static func run(file: URL) -> Report {
        var report = Report()
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: file) else { report.error = "Could not read the selected file."; return report }
        defer { try? handle.close() }
        let limit = 4 * 1024 * 1024
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
              let text = String(data: data, encoding: .utf8),
              let rows = parse(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text), !rows.isEmpty else {
            report.error = "Choose a valid UTF-8 CSV file no larger than 4 MB."
            return report
        }
        let header = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased() }
        func column(_ names: [String]) -> Int? { header.firstIndex { names.contains($0) } }
        guard let site = column(["url", "login_uri", "website", "site"]),
              let user = column(["username", "login_username", "user", "email"]),
              let secret = column(["password", "login_password"]) else {
            report.error = "The CSV needs website, username and password columns."
            return report
        }
        for row in rows.dropFirst() {
            if Task.isCancelled { break }
            guard row.count > max(site, max(user, secret)), !row[secret].isEmpty else { report.skipped += 1; continue }
            var raw = row[site].trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.contains("://") { raw = "https://" + raw }
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host()?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil,
                  url.port == nil else { report.skipped += 1; continue }
            let status = PasswordVault.addImported(.init(host: host, account: row[user]), password: row[secret], scheme: scheme)
            if status == errSecSuccess { report.saved += 1 }
            else if status == errSecDuplicateItem { report.duplicates += 1 }
            else { report.skipped += 1 }
        }
        return report
    }

    private static func parse(_ text: String) -> [[String]]? {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closedQuote = false
        var index = text.startIndex
        while index < text.endIndex {
            if Task.isCancelled { return nil }
            let character = text[index]
            if quoted {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex && text[next] == "\"" { field.append("\""); index = next }
                    else { quoted = false; closedQuote = true }
                } else { field.append(character) }
            } else {
                switch character {
                case "\"":
                    guard field.isEmpty && !closedQuote else { return nil }
                    quoted = true
                case ",": row.append(field); field = ""; closedQuote = false
                case "\n", "\r", "\r\n":
                    row.append(field); field = ""; closedQuote = false
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    guard rows.count <= 10_001 else { return nil }
                    row = []
                default:
                    guard !closedQuote else { return nil }
                    field.append(character)
                }
            }
            index = text.index(after: index)
        }
        guard !quoted else { return nil }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows.count <= 10_001 ? rows : nil
    }
}
