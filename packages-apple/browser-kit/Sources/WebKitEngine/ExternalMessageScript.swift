#if os(macOS)
import Foundation
import WebKit

/// Installs only a compatibility name. WebKit enforces the live destination and private access.
@available(macOS 15.4, *)
enum ExternalMessageScript {
    private static func supported(_ pattern: String) -> Bool {
        guard let separator = pattern.range(of: "://"),
              ["*", "http", "https"].contains(String(pattern[..<separator.lowerBound])),
              (try? WKWebExtension.MatchPattern(string: pattern)) != nil else { return false }
        let rest = pattern[separator.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return false }
        var host = String(rest[..<slash]).lowercased()
        if let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") { host = String(host[..<colon]) }
        guard !host.isEmpty, host != "*" else { return false }
        if host.hasPrefix("*.") {
            let base = host.dropFirst(2)
            guard base.contains("."), !base.contains("*") else { return false }
        } else if host.contains("*") { return false }
        return !host.split(separator: ".").dropLast().contains("google")
    }

    static func make(_ listings: [String: [String]]) -> WKUserScript? {
        let filtered = listings.compactMapValues { patterns -> [String]? in
            let values = Array(Set(patterns.filter(supported))).sorted()
            return values.isEmpty ? nil : values
        }
        guard !filtered.isEmpty,
              let url = Bundle.module.url(forResource: "external-message", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let data = try? JSONSerialization.data(withJSONObject: filtered, options: .sortedKeys),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return WKUserScript(source: source.replacingOccurrences(of: "__ARK_EXTERNAL_LISTINGS__", with: json),
                            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }
}
#endif
