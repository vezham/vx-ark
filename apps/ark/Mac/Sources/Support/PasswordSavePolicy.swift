import Foundation

/// Sites the person has explicitly told Ark not to ask about.
enum PasswordSavePolicy {
    private static let key = "ark.passwords.neverSaveHosts"

    static var sites: [String] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).sorted()
    }

    static func isBlocked(_ host: String) -> Bool {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let saved = Set(sites)
        return saved.contains(name) || PasswordSite.registrable(name).map(saved.contains) == true
    }

    static func block(_ host: String) {
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !name.isEmpty else { return }
        var saved = Set(sites); saved.insert(name)
        UserDefaults.standard.set(saved.sorted(), forKey: key)
    }

    static func allow(_ host: String) {
        var saved = Set(sites); saved.remove(host)
        UserDefaults.standard.set(saved.sorted(), forKey: key)
    }
}
