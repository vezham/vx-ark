import WebKit

public enum HTTPSFirst {
    public static let preference = "ark.privacy.httpsFirst"

    @MainActor public static func apply(to preferences: WKWebpagePreferences, for action: WKNavigationAction) {
        guard #available(iOS 18.2, macOS 15.2, *),
              action.targetFrame?.isMainFrame != false,
              let url = action.request.url, url.scheme?.lowercased() == "http",
              let rawHost = url.host() else { return }
        let enabled = UserDefaults.standard.object(forKey: preference) as? Bool ?? true
        preferences.preferredHTTPSNavigationPolicy = shouldUpgrade(host: rawHost, enabled: enabled)
            ? .automaticFallbackToHTTP : .keepAsRequested
    }

    static func shouldUpgrade(host rawHost: String, enabled: Bool) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let localSuffixes = ["localhost", "test", "local", "lan", "home", "home.arpa", "localdomain", "internal"]
        let local = !host.contains(".") || host.contains(":")
            || host.allSatisfy { $0.isNumber || $0 == "." }
            || localSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
        return enabled && !local
    }
}
