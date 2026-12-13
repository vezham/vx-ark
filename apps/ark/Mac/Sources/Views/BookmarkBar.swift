import SwiftUI
import AppKit
import BrowserCore

/// Optional profile bookmark shortcuts above the page.
struct BookmarkBar: View {
    @Environment(Browser.self) private var browser
    @AppStorage("ark.bookmarks.iconsOnly") private var iconsOnly = false

    private var nodes: [ArkBookmark] { browser.library.bookmarkTree(for: browser.currentSpace.websiteProfileID) }

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(nodes) { node in
                        if node.isFolder {
                            Menu { folderItems(node.children ?? []) } label: {
                                Label(node.title.isEmpty ? "Folder" : node.title, systemImage: "folder")
                                    .lineLimit(1)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        } else if let url = node.url {
                            Button { browser.openBookmark(node) } label: {
                                HStack(spacing: 5) {
                                    FaviconView(url: url, size: 15, chip: true, letter: node.title, cacheOnly: true)
                                    if !iconsOnly && !node.title.isEmpty { Text(node.title).lineLimit(1).frame(maxWidth: 150) }
                                }
                            }
                            .buttonStyle(.plain)
                            .chromeHint(node.title.isEmpty ? url.absoluteString : "\(node.title) — \(url.absoluteString)")
                            .accessibilityLabel(node.title.isEmpty ? url.absoluteString : node.title)
                            .contextMenu {
                                Button("Open in New Tab") { browser.newTab(url: url, in: browser.currentSpace, source: .bookmark) }
                                Button("Copy Address") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            if browser.library.workbench.showsPinPanel {
                Button { browser.showPanel("bookmarks") } label: { Image(systemName: "bookmark") }
                    .buttonStyle(.plain)
                    .chromeIconHint("Bookmarks")
                    .accessibilityLabel("Bookmarks")
                    .padding(.horizontal, 6)
            }
        }
        .font(.caption)
        .frame(height: 28)
    }

    private func folderItems(_ nodes: [ArkBookmark]) -> AnyView {
        AnyView(ForEach(nodes) { node in
            if let children = node.children {
                Menu(node.title.isEmpty ? "Folder" : node.title) { folderItems(children) }
            } else if let url = node.url {
                Button(node.title.isEmpty ? url.absoluteString : node.title) { browser.openBookmark(node) }
            }
        })
    }

}

/// The same profile bookmarks in the sidebar, above pinned and Today tabs.
struct SidebarBookmarkBar: View {
    let space: Space
    @Environment(Browser.self) private var browser
    @AppStorage("ark.bookmarks.iconsOnly") private var iconsOnly = false

    private var nodes: [ArkBookmark] { browser.library.bookmarkTree(for: space.websiteProfileID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Bookmarks").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            if !nodes.isEmpty {
                ScrollView {
                    if iconsOnly {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 3)], alignment: .leading, spacing: 3) {
                            ForEach(nodes) { item($0) }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) { ForEach(nodes) { item($0) } }
                    }
                }.frame(maxHeight: 150)
            }
        }
    }

    @ViewBuilder private func item(_ node: ArkBookmark) -> some View {
        if let children = node.children {
            Menu { folderItems(children) } label: {
                Label(node.title.isEmpty ? "Folder" : node.title, systemImage: "folder")
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.menuStyle(.borderlessButton).chromeHint(node.title)
        } else if let url = node.url {
            Button { browser.openBookmark(node) } label: {
                HStack(spacing: 5) {
                    FaviconView(url: url, size: 15, chip: true, letter: node.title, cacheOnly: true)
                    if !iconsOnly && !node.title.isEmpty { Text(node.title).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .chromeHint(node.title.isEmpty ? url.absoluteString : "\(node.title) — \(url.absoluteString)")
            .accessibilityLabel(node.title.isEmpty ? url.absoluteString : node.title)
            .contextMenu {
                Button("Open in New Tab") { browser.newTab(url: url, in: browser.currentSpace, source: .bookmark) }
                Button("Copy Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        }
    }

    private func folderItems(_ nodes: [ArkBookmark]) -> AnyView {
        AnyView(ForEach(nodes) { node in
            if let children = node.children {
                Menu(node.title.isEmpty ? "Folder" : node.title) { folderItems(children) }
            } else if let url = node.url {
                Button(node.title.isEmpty ? url.absoluteString : node.title) { browser.openBookmark(node) }
            }
        })
    }

}
