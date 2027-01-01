import VxUI
import SwiftUI
import BrowserCore
import Suggest

/// Arc-style sidebar: address field, pinned tabs grid, "+ New Tab", today's tabs, space switcher.
struct SidebarView: View {
    @Environment(BrowserState.self) private var browser
    /// Off when the bottom bar has the address.
    var showsAddress = true

    private let pinnedColumns = [GridItem(.adaptive(minimum: 56), spacing: 8)]
    /// How far a tab travels on arriving from another space. A short move, faded in, reads as one
    /// sweep with the list leaving instead of each row crossing the whole sidebar.
    private static let cascadeDistance: CGFloat = 140

    var body: some View {
        let space = browser.currentSpace
        VStack(alignment: .leading, spacing: 12) {
            if showsAddress {
                addressButton
                    .padding(.horizontal, 12)
            }

            spaceTabs(space)

            spaceSwitcher
                .padding(.horizontal, 12)
        }
        .padding(.vertical, 12)
        .task(id: space.automaticGitHubFolderIDs) {
            let folderIDs = space.automaticGitHubFolderIDs
            guard !folderIDs.isEmpty else { return }
            let refreshInterval: TimeInterval = 900
            while !Task.isCancelled {
                for folderID in folderIDs {
                    guard !Task.isCancelled else { return }
                    await refreshGitHubPullRequests(in: space, folderID: folderID)
                }
                try? await Task.sleep(for: .seconds(refreshInterval))
            }
        }
    }

    private func refreshGitHubPullRequests(in space: Space, folderID: UUID) async {
        let profileID = space.websiteProfileID
        let profileRevision = space.websiteProfileRevision
        let cookies = await browser.cookies(for: space)
        guard space.websiteProfileID == profileID, space.websiteProfileRevision == profileRevision,
              (try? await space.refreshGitHubPullRequests(cookies: cookies, existingFolderID: folderID)) != nil else { return }
        browser.scheduleSave()
    }

    /// Everything that changes with the space.
    private func spaceTabs(_ space: Space) -> some View {
        let rootPins = space.rootPins
        let pins = space.sidebarRowsCollapsingSplit(rootPins)
        let tiles = pins.filter { $0.pinAsRow != true }
        let split = space.splitMembers(in: rootPins) ?? []
        let rows = space.mobileTodayRows(foldedGroups: browser.foldedTodayGroupIDs)
        return VStack(alignment: .leading, spacing: 12) {
            PinFolderList(space: space, save: browser.scheduleSave,
                          openArticle: { browser.newTab(url: $0, in: space, source: .link) },
                          openAllFolderTabs: { browser.openAllPinnedTabs(in: $0, space: space) },
                          refreshGitHub: { folderID in
                              let profileID = space.websiteProfileID
                              let profileRevision = space.websiteProfileRevision
                              let cookies = await browser.cookies(for: space)
                              guard space.websiteProfileID == profileID, space.websiteProfileRevision == profileRevision,
                                    space.pinFolders.contains(where: { $0.id == folderID && $0.feed?.isGitHubPullRequests == true }) else { return }
                              if try await space.refreshGitHubPullRequests(cookies: cookies, existingFolderID: folderID, userInitiated: true) != nil { browser.scheduleSave() }
                          },
                          moveTodayTab: { browser.moveTodayTabToPinned($0, in: space, into: $1, relativeTo: $2, after: $3) }) { tab, paneCount in
                // PinFolderList also hosts this row in a separate drag preview.
                TabRow(tab: tab, selected: tab.id == space.selectedTabID, paneCount: paneCount)
                    .environment(browser)
            }
            if !tiles.isEmpty {
                LazyVGrid(columns: pinnedColumns, spacing: 8) {
                    ForEach(Array(tiles.enumerated()), id: \.element.id) { i, tab in
                        PinnedTile(tab: tab, selected: tab.id == space.selectedTabID,
                                   paneCount: split.contains(where: { $0.id == tab.id }) ? split.count : 1) { browser.select(tab) }
                            .pinnedTabDragDrop(tab, in: space, browser: browser, save: browser.scheduleSave)
                            .spaceCascade(index: i, distance: Self.cascadeDistance, spaceSwitch: browser.lastSpaceSwitch)
                    }
                }
                // Leaves with the list below, rather than vanishing while the rows slide away.
                .id(space.id)
                .transition(.spaceListChange(forward: browser.lastSpaceSwitch?.forward ?? true))
            }

            ForEach(pins.filter { $0.pinAsRow == true }) { tab in
                TabRow(tab: tab, selected: tab.id == space.selectedTabID,
                       paneCount: split.contains(where: { $0.id == tab.id }) ? split.count : 1)
                    .pinnedTabDragDrop(tab, in: space, browser: browser, save: browser.scheduleSave)
            }

            Button { browser.presentNewTab() } label: {
                Label("New Tab", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading)
            }
            .contextMenu { NewTabMenu() }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)

            List {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, tab in
                    TabRow(tab: tab, selected: tab.id == space.selectedTabID)
                        .draggable(tab.id.uuidString) {
                            TabThumbnail(tab: tab, image: browser.thumbnails[tab.id], cornerRadius: 10)
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let pinID = items.first.flatMap(PinFolderDragItem.pinID),
                                  browser.movePinnedTabToToday(pinID, in: space, before: tab.id) else { return false }
                            return true
                        }
                        .spaceCascade(index: index + space.pinned.count,
                                      distance: Self.cascadeDistance, spaceSwitch: browser.lastSpaceSwitch)
                        .listRowInsets(.init(top: 1, leading: 0, bottom: 1, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        // Its own tint: the app-wide .primary is white in dark mode, under white text.
                        .swipeActions { Button("Close", systemImage: "xmark", role: .destructive) { browser.close(tab) }.tint(.red) }
                }
                .onMove { from, to in
                    // Resolve the visible offsets against the full list before moving anything.
                    guard rows.map(\.id) == space.mobileTodayRows(foldedGroups: browser.foldedTodayGroupIDs).map(\.id),
                          from.allSatisfy(rows.indices.contains), (0...rows.count).contains(to) else { return }
                    var ordered = rows
                    ordered.move(fromOffsets: from, toOffset: to)
                    guard ordered.map(\.id) != rows.map(\.id) else { return }
                    let moving = Set(from.map { rows[$0].id })
                    let offsets = IndexSet(space.today.indices.filter { moving.contains(space.today[$0].id) })
                    let anchor = to < rows.count ? rows[to].id : nil
                    let destination = space.today.firstIndex { $0.id == anchor } ?? space.today.count
                    space.today.move(fromOffsets: offsets, toOffset: destination)
                    browser.scheduleSave()
                }
            }
            .listStyle(.plain)
            // Pinned, so the selected tab's taller background never changes the spacing between tabs.
            .environment(\.defaultMinListRowHeight, TabRow.pitch)
            .scrollContentBackground(.hidden)
            // A new list per space, so its rows arrive fresh and the old ones leave together.
            .id(space.id)
            .transition(.spaceListChange(forward: browser.lastSpaceSwitch?.forward ?? true))
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 12)
        // Tabs moving between spaces stay inside the sidebar, and run right up to its edge.
        .clipped()
    }

