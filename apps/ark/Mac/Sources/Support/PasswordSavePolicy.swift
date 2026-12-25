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
        if saved.contains(name) { return true }
        // Existing host-wide exclusions also cover services on custom ports.
        let hostName = name.contains("://") ? (URL(string: name)?.host() ?? name) : name
        return saved.contains(hostName) || PasswordSite.registrable(hostName).map(saved.contains) == true
    }

    static func block(_ host: String) {
        block([host])
    }

    static func block(_ hosts: some Sequence<String>) {
        let names = hosts.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return }
        var saved = Set(sites); saved.formUnion(names)
        UserDefaults.standard.set(saved.sorted(), forKey: key)
    }

    static func allow(_ host: String) {
        var saved = Set(sites); saved.remove(host)
        UserDefaults.standard.set(saved.sorted(), forKey: key)
    }
}
