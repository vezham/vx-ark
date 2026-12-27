import AppKit
import SwiftUI
import BrowserCore
import UniformTypeIdentifiers

extension Browser {
    func allSpacesBackupData() throws -> Data {
        try BrowserSpacesBackup.encode(spaces: library.regularSpaces.filter { $0.id != Preferences.agentSpaceID },
                                      websiteProfiles: library.settings.websiteProfiles, favoritesByProfile: library.favoritesByProfile)
    }

    func exportAllSpacesBackup() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Ark Spaces.json"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                guard let self else { return }
                try self.allSpacesBackupData().write(to: url, options: .atomic)
                self.showToast("Spaces exported")
            } catch { self?.showToast(error.localizedDescription) }
        }
    }

    func importAllSpacesBackup() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                do {
                    let backup = try await BrowserSpacesBackup.readSelectedFile(url)
                    try self.restoreAllSpacesBackup(backup)
                    showToast("Spaces imported")
                } catch { showToast("Couldn’t import Spaces") }
            }
        }
    }

    func restoreAllSpacesBackup(_ data: Data) throws {
        try restoreAllSpacesBackup(BrowserSpacesBackup(data: data))
    }

    private func restoreAllSpacesBackup(_ backup: BrowserSpacesBackup) throws {
        let restored = try backup.restoreWithFavoriteDetails(existingProfiles: library.settings.websiteProfiles,
                                          spaceCount: library.regularSpaces.count, windowKey: windowKey)
        library.settings.websiteProfiles = restored.profiles
        for (favorite, profileID) in restored.favorites {
            let key = FavoriteProfileKey.key(for: profileID)
            if BrowserSpacesBackup.appendFavorite(favorite, to: &library.favoritesByProfile[key, default: []]), favorite.split == nil {
                Task { await library.profileHistory.store(for: profileID).setBookmarked(favorite.url, true) }
            }
        }
        library.spaces.insert(contentsOf: restored.spaces, at: library.regularSpaces.count)
        library.scheduleSave()
    }

    /// Portable bookmarks for all regular Spaces; account data and internal pages never leave Ark.
    func allSpacesBookmarksHTML() -> String {
        SpaceLinkArchive.bookmarksHTML(spaces: library.regularSpaces.filter { $0.id != Preferences.agentSpaceID },
                                       websiteProfiles: library.settings.websiteProfiles,
                                       favoritesByProfile: library.favoritesByProfile)
    }

    func exportAllSpacesBookmarks() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let html = allSpacesBookmarksHTML()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Ark Spaces.html"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(html.utf8).write(to: url, options: .atomic)
                self?.showToast("Spaces exported")
            } catch { self?.showToast("Couldn’t export Spaces") }
        }
    }

    var canExportSpaceLinks: Bool {
        let space = currentSpace
        return !space.isPrivate && space.id != Preferences.agentSpaceID
    }

    func exportSpaceLinks() {
        guard canExportSpaceLinks, let window = nsWindow, window.attachedSheet == nil else { return }
        guard let export = SpaceLinkArchive(space: currentSpace,
                                            websiteProfileName: library.websiteProfileName(for: currentSpace)) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Ark Space.json"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try export.encoded().write(to: url, options: .atomic)
                self?.showToast("Space links exported")
            } catch {
                self?.showToast("Couldn’t export Space links")
            }
        }
    }

    func importArcSidebarFile() {
        guard canExportSpaceLinks, let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "md") ?? .plainText]
        panel.message = "Choose Arc Data Export.md or StorableSidebar.json. The JSON file also preserves Favorites and profiles."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                do {
                    let sidebar = try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let file = try FileHandle(forReadingFrom: url)
                        defer { try? file.close() }
                        let bytes = try file.read(upToCount: ArcSidebarImport.maximumBytes + 1) ?? Data()
                        return try url.pathExtension.lowercased() == "md"
                            ? ArcSidebarImport(markdown: bytes) : ArcSidebarImport(data: bytes)
                    }.value
                    let summary = await ArcMigrationMerge(into: library, options: .sidebarOnly)
                        .apply(ArcMigration(sidebar: sidebar))
                    let alert = NSAlert()
                    alert.messageText = "Arc sidebar import"
                    alert.informativeText = "For history and archived tabs, import from the installed Arc browser in Settings."
                    alert.accessoryView = NSHostingView(rootView: Form {
                        ArcMigrationSummaryView(summary: summary)
                    }.formStyle(.grouped).frame(width: 540, height: 380))
                    alert.addButton(withTitle: "Done")
                    alert.beginSheetModal(for: window, completionHandler: nil)
                } catch { showToast("Couldn’t import the Arc sidebar file") }
            }
        }
    }

    func importSharedLink() {
        guard canExportSpaceLinks, let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        let view = CollectionImportSheet(close: { [weak panel] in
            if let panel { panel.sheetParent?.endSheet(panel) }
        }) { [weak self] archive in
            guard let self, canExportSpaceLinks else { return }
            let space = archive.makeSpace(colorIndex: library.regularSpaces.count, windowKey: windowKey)
            library.spaces.insert(space, at: library.regularSpaces.count)
            library.scheduleSave()
            showToast("Imported \(space.name)")
        }
        panel.contentViewController = NSHostingController(rootView: view)
        window.beginSheet(panel)
    }

    func importSpaceLinks() {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .html]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task { @MainActor in
                do {
                    let archive = try await SpaceLinkArchive.readSelectedFile(url)
                    let profileID = archive.makeImportedWebsiteProfile(in: &library.settings.websiteProfiles)
                    let space = archive.makeSpace(colorIndex: library.regularSpaces.count,
                                                  websiteProfileID: profileID, windowKey: windowKey)
                    library.spaces.insert(space, at: library.regularSpaces.count)
                    library.scheduleSave()
                    showToast("Imported \(space.name)")
                } catch let error as SpaceLinkArchive.InvalidArchive {
                    showToast(error.localizedDescription)
                } catch {
                    showToast("Couldn’t read the Ark Space file")
                }
            }
        }
    }
}