    private var addressButton: some View {
        Button { browser.presentAddressEditor() } label: {
            HStack(spacing: 8) {
                if browser.currentTab?.isPrivate == true {
                    Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("Private")
                }
                if let url = browser.currentTab?.url {
                    FaviconView(url: url, size: 18)
                    Text(URLNormalizer.displayHost(url)).lineLimit(1)
                } else {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(AddressPrompt.placeholder).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let tab = browser.currentTab, tab.url != nil { ReloadButton(tab: tab) }
            }
            .font(.callout)
            .frame(minHeight: 44)
            .padding(.horizontal, 14)
            .overlay(alignment: .bottom) { if let tab = browser.currentTab { LoadingStrip(tab: tab) } }
            .clipShape(.capsule)
            .glassEffect(.regular, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private var spaceSwitcher: some View {
        HStack(spacing: 14) {
            ForEach(browser.spaces) { s in
                Button { withAnimation(Motion.spring) { browser.selectSpace(s) } } label: {
                    SpaceSymbolView(s.symbol)
                        .foregroundStyle(s.id == browser.selectedSpaceID ? .primary : .secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.name)
                .contextMenu {
                    if s.isPrivate {
                        Button("Close Private Tabs", systemImage: "xmark", role: .destructive) {
                            withAnimation(Motion.spring) { browser.closePrivateSpace() }
                        }
                    }
                }
            }
            Spacer()
            if let settings = GeneratedNavigation.routes.first(where: { $0.key == "settings" }) {
                Button(settings.title, systemImage: settings.icon) {
                    browser.isSettingsPresented = true
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6)
    }
}

struct PinnedTile: View {
    @AppStorage(BrowserState.dimSleepingTabsPreference) private var dimSleepingTabs = false
    let tab: BrowserTab
    let selected: Bool
    let paneCount: Int
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let url = tab.url { FaviconView(url: url, size: 28) }
                    else { Image(systemName: "globe") }
                }
                .opacity(dimSleepingTabs && !selected && !tab.hasLiveMobilePage && tab.url != nil ? 0.5 : 1)
                if paneCount > 1 {
                    Text("\(paneCount)").font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white).padding(3).background(Color.accentColor, in: Circle())
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? AnyShapeStyle(TabRow.selectedFill) : AnyShapeStyle(.thinMaterial),
                        in: .rect(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(selected ? TabRow.selectedShadow : 0), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.displayTitle)
        .contextMenu { TabMenu(tab: tab) }
    }
}

struct TabRow: View {
    @Environment(BrowserState.self) private var browser
    @AppStorage(BrowserState.dimSleepingTabsPreference) private var dimSleepingTabs = false
    let tab: BrowserTab
    let selected: Bool
    var paneCount = 1
    var select: (() -> Void)?

    /// One tab's slot in the list: the same spacing as before.
    static let pitch: CGFloat = 44
    /// The selected background fills the slot, apart from a point above and below.
    private static let height = pitch - 2
    /// Solid white, or black in dark mode, so the selected tab lifts off the tinted sidebar.
    static let selectedFill = Color(.systemBackground)
    static let selectedShadow = 0.08

    var body: some View {
        Button(action: select ?? { browser.select(tab) }) {
            HStack(spacing: 10) {
                if let url = tab.url { FaviconView(url: url, size: 20) }
                else { Image(systemName: "globe").frame(width: 20) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(tab.displayTitle).lineLimit(1)
                    if let group = tab.todayGroup {
                        TodayGroupLabel(group: group)
                    }
                }
                if paneCount > 1 {
                    Text("\(paneCount)").font(.caption2.bold()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .opacity(dimSleepingTabs && !selected && !tab.hasLiveMobilePage && tab.url != nil ? 0.5 : 1)
            .padding(.horizontal, 10)
            .frame(minHeight: Self.height)
            .background(selected ? AnyShapeStyle(Self.selectedFill) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(selected ? Self.selectedShadow : 0), radius: 3, y: 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { TabMenu(tab: tab) }
    }
}

struct TabMenu: View {
    @Environment(BrowserState.self) private var browser
    let tab: BrowserTab

    var body: some View {
        @Bindable var browser = browser
        let space = browser.currentSpace
        TodayGroupMenu(tab: tab, tabs: space.listedToday, select: { member in
            browser.select(member)
            browser.isTabSwitcherPresented = false
        }, edit: { create in
            browser.groupEdit = TodayGroupEdit(space: space, tab: tab, createsGroup: create)
        }, save: browser.scheduleSave, foldedGroups: $browser.foldedTodayGroupIDs)
        if tab.awakeSiteHost != nil {
            Button(browser.settings.keepsAwake(tab) ? "Allow This Site to Sleep" : "Keep This Site Awake",
                   systemImage: "moon") {
                browser.settings.toggleKeepAwake(tab)
                browser.scheduleSave()
            }
        }
        let adding = space.activeSplitMembers != nil
        let candidates = adding ? space.additionalSplitCandidates : space.splitCandidates
        if candidates.contains(where: { $0 === tab }) {
            Button(adding ? "Add to Split View" : "Open in Split View", systemImage: "rectangle.split.2x1") {
                if adding ? space.addToSplit(tab) : space.splitWith(tab) {
                    browser.isTabSwitcherPresented = false
                    browser.scheduleSave()
                }
            }
        }
        if tab.isPinned, tab.pinFolderID == nil, (tab.pinAsRow == false || space.splitPair?.contains(tab.id) != true) {
            Button(tab.pinAsRow == true ? "Show Pin as Tile" : "Show Pin as Row",
                   systemImage: tab.pinAsRow == true ? "square.grid.2x2" : "list.bullet") {
                tab.pinAsRow = tab.pinAsRow != true
                browser.scheduleSave()
            }
        }
        if !tab.isPrivate {
            Button(tab.isPinned ? "Unpin" : "Pin", systemImage: tab.isPinned ? "pin.slash" : "pin") {
                browser.togglePinned(tab)
            }
            if !tab.isPinned {
                Button("Pin as Row", systemImage: "list.bullet") {
                    let space = browser.currentSpace
                    let group = space.splitGroup(in: space.allTabs)
                    if let group, group.contains(where: { $0.id == tab.id }),
                       group.allSatisfy({ member in !member.isPrivate && !member.isPinned && member.favoriteID == nil && space.today.contains(where: { $0.id == member.id }) }),
                       browser.moveTodayTabToPinned(tab.id, in: space) {
                        for member in group where member.isPinned { member.pinAsRow = true }
                    } else {
                        if space.splitPair?.contains(tab.id) == true {
                            space.detachSplitMember(tab.id)
                        }
                        browser.togglePinned(tab)
                        if tab.isPinned { tab.pinAsRow = true }
                    }
                    browser.scheduleSave()
                }
            }
            MovePinMenu(tab: tab, space: browser.currentSpace, save: browser.scheduleSave)
        }
        if let url = tab.url {
            if tab.canReturnToPinnedPage {
                Button("Back to Pinned Page", systemImage: "arrow.uturn.backward") {
                    browser.returnToPinnedPage(tab)
                }
            }
            Button(browser.isFavorite(url) ? "Already a Favourite" : "Add to Favourites", systemImage: "star") {
                browser.addFavorite(url: url, title: tab.displayTitle)
            }
            .disabled(browser.isFavorite(url))
            ShareLink(item: url)
        }
        Button("Close", systemImage: "xmark", role: .destructive) { browser.close(tab) }
    }
}
