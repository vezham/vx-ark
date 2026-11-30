import Foundation
import Observation
import SwiftUI
import BrowserCore

/// A separate, profile-scoped tree: bookmarks are not read-later items or Space pins.
struct ArkBookmark: Codable, Identifiable {
    var id = UUID()
    var title: String
    var url: URL?
    var children: [ArkBookmark]?

    var isFolder: Bool { children != nil }
}

@MainActor @Observable
final class BookmarkStore {
    private(set) var profiles: [String: [ArkBookmark]] = [:]
    private(set) var error: String?
    private let fileURL: URL?
    private var readable = true

    init(fileURL: URL?) {
        self.fileURL = fileURL
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            profiles = try JSONDecoder().decode([String: [ArkBookmark]].self, from: Data(contentsOf: fileURL))
        } catch {
            // Do not overwrite data that this version could not read.
            readable = false
            self.error = "Bookmarks could not be read. The original file was kept."
        }
    }

    func nodes(for profile: UUID?) -> [ArkBookmark] {
        profiles[FavoriteProfileKey.key(for: profile)] ?? []
    }

    func add(_ node: ArkBookmark, to parent: UUID?, profile: UUID?) {
        change(profile: profile) { nodes in
            guard let parent else { nodes.append(node); return true }
            return Self.modify(&nodes, id: parent) { folder in
                guard folder.children != nil else { return false }
                folder.children?.append(node)
                return true
            }
        }
    }

    func rename(_ id: UUID, title: String, profile: UUID?) {
        change(profile: profile) { nodes in
            Self.modify(&nodes, id: id) { $0.title = title; return true }
        }
    }

    func remove(_ id: UUID, profile: UUID?) {
        change(profile: profile) { nodes in Self.remove(&nodes, id: id) }
    }

    private func change(profile: UUID?, _ edit: (inout [ArkBookmark]) -> Bool) {
        guard readable else { return }
        let key = FavoriteProfileKey.key(for: profile)
        var updated = profiles
        var nodes = updated[key] ?? []
        guard edit(&nodes) else { return }
        updated[key] = nodes
        do {
            if let fileURL {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
            }
            profiles = updated
            error = nil
        } catch {
            self.error = "Bookmarks could not be saved: \(error.localizedDescription)"
        }
    }

    private static func modify(_ nodes: inout [ArkBookmark], id: UUID, edit: (inout ArkBookmark) -> Bool) -> Bool {
        for index in nodes.indices {
            if nodes[index].id == id { return edit(&nodes[index]) }
            if var children = nodes[index].children, modify(&children, id: id, edit: edit) {
                nodes[index].children = children
                return true
            }
        }
        return false
    }

    private static func remove(_ nodes: inout [ArkBookmark], id: UUID) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == id }) { nodes.remove(at: index); return true }
        for index in nodes.indices {
            if var children = nodes[index].children, remove(&children, id: id) {
                nodes[index].children = children
                return true
            }
        }
        return false
    }
}

struct BookmarksPanel: View {
    @Environment(Browser.self) private var browser
    @State private var folderParent: UUID?
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var showingName = false
    @State private var editProfile: UUID?

    private var profile: UUID? { browser.currentSpace.websiteProfileID }
    private var store: BookmarkStore { browser.library.bookmarks }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { addCurrent(to: nil) } label: { Label("Save Page", systemImage: "bookmark.badge.plus") }
                    .disabled(browser.currentSpace.isPrivate || browser.currentTab?.url == nil)
                Spacer()
                Button { newFolder(in: nil) } label: { Image(systemName: "folder.badge.plus") }
                    .help("New Folder")
                    .disabled(browser.currentSpace.isPrivate)
            }.padding(10)
            if let error = store.error { Text(error).foregroundStyle(.red).padding(8) }
            if browser.currentSpace.isPrivate {
                ContentUnavailableView("Bookmarks Unavailable", systemImage: "hand.raised", description: Text("Open a regular Space to manage bookmarks."))
            } else if store.nodes(for: profile).isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "bookmark", description: Text("Save a page or create a folder."))
            } else {
                List { rows(store.nodes(for: profile)) }.listStyle(.plain)
            }
        }
        .alert(renaming == nil ? "New Folder" : "Rename", isPresented: $showingName) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty, !browser.currentSpace.isPrivate, profile == editProfile else { return }
                if let renaming { store.rename(renaming, title: title, profile: profile) }
                else { store.add(ArkBookmark(title: title, children: []), to: folderParent, profile: profile) }
            }
        }
    }

    private func rows(_ nodes: [ArkBookmark]) -> AnyView {
        AnyView(ForEach(nodes) { node in
            if let children = node.children {
                DisclosureGroup {
                    rows(children)
                } label: { Label(node.title, systemImage: "folder") }
                .contextMenu { menu(node) }
            } else if let url = node.url {
                Button { browser.newTab(url: url, in: browser.currentSpace, source: .bookmark) } label: {
                    Label(node.title.isEmpty ? url.absoluteString : node.title, systemImage: "bookmark")
                }.buttonStyle(.plain).contextMenu { menu(node) }
            }
        })
    }

    @ViewBuilder private func menu(_ node: ArkBookmark) -> some View {
        if node.isFolder {
            Button("Save Current Page Here") { addCurrent(to: node.id) }.disabled(browser.currentTab?.url == nil)
            Button("New Folder") { newFolder(in: node.id) }
        }
        Button("Rename") { renaming = node.id; editProfile = profile; name = node.title; showingName = true }
        Button("Remove", role: .destructive) { store.remove(node.id, profile: profile) }
    }

    private func addCurrent(to parent: UUID?) {
        guard !browser.currentSpace.isPrivate, let tab = browser.currentTab, let url = tab.url else { return }
        store.add(ArkBookmark(title: tab.displayTitle, url: url), to: parent, profile: profile)
    }

    private func newFolder(in parent: UUID?) {
        folderParent = parent; renaming = nil; editProfile = profile; name = ""; showingName = true
    }
}
