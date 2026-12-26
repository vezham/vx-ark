import BrowserCore
import SwiftUI

/// The neighboring page during a Space swipe. Read its saved sidebar state without
/// selecting it, registering drop targets or starting live-folder refreshes.
@MainActor
struct SpaceSwipePreview: View {
    let space: Space
    @Environment(Browser.self) private var browser
    @AppStorage(Preferences.showPinnedRowsKey) private var showPinnedRows = true
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrastTabText = false
    @AppStorage(Preferences.dimSleepingTabsKey) private var dimSleepingTabs = false
    @AppStorage("ark.tabs.showActiveAddress") private var showActiveAddress = false
    @AppStorage("ark.bookmarks.bar") private var bookmarksBar = false
    @AppStorage("ark.bookmarks.sidebar") private var bookmarksSidebar = false

    private var selection: UUID? { browser.selectedTabID(in: space) ?? space.selectedTabID }

    var body: some View {
        VStack(spacing: 10) {
            favorites
            if bookmarksBar && bookmarksSidebar && !space.isPrivate {
                SidebarBookmarkBar(space: space).padding(.horizontal, 10)
            }
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !space.isPrivate {
                        HStack(spacing: 3) {
                            Group {
                                if space.pinsCollapsed {
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                                } else {
                                    SpaceSymbolView(space.symbol).font(.system(size: 15))
                                }
                            }.frame(width: 22)
                            Text(space.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 36)
                        .foregroundStyle(.secondary)
                        if !space.pinsCollapsed {
                            if showPinnedRows { folders }
                            rootPins
                        }
                    }
                    TodaySectionHeader(space: space)
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .medium)).frame(width: 16)
                        Text("New Tab")
                    }
                    .font(.system(size: 13)).padding(.leading, 8).frame(height: 34)
                    todayRows
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.never)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var favorites: some View {
        let entries = space.isPrivate ? [] : browser.library.sortedFavorites(for: space.websiteProfileID)
        let selectedTab = selection.flatMap { space.tab(id: $0) }
        let selectedSplit = selectedTab.flatMap { browser.split(containing: $0.id, in: space) }
        if !entries.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 100), spacing: 8)], spacing: 8) {
                ForEach(entries) { favorite in
                    let selected = selectedSplit?.favoriteID.map { $0 == favorite.id }
                        ?? selectedTab.map { browser.matchingTab(for: favorite, in: [$0]) != nil } ?? false
                    FavoriteIcon(url: favorite.url, name: favorite.siteName,
                                 customIcon: favorite.customIcon ?? (favorite.split == nil ? nil : "symbol:rectangle.split.2x1"),
                                 cacheOnly: true)
                        .frame(maxWidth: .infinity, minHeight: FavoritesGrid.tileHeight)
                        .background(selected ? AnyShapeStyle(SelectedFill()) : AnyShapeStyle(.primary.opacity(0.05)),
                                    in: .rect(cornerRadius: 12, style: .continuous))
                }
            }.padding(.horizontal, 8)
        } else {
            // The live grid keeps its zero-height drop target in the sidebar stack.
            Color.clear.frame(height: 0)
        }
    }

    private var folders: some View {
        let rows = space.sidebarFolderRows(includeArticles: true, revealedTabs: browser.revealedFolderTabs) { browser.sidebarSplitGroups(in: $0, space: space) }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                switch row {
                case .folder(let folder, let depth):
                    HStack(spacing: 7) {
                        PinFolderIcon(folder: folder, showsRevealedTab: space.hasRevealedPin(in: folder, remembered: browser.revealedFolderTabs))
                            .frame(width: 22)
                        Text(folder.name).fontWeight(.semibold).lineLimit(1)
                    }
                    .font(.callout).padding(.leading, 8 + CGFloat(depth) * 12).frame(height: 36)
                case .tab(let tab, let depth, let paneCount):
                    let split = paneCount > 1 ? browser.split(containing: tab.id, in: space) : nil
                    tabRow(tab, members: split.flatMap { browser.splitMembers(of: $0, in: space) } ?? [])
                        .padding(.leading, CGFloat(depth) * 12).padding(.vertical, 1)
                case .article(_, let article, let depth):
                    Label(article.title, systemImage: "doc.text").font(.callout).lineLimit(1)
                        .padding(.leading, 8 + CGFloat(depth) * 12).padding(.vertical, 5)
                }
            }
        }
    }

    @ViewBuilder private var rootPins: some View {
        let tabs = showPinnedRows ? space.rootPins : space.pinned
        let groups = showPinnedRows ? browser.sidebarSplitGroups(in: tabs, space: space) : []
        let rows = browser.sidebarRows(tabs, groups: groups)
        if !rows.isEmpty {
            let tiled = !showPinnedRows || rows.contains { $0.pinAsRow == false }
            let content = ForEach(rows) { tab in
                let square = !showPinnedRows || tab.pinAsRow == false
                tabRow(tab, members: members(of: tab, in: groups), square: square)
                    .layoutValue(key: SquarePin.self, value: square)
            }
            if tiled {
                PinLayout() { content }
            } else {
                LazyVStack(alignment: .leading, spacing: 2) { content }
            }
        }
    }

    private var todayRows: some View {
        let rows = browser.visibleSidebarTodayTabs(in: space)
        let groups = browser.sidebarSplitGroups(in: browser.listedToday(in: space), space: space)
        var seen = Set<UUID>()
        let headers = Set(rows.compactMap { tab -> UUID? in
            guard let id = tab.todayGroup?.id, seen.insert(id).inserted else { return nil }
            return tab.id
        })
        return ForEach(rows) { tab in
            if headers.contains(tab.id), let group = tab.todayGroup {
                Label(group.name, systemImage: browser.foldedTodayGroupIDs.contains(group.id) ? "chevron.right" : "chevron.down")
                    .font(.caption).foregroundStyle(.secondary)
            }
            tabRow(tab, members: members(of: tab, in: groups))
        }
    }

    private func members(of tab: BrowserTab, in groups: [[BrowserTab]]) -> [BrowserTab] {
        groups.first { $0.contains { $0.id == tab.id } } ?? []
    }

    private func tabRow(_ tab: BrowserTab, members: [BrowserTab], square: Bool = false) -> some View {
        let panes = members.isEmpty ? [tab] : members
        let selected = panes.contains { $0.id == selection }
        let dimmed = dimSleepingTabs && !highContrastTabText && !selected && !tab.hasLiveMacPage && tab.url != nil && !browser.isShowing(tab.id)
        return HStack(spacing: 4) {
            if square {
                TabIcon(tab: tab, size: 16, cacheOnly: true)
            } else {
                ForEach(panes) { pane in
                    if pane.id != panes.first?.id { Divider().frame(height: 14) }
                    HStack(spacing: members.isEmpty ? 10 : 5) {
                        TabIcon(tab: pane, size: members.isEmpty ? 16 : 14, cacheOnly: true)
                        VStack(alignment: .leading, spacing: 0) {
                            let address = selected && members.isEmpty ? TabAddressAtRest.make(pane.url) : nil
                            if let address, address.warns || showActiveAddress {
                                HStack(spacing: 4) {
                                    if address.warns { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange) }
                                    Text(address.text).lineLimit(1).truncationMode(.head)
                                }
                            } else {
                                Text(pane.displayTitle).lineLimit(1)
                            }
                            if members.isEmpty, let group = pane.todayGroup {
                                TodayGroupLabel(group: group, highContrast: highContrastTabText)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 13))
        .opacity(dimmed ? 0.55 : 1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: square ? 48 : 34)
        .background(selected ? AnyShapeStyle(SelectedFill()) : AnyShapeStyle(square ? SidebarDragRowBackground.hoverFill : .clear),
                    in: .rect(cornerRadius: square ? 9 : 17, style: .continuous))
        .overlay {
            if selected && !square { Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75) }
        }
    }
}
