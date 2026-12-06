import Foundation
import Observation
import SwiftUI
import AppKit
import BrowserCore
import Suggest
import UniformTypeIdentifiers

/// A separate, profile-scoped tree: bookmarks are not read-later items or Space pins.
struct ArkBookmark: Codable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var url: URL?
    var children: [ArkBookmark]?
    /// Older bookmark files have no creation timestamp; keep that unknown on decode.
    var createdAt: Date? = Date()

    var isFolder: Bool { children != nil }
}

@MainActor @Observable
final class BookmarkStore {
    private(set) var profiles: [String: [ArkBookmark]] = [:]
    private(set) var error: String?
    @ObservationIgnored var onChange: ((UUID?, [ArkBookmark], [ArkBookmark], UUID?) -> Void)?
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

    /// Remove the profile's local data before the profile itself is deleted.
    @discardableResult func deleteProfile(_ profile: UUID) -> Bool {
        guard readable else { return false }
        let key = FavoriteProfileKey.key(for: profile)
        guard profiles[key] != nil else { return true }
        var updated = profiles
        updated.removeValue(forKey: key)
        do {
            if let fileURL {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
            }
            profiles = updated
            error = nil
            return true
        } catch {
            self.error = "Bookmarks could not be saved: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult func add(_ node: ArkBookmark, to parent: UUID?, index: Int? = nil, profile: UUID?) -> Bool {
        change(profile: profile, target: node.id) { nodes in
            guard let parent else { return Self.insert(node, into: &nodes, index: index) }
            return Self.modify(&nodes, id: parent) { folder in
                guard var children = folder.children, Self.insert(node, into: &children, index: index) else { return false }
                folder.children = children
                return true
            }
        }
    }

    /// Merge matching folders and URLs so a repeated import does not duplicate a tree.
    @discardableResult func merge(_ incoming: [ArkBookmark], profile: UUID?) -> Bool {
        guard !incoming.isEmpty else { return true }
        return change(profile: profile) { nodes in
            Self.merge(incoming, into: &nodes)
            return true
        }
    }

    private static func merge(_ incoming: [ArkBookmark], into nodes: inout [ArkBookmark]) {
        for item in incoming {
            if let children = item.children,
               let index = nodes.firstIndex(where: { $0.isFolder && $0.title == item.title }) {
                var existing = nodes[index].children ?? []
                merge(children, into: &existing)
                nodes[index].children = existing
            } else if let url = item.url,
                      nodes.contains(where: { $0.url.map { URLNormalizer.key(for: $0) == URLNormalizer.key(for: url) } ?? false }) {
                continue
            } else {
                nodes.append(item)
            }
        }
    }

    @discardableResult func update(_ id: UUID, title: String, url: URL?, profile: UUID?) -> Bool {
        change(profile: profile, target: id) { nodes in
            Self.modify(&nodes, id: id) { node in
                node.title = title
                if !node.isFolder { node.url = url }
                return true
            }
        }
    }

    /// The edited copy is only committed when the destination exists and accepts the node.
    @discardableResult func move(_ id: UUID, to parent: UUID?, index: Int? = nil, profile: UUID?) -> Bool {
        change(profile: profile, target: id) { nodes in
            guard let node = Self.take(&nodes, id: id) else { return false }
            guard let parent else { return Self.insert(node, into: &nodes, index: index) }
            return Self.modify(&nodes, id: parent) { folder in
                guard var children = folder.children, Self.insert(node, into: &children, index: index) else { return false }
                folder.children = children
                return true
            }
        }
    }

    @discardableResult func move(_ id: UUID, before target: UUID, profile: UUID?) -> Bool {
        guard id != target else { return false }
        return change(profile: profile, target: id) { nodes in
            guard let node = Self.take(&nodes, id: id) else { return false }
            return Self.insert(node, before: target, in: &nodes)
        }
    }

    func reorder(_ id: UUID, by offset: Int, profile: UUID?) {
        change(profile: profile, target: id) { nodes in Self.reorder(&nodes, id: id, by: offset) }
    }

    @discardableResult func remove(_ id: UUID, profile: UUID?) -> Bool {
        change(profile: profile, target: id) { nodes in Self.remove(&nodes, id: id) }
    }

    @discardableResult private func change(profile: UUID?, target: UUID? = nil, _ edit: (inout [ArkBookmark]) -> Bool) -> Bool {
        guard readable else { return false }
        let key = FavoriteProfileKey.key(for: profile)
        var updated = profiles
        var nodes = updated[key] ?? []
        let before = nodes
        guard edit(&nodes) else { return false }
        updated[key] = nodes
        do {
            if let fileURL {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
            }
            profiles = updated
            error = nil
            onChange?(profile, before, nodes, target)
            return true
        } catch {
            self.error = "Bookmarks could not be saved: \(error.localizedDescription)"
            return false
        }
    }

    private static func insert(_ node: ArkBookmark, into nodes: inout [ArkBookmark], index: Int?) -> Bool {
        let position = index ?? nodes.count
        guard (0...nodes.count).contains(position) else { return false }
        nodes.insert(node, at: position)
        return true
    }

    private static func insert(_ node: ArkBookmark, before target: UUID, in nodes: inout [ArkBookmark]) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == target }) { nodes.insert(node, at: index); return true }
        for index in nodes.indices {
            if var children = nodes[index].children, insert(node, before: target, in: &children) {
                nodes[index].children = children
                return true
            }
        }
        return false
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

    private static func take(_ nodes: inout [ArkBookmark], id: UUID) -> ArkBookmark? {
        if let index = nodes.firstIndex(where: { $0.id == id }) { return nodes.remove(at: index) }
        for index in nodes.indices {
            if var children = nodes[index].children, let result = take(&children, id: id) {
                nodes[index].children = children
                return result
            }
        }
        return nil
    }

    private static func reorder(_ nodes: inout [ArkBookmark], id: UUID, by offset: Int) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == id }) {
            let destination = index + offset
            guard nodes.indices.contains(destination) else { return false }
            nodes.swapAt(index, destination)
            return true
        }
        for index in nodes.indices {
            if var children = nodes[index].children, reorder(&children, id: id, by: offset) {
                nodes[index].children = children
                return true
            }
        }
        return false
    }
}

