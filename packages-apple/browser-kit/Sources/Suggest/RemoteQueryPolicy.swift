import Foundation

/// Search suggestions should not transmit addresses, paths or likely credentials.
/// Adapted from Search's EngineSuggest.sendable (MIT); see THIRD-PARTY-NOTICES.md.
public enum RemoteQueryPolicy {
    public static func allows(_ input: String, shortcuts: [SearchShortcut] = []) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80, !text.contains(where: \.isNewline),
              URLNormalizer.urlIfNavigable(text) == nil,
              !shortcuts.contains(where: { $0.resolve(text) != nil }) else { return false }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        let first = tokens.first.map(String.init) ?? text
        if first.first?.isLetter == true, let colon = first.firstIndex(of: ":"),
           first.index(after: colon) < first.endIndex,
           first[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || "+.-".contains($0) }) { return false }
        if first.hasPrefix("/") || first.hasPrefix("~") || first.hasPrefix("./") || first.hasPrefix("../")
            || text.contains("\\") { return false }
        for token in tokens {
            if tokens.count == 1, token.contains(".") || token.contains("/") { return false }
            if token.contains("@"), token.contains(".") { return false }
            if secretLike(token) { return false }
        }
        return true
    }

    private static func secretLike<S: StringProtocol>(_ token: S) -> Bool {
        let letters = token.contains(where: \.isLetter)
        let digits = token.contains(where: \.isNumber)
        if token.count >= 12, letters, digits { return true }
        if token.count >= 9, digits, token.allSatisfy({ $0.isNumber || $0 == "-" }) { return true }
        if token.count >= 24, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+/=_-".contains($0)) }) {
            return true
        }
        return false
    }
}
