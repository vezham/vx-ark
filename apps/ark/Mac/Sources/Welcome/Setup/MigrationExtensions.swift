import AppKit
import Extensibility
import SwiftUI

/// Only offer catalog matches. A folder in a different browser is never loaded as executable code.
@MainActor @Observable final class MigrationExtensions {
    private(set) var matches: [VerifiedExtension] = []
    private(set) var installed = Set<String>()
    private(set) var alternatives = Set<String>()
    private(set) var chosen = Set<String>()
    private(set) var previews: [Library.ExtensionPreview] = []
    private(set) var added: [String] = []
    private(set) var preparing = false
    private(set) var failures: [String: String] = [:]
    @ObservationIgnored private var review: Task<Void, Never>?

    var requested: [VerifiedExtension] { matches.filter { chosen.contains($0.id) } }
    var available: [VerifiedExtension] { matches.filter { !installed.contains($0.id) } }
    var failed: [VerifiedExtension] { requested.filter { failures[$0.id] != nil } }
    var reviewed: [VerifiedExtension] { requested.filter { failures[$0.id] == nil } }

    func discover(in directories: [URL], library: Library) async {
        let catalog = LibraryCatalog.verified
        let keys = catalog.map(\.id) + catalog.compactMap(\.alternativeFor)
        let found = await Task.detached(priority: .userInitiated) {
            var found = Set<String>()
            for directory in directories {
                let base = directory.appending(path: "Extensions", directoryHint: .isDirectory)
                guard base.resolvingSymlinksInPath().path == base.path,
                    let folders = try? FileManager.default.contentsOfDirectory(atPath: base.path)
                else { continue }
                for key in keys where folders.contains(key) && !found.contains(key) {
                    let location = base.appending(path: key, directoryHint: .isDirectory)
                    guard location.resolvingSymlinksInPath().path == location.path,
                        let versions = try? FileManager.default.contentsOfDirectory(atPath: location.path)
                    else { continue }
                    if versions.contains(where: { version in
                        let manifest = location.appending(path: version).appending(path: "manifest.json")
                        return manifest.resolvingSymlinksInPath().path == manifest.path
                            && (try? manifest.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    }) {
                        found.insert(key)
                    }
                }
            }
            return found
        }.value
        // Re-discovery must not carry consent from an exact match to an alternative.
        cancelReview()
        chosen.removeAll()
        failures.removeAll()
        alternatives = Set(catalog.compactMap { entry in
            guard let oldID = entry.alternativeFor, found.contains(oldID), !found.contains(entry.id) else { return nil }
            return entry.id
        })
        matches = catalog.filter { found.contains($0.id) || alternatives.contains($0.id) }
        installed = Set(matches.filter { library.extensionCatalog["chrome:" + $0.id] != nil }.map(\.id))
    }

    func toggle(_ id: String) {
        guard !preparing && !installed.contains(id) else { return }
        if !chosen.insert(id).inserted { chosen.remove(id) }
        previews = []
        failures[id] = nil
    }

    func cancelReview() {
        review?.cancel()
        review = nil
        preparing = false
        previews = []
    }

    func prepare(in library: Library, then showPermissions: @escaping () -> Void) {
        guard !preparing, !requested.isEmpty else { return }
        preparing = true
        failures.removeAll()
        previews = []
        // Fetch the same store package used by Library only after the user requests review.
        // Permissions and the final installation both use that exact preview.
        review = Task { [weak self, requested] in
            var packages: [Library.ExtensionPreview] = []
            var issues: [String: String] = [:]
            for entry in requested {
                guard !Task.isCancelled else { return }
                do {
                    guard library.extensionCatalog["chrome:" + entry.id] == nil else { throw ReviewError.installed }
                    let preview = try await library.previewExtension(link: entry.storeURL.absoluteString)
                    guard !Task.isCancelled else { return }
                    guard preview.item.source == .chromeWebStore(id: entry.id) else { throw ReviewError.mismatch }
                    packages.append(preview)
                } catch ExtensionInstaller.Failure.notFound {
                    issues[entry.id] = "Unavailable in the Chrome Web Store."
                } catch {
                    issues[entry.id] = error.localizedDescription
                }
            }
            guard !Task.isCancelled, let self else { return }
            failures = issues
            previews = packages
            preparing = false
            review = nil
            if !packages.isEmpty { showPermissions() }
        }
    }

    func install(in library: Library) {
        // Only install the exact selection that reached the permissions screen.
        guard !previews.isEmpty, previews.map(\.id) == reviewed.map({ "chrome:" + $0.id }) else { return }
        for preview in previews where library.extensionCatalog[preview.id] == nil {
            library.install(preview)
            added.append(preview.item.name)
        }
        previews = []
    }

    private enum ReviewError: LocalizedError {
        case installed, mismatch
        var errorDescription: String? {
            switch self {
            case .installed: "Already installed."
            case .mismatch: "The store returned a different extension."
            }
        }
    }
}
