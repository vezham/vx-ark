import AppKit

@MainActor
enum MailLinkHandler {
    static let canRegister = (Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? [])
        .contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("mailto") == true }

    static func openInMailApp(_ url: URL) {
        let workspace = NSWorkspace.shared
        let candidates = [workspace.urlForApplication(toOpen: url)].compactMap { $0 }
            + workspace.urlsForApplications(toOpen: url)
        let arkIDs = [Bundle.main.bundleIdentifier, "app.vezham.ark", "app.vezham.ark.dev"].compactMap { $0 }
        guard let target = candidates.first(where: {
            guard let id = Bundle(url: $0)?.bundleIdentifier else { return false }
            return !arkIDs.contains(id)
        }) else { return }
        workspace.open([url], withApplicationAt: target, configuration: NSWorkspace.OpenConfiguration())
    }
}
