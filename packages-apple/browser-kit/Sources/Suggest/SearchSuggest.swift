import Foundation

/// A keyword and an HTTP(S) search template containing one `%s` placeholder.
public struct SearchShortcut: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var keyword: String
    public var template: String

    public init(keyword: String, template: String) {
        self.id = UUID()
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = template.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "{searchTerms}", with: "%s")
        self.template = address.contains("://") ? address : "https://" + address
    }

    public var isValid: Bool {
        let marker = "ARKSEARCHPLACEHOLDER"
        guard !keyword.isEmpty, !keyword.contains(where: \.isWhitespace),
              !template.localizedCaseInsensitiveContains(marker),
              template.components(separatedBy: "%s").count == 2,
              let components = URLComponents(string: template.replacingOccurrences(of: "%s", with: marker)),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.port.map({ (1...65535).contains($0) }) ?? true,
              let host = components.host, !host.isEmpty, !host.localizedCaseInsensitiveContains(marker), components.user == nil, components.password == nil,
              [components.percentEncodedPath, components.percentEncodedQuery, components.percentEncodedFragment]
                .contains(where: { $0?.contains(marker) == true }) else { return false }
        return true
    }

    public func resolve(_ input: String) -> URL? {
        guard isValid, let split = input.firstIndex(where: \.isWhitespace),
              input[..<split].caseInsensitiveCompare(keyword) == .orderedSame else { return nil }
        let query = input[split...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        return url(forQuery: query)
    }

    public func url(forQuery query: String) -> URL? {
        guard isValid else { return nil }
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: template.replacingOccurrences(of: "%s", with: encoded))
    }
}

public enum SearchEngine: Hashable, Sendable, Codable {
    case google
    case custom(name: String, search: SearchShortcut, suggestions: SearchShortcut?)
    case duckDuckGo
    /// Brave Search Suggest API (official, needs a subscription token; free tier available).
    case brave(apiKey: String)

    public var name: String {
        switch self {
        case .custom(let name, _, _): name
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .brave: "Brave"
        }
    }

    public func searchURL(for query: String) -> URL {
        var c: URLComponents
        switch self {
        case .custom(_, let search, _): return search.url(forQuery: query) ?? URL(string: "about:blank")!
        case .google: c = URLComponents(string: "https://www.google.com/search")!
        case .duckDuckGo: c = URLComponents(string: "https://duckduckgo.com/")!
        case .brave: c = URLComponents(string: "https://search.brave.com/search")!
        }
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        return c.url!
    }

    func suggestRequest(for query: String) -> URLRequest? {
        var c: URLComponents
        switch self {
        case .custom(_, _, let suggestions):
            guard URLNormalizer.urlIfNavigable(query) == nil,
                  let url = suggestions?.url(forQuery: query), url.scheme?.lowercased() == "https" else { return nil }
            return URLRequest(url: url, timeoutInterval: 2)
        case .google:
            // Unofficial endpoint used by most third-party browsers. The "chrome" client adds
            // suggestion types (QUERY / NAVIGATION) and relevance scores to ["q", [s...]].
            c = URLComponents(string: "https://suggestqueries.google.com/complete/search")!
            c.queryItems = [.init(name: "client", value: "chrome"), .init(name: "q", value: query)]
        case .duckDuckGo:
            // Unofficial. With type=list returns ["q", ["s1", ...]].
            c = URLComponents(string: "https://duckduckgo.com/ac/")!
            c.queryItems = [.init(name: "q", value: query), .init(name: "type", value: "list")]
        case .brave:
            c = URLComponents(string: "https://api.search.brave.com/res/v1/suggest/search")!
            c.queryItems = [.init(name: "q", value: query), .init(name: "count", value: "8")]
        }
        var req = URLRequest(url: c.url!, timeoutInterval: 2)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if case .brave(let key) = self {
            req.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        }
        return req
    }

    /// Parses a suggest response body into plain query strings.
    public func parseSuggestions(_ data: Data) -> [String] {
        parseHits(data).filter { $0.url == nil }.map(\.text)
    }

    /// Parses a suggest response into queries and, where the engine offers them, site links.
    public func parseHits(_ data: Data) -> [RemoteHit] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        switch self {
        case .google:
            guard let arr = json as? [Any], arr.count >= 2, let list = arr[1] as? [Any] else { return [] }
            let texts = list.compactMap { $0 as? String }
            let meta = arr.count >= 5 ? arr[4] as? [String: Any] : nil
            let types = meta?["google:suggesttype"] as? [String] ?? []
            let rel = (meta?["google:suggestrelevance"] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue }
            return texts.enumerated().compactMap { i, text in
                let type = i < types.count ? types[i] : "QUERY"
                let relevance = i < rel.count ? rel[i] : nil
                if type == "NAVIGATION" {
                    guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true else { return nil }
                    return RemoteHit(text: URLNormalizer.displayHost(url), url: url, relevance: relevance)
                }
                // Skip calculator/entity/personal rows we can't render faithfully.
                guard type == "QUERY" || type.isEmpty else { return nil }
                return RemoteHit(text: text, url: nil, relevance: relevance)
            }
        default:
            return legacyParse(json).map { RemoteHit(text: $0, url: nil, relevance: nil) }
        }
    }

    private func legacyParse(_ json: Any) -> [String] {
        switch self {
        case .google, .duckDuckGo, .custom:
            guard let arr = json as? [Any], arr.count >= 2, let list = arr[1] as? [Any] else { return [] }
            return list.compactMap { $0 as? String }
        case .brave:
            guard let obj = json as? [String: Any],
                  let results = obj["results"] as? [[String: Any]] else { return [] }
            return results.compactMap { $0["query"] as? String }
        }
    }
}

public struct RemoteHit: Hashable, Sendable {
    public let text: String
    public let url: URL?
    /// Engine-provided relevance (Google: roughly 0...1500), if any.
    public let relevance: Double?
}
