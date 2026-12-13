import Foundation
import SwiftUI
import BrowserCore

/// A view of a pin or folder for the bookmark UI, file imports and extensions.
struct ArkBookmark: Identifiable, Sendable {
    var id = UUID()
    var title: String
    var url: URL?
    var children: [ArkBookmark]?
    var createdAt: Date?
    var tabID: UUID?
    var isFolder: Bool { children != nil }
    var descendants: [ArkBookmark] { [self] + (children ?? []).flatMap(\.descendants) }
}

/// Reuse the sidebar controls and gestures. Today stays in the horizontal tab strip.
struct BookmarksPanel: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let space = browser.currentSpace
        if browser.isPrivateWindow || space.isPrivate || browser.currentTab?.isPrivate == true {
            ContentUnavailableView("Bookmarks", systemImage: "hand.raised",
                description: Text("Open a regular Space to see your favourites and pins."))
        } else if browser.panel == "bookmarks" {
            PinPanelContent().id(space.id)
        }
    }
}

private struct PinPanelContent: View {
    @Environment(Browser.self) private var browser
    @State private var dragging = SidebarDragging(isPinPanel: true)

    var body: some View {
        VStack(spacing: 8) {
            FavoritesGrid().padding(.horizontal, 10)
            if !browser.sortedFavorites.isEmpty { Divider().padding(.horizontal, 10) }
            SpaceTabs()
        }
        .padding(.top, 8)
        .coordinateSpace(.named(SidebarDragging.coordinateSpace))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            dragging.originInWindow = frame.origin
            dragging.sidebarBounds = CGRect(origin: .zero, size: frame.size)
        }
        .environment(dragging)
        .modifier(SpaceDropTint())
        .environment(\.sidebarPreviewEdge, .leading)
        .onAppear { browser.horizontalTabDrag.pinPanel = dragging }
        .onDisappear {
            if browser.horizontalTabDrag.pinPanel === dragging {
                browser.horizontalTabDrag.pinPanel = nil
                dragging.cancelPanelDrag(in: browser)
            }
        }
    }
}
