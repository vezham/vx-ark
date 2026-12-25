import Foundation
import Darwin

/// Site boundaries for password matching, adapted from Search (MIT).
/// If the system's suffix lookup is unavailable or cannot identify a suffix,
/// only an exact host matches.
enum PasswordSite {
    /// Default ports keep Ark's existing Keychain identity. On a custom port, a
    /// service is identified by its full origin, including the scheme.
    struct Origin: Sendable {
        let scheme: String
        let host: String
        let port: Int?

        init?(_ url: URL) {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host()?.lowercased(), !host.isEmpty,
                  url.user == nil, url.password == nil else { return nil }
            if let port = url.port {
                guard (1...65535).contains(port) else { return nil }
            } else if URLComponents(url: url, resolvingAgainstBaseURL: false)?.rangeOfPort != nil {
                return nil
            }
            self.scheme = scheme
            self.host = host
            self.port = url.port == (scheme == "https" ? 443 : 80) ? nil : url.port
        }

        var serialized: String {
            // URL.host() returns an IPv6 literal without its URL brackets.
            let authority = host.contains(":") ? "[\(host)]" : host
            return scheme + "://" + authority + (port.map { ":\($0)" } ?? "")
        }
        var key: String { port == nil ? host : serialized }
    }

    private static let suffixLookup: (@convention(c) (CFString) -> Bool)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CFNetwork.framework/CFNetwork", RTLD_NOW),
              let symbol = dlsym(handle, "_CFHostIsDomainTopLevel") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (CFString) -> Bool).self)
    }()

    static func sameSite(_ one: String, _ other: String) -> Bool {
        if one.contains("://") || other.contains("://") { return one == other }
        let left = one.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let right = other.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if !left.isEmpty && left == right { return true }
        guard let leftSite = registrable(left), let rightSite = registrable(right) else { return false }
        return leftSite == rightSite
    }

    static func registrable(_ host: String) -> String? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let lookup = suffixLookup, labels.count > 1, labels.allSatisfy({ !$0.isEmpty }),
              !host.contains(":"), !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              !lookup(host as CFString) else { return nil }
        for count in stride(from: labels.count - 1, through: 1, by: -1) {
            let suffix = labels.suffix(count).joined(separator: ".")
            if lookup(suffix as CFString) { return labels.suffix(count + 1).joined(separator: ".") }
        }
        return nil
    }
}
