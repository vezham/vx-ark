import Foundation

/// The default is stored as a percentage. The existing Mac siteZoom dictionary stores factors.
public struct PageZoom {
    private var privateOverride: (host: String?, factor: Double?)?

    public init() {}

    public mutating func resolve(for url: URL?) -> Double {
        let host = url?.host()
        if privateOverride?.host != host { privateOverride = nil }
        if let privateOverride { return privateOverride.factor ?? Self.defaultFactor }
        return Self.factor(for: host)
    }

    public mutating func change(_ current: Double, direction: Int, url: URL?, isPrivate: Bool) -> Double {
        let host = url?.host()
        let next = Self.adjusted(current, direction: direction)
        if isPrivate {
            privateOverride = (host, direction == 0 ? nil : next)
        } else if let host {
            Self.remember(next, for: host)
        }
        return next
    }

    public static let preference = "ark.defaultPageZoomPercent"
    public static let percentages = Array(stride(from: 50, through: 300, by: 5))
    private static let steps = [0.5, 0.67, 0.75, 0.85, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    public static var defaultFactor: Double {
        let percent = UserDefaults.standard.integer(forKey: preference)
        return percentages.contains(percent) ? Double(percent) / 100 : 1
    }

    public static var resetTitle: String {
        defaultFactor == 1 ? "Actual Size" : "Actual Size (\(Int((defaultFactor * 100).rounded()))%)"
    }

    public static func factor(for host: String?) -> Double {
        if let host, let saved = UserDefaults.standard.dictionary(forKey: "siteZoom")?[host] as? Double,
           (0.5...3).contains(saved) { return saved }
        return defaultFactor
    }

    public static func adjusted(_ current: Double, direction: Int) -> Double {
        if direction == 0 { return defaultFactor }
        return direction > 0
            ? steps.first { $0 > current + 0.001 } ?? 3
            : steps.last { $0 < current - 0.001 } ?? 0.5
    }

    public static func remember(_ factor: Double, for host: String) {
        var sites = UserDefaults.standard.dictionary(forKey: "siteZoom") ?? [:]
        sites[host] = abs(factor - defaultFactor) < 0.001 ? nil : factor
        UserDefaults.standard.set(sites, forKey: "siteZoom")
    }
}
