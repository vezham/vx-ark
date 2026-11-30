import Foundation
import Darwin

/// Site boundaries for password matching, adapted from Search (MIT).
/// If the system's suffix lookup is unavailable or cannot identify a suffix,
/// only an exact host matches.
enum PasswordSite {
    private static let suffixLookup: (@convention(c) (CFString) -> Bool)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CFNetwork.framework/CFNetwork", RTLD_NOW),
              let symbol = dlsym(handle, "_CFHostIsDomainTopLevel") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (CFString) -> Bool).self)
    }()

    static func sameSite(_ one: String, _ other: String) -> Bool {
        let left = one.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let right = other.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if !left.isEmpty && left == right { return true }
        guard let leftSite = registrable(left), let rightSite = registrable(right) else { return false }
        return leftSite == rightSite
    }

    private static func registrable(_ host: String) -> String? {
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