struct BookmarksPanel: View {
    private static let dragType = UTType(exportedAs: "app.vezham.ark.bookmark")
    @Environment(Browser.self) private var browser
    @State private var folderParent: UUID?
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var address = ""
    @State private var editingURL = false
    @State private var showingName = false
    @State private var editProfile: UUID?
    @State private var importMessage: String?
    @State private var query = ""
    @State private var dragging: (id: UUID, profile: UUID?, space: UUID)?

    private var profile: UUID? { browser.currentSpace.websiteProfileID }
    private var store: BookmarkStore { browser.library.bookmarks }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { addCurrent(to: nil) } label: { Label("Save Page", systemImage: "bookmark.badge.plus") }
                    .disabled(browser.currentSpace.isPrivate || browser.currentTab?.url == nil)
                Spacer()
                Button { importBookmarks() } label: { Image(systemName: "square.and.arrow.down").frame(width: 24, height: 24).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Import Bookmarks").chromeIconHint("Import Bookmarks")
                    .disabled(browser.currentSpace.isPrivate)
                Button { exportBookmarks() } label: { Image(systemName: "square.and.arrow.up").frame(width: 24, height: 24).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Export Bookmarks").chromeIconHint("Export Bookmarks")
                    .disabled(browser.currentSpace.isPrivate || store.nodes(for: profile).isEmpty)
                Button { newFolder(in: nil) } label: { Image(systemName: "folder.badge.plus").frame(width: 24, height: 24).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("New Folder").chromeIconHint("New Folder")
                    .disabled(browser.currentSpace.isPrivate)
            }.padding(10)
            if let error = store.error { Text(error).foregroundStyle(.red).padding(8) }
            if let importMessage { Text(importMessage).font(.caption).foregroundStyle(.secondary).padding(8) }
            if !browser.currentSpace.isPrivate, !store.nodes(for: profile).isEmpty {
                TextField("Search bookmarks", text: $query).textFieldStyle(.roundedBorder).padding(8)
            }
            if browser.currentSpace.isPrivate {
                ContentUnavailableView("Bookmarks Unavailable", systemImage: "hand.raised", description: Text("Open a regular Space to manage bookmarks."))
            } else if store.nodes(for: profile).isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "bookmark", description: Text("Save a page or create a folder."))
            } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let found = matches(store.nodes(for: profile), query: query)
                if found.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        ForEach(found, id: \.node.id) { result in
                            VStack(alignment: .leading, spacing: 2) {
                                if let url = result.node.url {
                                    Button { browser.newTab(url: url, in: browser.currentSpace, source: .bookmark) } label: {
                                        Label(result.node.title.isEmpty ? url.absoluteString : result.node.title, systemImage: "bookmark")
                                    }.buttonStyle(.plain)
                                } else {
                                    Label(result.node.title, systemImage: "folder")
                                }
                                if !result.path.isEmpty {
                                    Text(result.path.joined(separator: " / ")).font(.caption).foregroundStyle(.secondary)
                                }
                            }.contextMenu { menu(result.node) }
                                .onDrag { drag(result.node) }
                                .onDrop(of: [Self.dragType], isTargeted: nil) { drop($0, on: result.node) }
                        }
                    }.listStyle(.plain)
                }
            } else {
                List {
                    rows(store.nodes(for: profile))
                    if dragging != nil {
                        Text("Move to top level").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .contentShape(.rect)
                            .onDrop(of: [Self.dragType], isTargeted: nil) { drop($0, on: nil) }
                    }
                }.listStyle(.plain)
            }
        }
        .alert(renaming == nil ? "New Folder" : "Edit Bookmark", isPresented: $showingName) {
            TextField("Name", text: $name)
            if editingURL { TextField("Address", text: $address) }
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard (editingURL || !title.isEmpty), !browser.currentSpace.isPrivate, profile == editProfile else { return }
                if let renaming {
                    let url = editingURL ? URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
                    guard !editingURL || (url?.scheme?.lowercased() == "https" || url?.scheme?.lowercased() == "http"),
                          !editingURL || url?.host != nil else { return }
                    store.update(renaming, title: title, url: url, profile: profile)
                }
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
                .onDrag { drag(node) }
                .onDrop(of: [Self.dragType], isTargeted: nil) { drop($0, on: node) }
            } else if let url = node.url {
                Button { browser.newTab(url: url, in: browser.currentSpace, source: .bookmark) } label: {
                    Label(node.title.isEmpty ? url.absoluteString : node.title, systemImage: "bookmark")
                }.buttonStyle(.plain).contextMenu { menu(node) }
                    .onDrag { drag(node) }
                    .onDrop(of: [Self.dragType], isTargeted: nil) { drop($0, on: node) }
            }
        })
    }

    private func drag(_ node: ArkBookmark) -> NSItemProvider {
        guard !browser.currentSpace.isPrivate else { return NSItemProvider() }
        dragging = (node.id, profile, browser.currentSpace.id)
        let provider = NSItemProvider()
        let data = Data(node.id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    private func drop(_ providers: [NSItemProvider], on target: ArkBookmark?) -> Bool {
        guard let dragged = dragging, !browser.currentSpace.isPrivate,
              dragged.profile == profile, dragged.space == browser.currentSpace.id,
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.dragType.identifier) }) else {
            dragging = nil; return false
        }
        provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { data, _ in
            Task { @MainActor in
                guard let data, let raw = String(data: data, encoding: .utf8), raw == dragged.id.uuidString,
                      dragging?.id == dragged.id, !browser.currentSpace.isPrivate,
                      dragged.profile == profile, dragged.space == browser.currentSpace.id else { return }
                dragging = nil
                if let target {
                    if target.isFolder { store.move(dragged.id, to: target.id, profile: profile) }
                    else { store.move(dragged.id, before: target.id, profile: profile) }
                } else { store.move(dragged.id, to: nil, profile: profile) }
            }
        }
        return true
    }

    @ViewBuilder private func menu(_ node: ArkBookmark) -> some View {
        if node.isFolder {
            Button("Save Current Page Here") { addCurrent(to: node.id) }.disabled(browser.currentTab?.url == nil)
            Button("New Folder") { newFolder(in: node.id) }
            Button("Open All in New Tabs") {
                for url in folderURLs(node.children ?? []) {
                    browser.newTab(url: url, in: browser.currentSpace, source: .bookmark, select: false)
                }
            }.disabled(folderURLs(node.children ?? []).isEmpty)
        } else if let url = node.url {
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
        Button("Edit") {
            renaming = node.id; editProfile = profile; name = node.title
            editingURL = !node.isFolder; address = node.url?.absoluteString ?? ""; showingName = true
        }
        Button("Move Up") { store.reorder(node.id, by: -1, profile: profile) }
        Button("Move Down") { store.reorder(node.id, by: 1, profile: profile) }
        Menu("Move to Folder") {
            Button("Bookmarks") { store.move(node.id, to: nil, profile: profile) }
            folderDestinations(store.nodes(for: profile), excluding: node.id)
        }
        Button("Remove", role: .destructive) { store.remove(node.id, profile: profile) }
    }

    private func matches(_ nodes: [ArkBookmark], query: String) -> [(node: ArkBookmark, path: [String])] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        func walk(_ nodes: [ArkBookmark], path: [String]) -> [(node: ArkBookmark, path: [String])] {
            nodes.flatMap { node in
                let text = node.title + " " + (node.url?.absoluteString ?? "")
                let matched = words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
                let item: [(node: ArkBookmark, path: [String])] = matched ? [(node, path)] : []
                return item + walk(node.children ?? [], path: path + [node.title])
            }
        }
        return walk(nodes, path: [])
    }

    private func folderURLs(_ nodes: [ArkBookmark]) -> [URL] {
        nodes.flatMap { node in node.url.map { [$0] } ?? folderURLs(node.children ?? []) }
    }

    private func folderDestinations(_ nodes: [ArkBookmark], excluding id: UUID) -> AnyView {
        AnyView(ForEach(nodes.filter { $0.isFolder && $0.id != id }) { folder in
            Menu(folder.title) {
                Button("Move Here") { store.move(id, to: folder.id, profile: profile) }
                folderDestinations(folder.children ?? [], excluding: id)
            }
        })
    }

    private func addCurrent(to parent: UUID?) {
        guard !browser.currentSpace.isPrivate, let tab = browser.currentTab, let url = tab.url else { return }
        store.add(ArkBookmark(title: tab.displayTitle, url: url), to: parent, profile: profile)
    }

    private func newFolder(in parent: UUID?) {
        folderParent = parent; renaming = nil; editProfile = profile; name = ""; editingURL = false; showingName = true
    }

    private func importBookmarks() {
        guard !browser.currentSpace.isPrivate else { return }
        let space = browser.currentSpace, destination = profile
        let panel = NSOpenPanel()
        panel.title = "Import Bookmarks"
        panel.message = "Choose bookmark HTML or Search’s bookmarks.json. Existing bookmarks will be kept."
        panel.allowedContentTypes = [.json, .html]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importMessage = "Reading bookmarks…"
        Task { @MainActor in
            do {
                let incoming = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if ["html", "htm"].contains(url.pathExtension.lowercased()) { return try BookmarkHTMLImport.read(url) }
                    return try SearchBookmarksImport.read(url)
                }.value
                guard browser.currentSpace === space, !space.isPrivate, space.websiteProfileID == destination else {
                    importMessage = "The destination profile changed. Try again."
                    return
                }
                guard store.merge(incoming, profile: destination) else {
                    importMessage = "Bookmarks could not be saved."
                    return
                }
                importMessage = incoming.isEmpty ? "No bookmarks found." : "Imported bookmarks. Existing bookmarks were kept."
            } catch {
                importMessage = "Couldn’t read that bookmarks file."
            }
        }
    }

    private func exportBookmarks() {
        guard !browser.currentSpace.isPrivate else { return }
        let nodes = store.nodes(for: profile)
        guard !nodes.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Ark Bookmarks.html"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do {
                let skipped = try await Task.detached(priority: .userInitiated) {
                    let result = BookmarkExport.html(nodes)
                    try Data(result.text.utf8).write(to: url, options: .atomic)
                    return result.skipped
                }.value
                importMessage = skipped == 0 ? "Bookmarks exported." : "Bookmarks exported; \(skipped) unsupported or credentialed links were skipped."
            } catch {
                importMessage = "Couldn’t export bookmarks."
            }
        }
    }
}
