import VxUI
import VxShortcuts
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import AppKit
import BrowserCore
import BrowserEngine
import Suggest
import WebKit

private struct TabNumberHintsKey: EnvironmentKey {
    static let defaultValue: [UUID: Int] = [:]
}

/// Only the sidebar containing the inline editor should stay revealed.
struct SpaceNameEditingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private extension EnvironmentValues {
    var tabNumberHints: [UUID: Int] {
        get { self[TabNumberHintsKey.self] }
        set { self[TabNumberHintsKey.self] = newValue }
    }
}

struct SpaceProfileChoices: View {
    let browser: Browser
    let space: Space

    var body: some View {
        let profiles: [(id: UUID?, name: String)] = [(nil, "Default")] + browser.settings.websiteProfiles.map { ($0.id, $0.name) }
        Picker("Profile", selection: Binding(
            get: { space.websiteProfileID },
            set: { browser.pendingProfileChange = SpaceProfileChange(space, to: $0) }
        )) {
            ForEach(profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, id: \.id) { profile in
                Text(profile.name).tag(profile.id)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Button("New Profile…", systemImage: "person.badge.plus") {
            browser.websiteProfileDraft = WebsiteProfileDraft(for: space)
        }
    }
}

/// The part of the sidebar that belongs to the current space. It slides out and the new space's
/// tabs cascade in when the space changes, and all of it stays clipped inside the sidebar.
struct SpaceTabs: View {
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    @State private var scroll = ScrollPosition()
    @State private var manualScrollRequest: Int?
    private static let rootPinListID = "sidebar-root-pin-list"
    @State private var listFrame: CGRect = .zero
    @State private var offset: CGFloat = 0
    @State private var maxOffset: CGFloat = 0
    @AppStorage(Preferences.showPinnedRowsKey) private var showPinnedRows = true
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrastTabText = false
    @AppStorage("ark.tabs.shortcutHints") private var showShortcutHints = false
    @AppStorage(Preferences.ninthTabKey) private var ninthTab = false
    @State private var heldModifiers: NSEvent.ModifierFlags = []
    @State private var shortcutModifierMonitor: Any?
    @State private var addingRootFeed = false
    @State private var spaceHeaderHovered = false
    @FocusState private var spaceOptionsFocused: Bool
    @State private var showFocusedSpaceOptions = false
    @State private var renamingSpace: Space?
    @State private var editingSpaceTheme: Space?
    @State private var editingSpaceIcon: Space?
    @State private var sharingCollection: CollectionSnapshot?


    private func moveFolderToRoot(_ items: [String], in space: Space) -> Bool {
        guard !browser.isStandaloneWindow, let value = items.first, let id = PinFolderDragItem.folderID(value),
              space.movePinFolder(id, into: nil) else { return false }
        browser.library.scheduleSave()
        return true
    }

    /// A row in a section: a tab, or the gap a dragged tab would land in.
    private struct Slot: Identifiable {
        let id: PinFolderSidebarRow.LayoutID
        /// Nil for the gap.
        let tab: BrowserTab?
        /// The tab being dragged, folded to nothing where it was. Its row has to stay in the view
        /// tree, or SwiftUI drops the drag gesture that's carrying it.
        var collapsed = false
        static let gap = Slot(id: .gap, tab: nil)
        @MainActor static func tab(_ tab: BrowserTab, collapsed: Bool = false) -> Slot {
            Slot(id: .tab(tab.id), tab: tab, collapsed: collapsed)
        }
    }

    /// The section's tabs with a gap where the dragged one would land, and the dragged one folded
    /// away at its old place.
    private func slots(_ tabs: [BrowserTab], pinned: Bool, gapAllowed: Bool = true) -> [Slot] {
        var slots = tabs.filter { !dragging.isLifted($0.id) }.map { Slot.tab($0) }
        if gapAllowed, let target = dragging.rowGapTarget, pinned ? target.isPinned : target.isToday {
            slots.insert(.gap, at: min(target.index, slots.count))
        }
        if let i = tabs.firstIndex(where: { dragging.isLifted($0.id) }) {
            slots.insert(.tab(tabs[i], collapsed: true), at: min(i, slots.count))
        }
        return slots
    }

    var body: some View {
        @Bindable var browser = browser
        let space = browser.currentSpace
        let collapsed = !dragging.isPinPanel && space.pinsCollapsed
        let useRows = dragging.isPinPanel || showPinnedRows
        let allRootPins = collapsed || browser.isStandaloneWindow ? [] : (useRows ? space.rootPins : space.pinned)
        let pinnedSplit = useRows ? browser.sidebarSplitGroups(in: allRootPins, space: space) : []
        let rootPins = browser.sidebarRows(allRootPins, groups: pinnedSplit)
        let squareLayout = !useRows || rootPins.contains { $0.pinAsRow == false }
        let listedToday = dragging.isPinPanel ? [] : browser.listedToday(in: space)
        let todaySplit = browser.sidebarSplitGroups(in: listedToday, space: space)
        let todayTabs = dragging.isPinPanel ? [] : browser.visibleSidebarTodayTabs(in: space)
        let groupHeaders = firstGroupMembers(in: todayTabs)
        let pinned = slots(rootPins, pinned: true, gapAllowed: !collapsed && !space.isPrivate)
        let today = slots(todayTabs, pinned: false, gapAllowed: !dragging.isPinPanel)
        let hints = shortcutHints
        ZStack {
          ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    if dragging.isPinPanel {
                        HStack(spacing: 6) {
                            SpaceSymbolView(space.symbol)
                            Text(space.name).lineLimit(1)
                        }
                        .font(.headline).foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .dropDestination(for: String.self, action: { items, _ in _ = moveFolderToRoot(items, in: space) })
                        if space.pinned.isEmpty && space.pinFolders.isEmpty && browser.newFolderSpaceID == nil {
                            Text("Drag tabs here to pin them").font(.callout).foregroundStyle(.secondary).padding(8)
                        }
                    } else if browser.isStandaloneWindow {
                        Text(space.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .frame(height: 36, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                    } else if space.isPrivate {
                        TodaySectionHeader(space: space)
                    } else {
                        let action = space.pinsCollapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs"
                        HStack(spacing: 3) {
                            Button { browser.togglePinnedSection() } label: {
                                Group {
                                    if space.pinsCollapsed || spaceHeaderHovered {
                                        Image(systemName: space.pinsCollapsed ? "chevron.right" : "chevron.down")
                                            .font(.system(size: 12, weight: .bold))
                                    } else {
                                        SpaceSymbolView(space.symbol)
                                            .font(.system(size: 15))
                                            .fixedSize()
                                    }
                                }
                                .frame(width: 22, height: 28)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .focusable(true, interactions: .activate)
                            .accessibilityLabel(Text(action))
                            .chromeHint(action)
                            if renamingSpace === space {
                                SidebarNameField("Space Name", name: space.name) { name in
                                    guard renamingSpace === space else { return }
                                    renamingSpace = nil
                                    if let name, !name.isEmpty, name != space.name,
                                       browser.library.spaces.contains(where: { $0 === space }) {
                                        space.name = name
                                        browser.library.scheduleSave()
                                    }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .preference(key: SpaceNameEditingKey.self, value: true)
                            } else {
                                Text(space.name)
                                    .font(.system(size: 13, weight: .bold))
                                    .lineLimit(1)
                                    .accessibilityAddTraits(.isHeader)
                                    .gesture(TapGesture(count: 2).onEnded { renamingSpace = space }
                                        .exclusively(before: TapGesture().onEnded { browser.togglePinnedSection() }))
                            }
                            Spacer(minLength: 0)
                                .frame(height: 28)
                                .contentShape(.rect)
                                .onTapGesture { browser.togglePinnedSection() }
                            Menu { DeferredMenuContent { spaceMenu(for: space) } } label: {
                                Image(systemName: "ellipsis")
                                    .frame(width: 24, height: 24)
                                    .contentShape(.rect)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .opacity(spaceHeaderHovered || showFocusedSpaceOptions ? 1 : 0)
                            .focusable(true, interactions: .activate)
                            .focused($spaceOptionsFocused)
                            .onChange(of: spaceOptionsFocused) { _, focused in
                                showFocusedSpaceOptions = focused && !spaceHeaderHovered
                            }
                            .accessibilityLabel("Edit \(space.name)")
                            .chromeIconHint("Space Options")
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 36)
                        .background(.primary.opacity(spaceHeaderHovered ? 0.09 : 0), in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                        .background {
                            MacHoverArea { inside in
                                spaceHeaderHovered = inside
                                if inside { showFocusedSpaceOptions = false }
                            }
                        }
                        .onDisappear {
                            spaceHeaderHovered = false
                            showFocusedSpaceOptions = false
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let value = items.first else { return false }
                            let moved = PinFolderDragItem.moveToRoot(value, in: space)
                            if moved { browser.library.scheduleSave() }
                            return moved
                        }
                    }

                    if browser.newFolderSpaceID == space.id {
                        HStack(spacing: 7) {
                            Image(systemName: "folder")
                            SidebarNameField("Folder Name", name: "") { name in
                                guard browser.newFolderSpaceID == space.id else { return }
                                browser.newFolderSpaceID = nil
                                if let name, browser.currentSpace === space,
                                   space.addPinFolder(named: name) != nil {
                                    if !dragging.isPinPanel {
                                        space.pinsCollapsed = false
                                        showPinnedRows = true
                                    }
                                    browser.library.scheduleSave()
                                }
                            }
                        }
                        .font(.callout)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    }
                    if useRows && !browser.isStandaloneWindow && !space.isPrivate && !collapsed { PinFolderList(
                        space: space, save: browser.library.scheduleSave,
                        dropTarget: dragging.target?.folderHeaderID,
                        coordinateSpace: SidebarDragging.coordinateSpace,
                        revealedTabs: $browser.revealedFolderTabs,
                        folderLayout: { dragging.folderFrames[$0] = $1 },
                        openArticle: { _ = browser.newTab(url: $0, in: space, source: .link) },
                        openAllFolderTabs: { browser.openAllPinnedTabs(in: $0, space: space) },
                        selectFolderTab: { browser.select($0) },
                        refreshGitHub: { folderID in
                            let profileID = space.websiteProfileID
                            let profileRevision = space.websiteProfileRevision
                            let cookies = await browser.engine.cookies(for: browser.library.browsingProfile(in: space), url: URL(string: "https://github.com/pulls")!)
                            guard space.websiteProfileID == profileID, space.websiteProfileRevision == profileRevision,
                                  space.pinFolders.contains(where: { $0.id == folderID && $0.feed?.isGitHubPullRequests == true }) else { return }
                            if try await space.refreshGitHubPullRequests(cookies: cookies, existingFolderID: folderID, userInitiated: true) != nil { browser.library.scheduleSave() }
                        },
                        folderSplitGroups: { browser.sidebarSplitGroups(in: $0, space: space) },
                        didCopyFolderPins: { browser.duplicateSplitGroups(for: $0, in: space) },
                        moveFolderDestinations: browser.regularSpaces,
                        moveFolderToSpace: { folderID, destinationID in
                            guard let destination = browser.regularSpaces.first(where: { $0.id == destinationID }) else { return }
                            browser.library.movePinFolder(folderID, from: space, to: destination)
                        },
                        moveFolderToNewSpace: { folderID in
                            browser.presentSpaceCreation(movingFolder: (space.id, folderID))
                        },
                        turnFolderIntoSpace: { folder in
                            guard space.pinFolders.contains(where: { $0.id == folder.id && $0.feed == nil }) else { return }
                            let destination = browser.library.addSpace()
                            destination.name = folder.name
                            destination.websiteProfileID = space.websiteProfileID
                            if let icon = folder.icon, icon.hasPrefix("symbol:") {
                                destination.symbol = String(icon.dropFirst("symbol:".count))
                            } else if let icon = folder.icon, !icon.isEmpty {
                                destination.symbol = icon.hasPrefix("emoji:") ? icon : "emoji:\(icon)"
                            }
                            guard browser.library.movePinFolder(folder.id, from: space, to: destination) else {
                                browser.library.deleteSpace(destination, discardEmptyDraft: true)
                                return
                            }
                            destination.removePinFolder(folder.id)
                            browser.library.scheduleSave()
                            browser.selectSpace(destination)
                        },
                        deleteFolder: { browser.library.deletePinFolder($0, in: space) },
                        allowsCollectionSharing: space.id != Preferences.agentSpaceID,
                        shareHostedFolder: { sharingCollection = CollectionSnapshot(id: $0, archive: $1) },
                        rootFeedRequest: $addingRootFeed
                    ) { tab, paneCount in
                        DraggableTabRow(tab: tab, space: space, collapsed: dragging.isLifted(tab.id), paneCount: paneCount)
                    }
                    }

                    if !pinned.isEmpty {
                        let squareGap = !useRows || dragging.lift.flatMap { lift in rootPins.first { $0.id == lift.tabID } }?.pinAsRow == false
                        let pinRows = ForEach(pinned) { slot in
                            // Keep one layout child per slot, including the drag gap.
                            VStack(alignment: .leading, spacing: 0) {
                                row(slot, in: space, split: pinnedSplit)
                            }
                            .layoutValue(key: SquarePin.self, value: slot.tab.map { !useRows || $0.pinAsRow == false } ?? squareGap)
                        }
                        if squareLayout {
                            PinLayout() { pinRows }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 2) { pinRows }
                                .id(Self.rootPinListID)
                        }
                    }

                    if !dragging.isPinPanel && !space.isPrivate {
                        TodaySectionHeader(space: space)
                            .dropDestination(for: String.self, action: { items, _ in _ = moveFolderToRoot(items, in: space) })
                    }
                    if !dragging.isPinPanel {
                        NewTabRow(commandHeld: heldModifiers.contains(.command))
                            .dropDestination(for: String.self, action: { items, _ in _ = moveFolderToRoot(items, in: space) })
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
                                dragging.newTabFrame = $0
                            }
                    }

                    if !today.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(today) { slot in
                                VStack(alignment: .leading, spacing: 2) {
                                    if let tab = slot.tab, groupHeaders.contains(tab.id), let group = tab.todayGroup {
                                        let folded = browser.foldedTodayGroupIDs.contains(group.id)
                                        Button {
                                            if folded {
                                                browser.foldedTodayGroupIDs.remove(group.id)
                                            } else {
                                                browser.foldedTodayGroupIDs.insert(group.id)
                                                browser.selectedSidebarTodayIDs.formIntersection(browser.visibleSidebarTodayTabs(in: space).map(\.id))
                                            }
                                        } label: {
                                            HStack {
                                                Label(group.name, systemImage: folded ? "chevron.right" : "chevron.down")
                                                if let number = hints[group.id] {
                                                    Text("\(number)").fontWeight(.semibold)
                                                }
                                            }.font(.caption).foregroundStyle(highContrastTabText ? Color.primary : Color.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("\(folded ? "Expand" : "Collapse") \(group.name)")
                                        .disabled(dragging.lift != nil)
                                    }
                                    row(slot, in: space, split: todaySplit)
                                }
                            }
                        }
                    }

                    Spacer(minLength: 40)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { browser.showCommandBar(.newTab) }
                        .dropDestination(for: String.self, action: { items, _ in _ = moveFolderToRoot(items, in: space) })
                        .padding(.horizontal, -10)
                }
                .frame(minHeight: listFrame.height, alignment: .top)
                .padding(.horizontal, 10)
            }
            .contextMenu {
                if !dragging.isPinPanel && !space.isPrivate && !browser.isStandaloneWindow {
                    DeferredMenuContent { spaceMenu(for: space) }
                }
            }
            .scrollIndicators(.never)
            .scrollPosition($scroll)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { manualScrollRequest = browser.revealCurrentTabRequest }
            }
            .onScrollGeometryChange(for: [CGFloat].self) { g in
                [g.contentOffset.y, max(0, g.contentSize.height - g.containerSize.height)]
            } action: { _, v in offset = v[0]; maxOffset = v[1] }
            .task(id: browser.revealCurrentTabRequest) { @MainActor in
                guard browser.hasCurrentTabReveal, browser.currentSpace === space, let tab = browser.currentTab,
                      !dragging.isPinPanel || tab.isPinned else { return }
                let request = browser.revealCurrentTabRequest
                let rows = browser.visibleSidebarPinnedTabs(in: space) + browser.visibleSidebarTodayTabs(in: space)
                let members = browser.sidebarSplitMembers(containing: tab, in: space.allTabs, space: space)
                let target = rows.first { $0.id == tab.id } ?? rows.first { row in members.contains { $0.id == row.id } }
                guard let target else { return }
                // The lazy stack can estimate a distant child incorrectly after
                // scrolling out of a different stack. Its own frame is available
                // even with zero mounted rows. Uniform root rows map linearly
                // between the top of the first and the bottom of the last.
                let rootIndex = squareLayout ? nil : rootPins.firstIndex { $0.id == target.id }
                // Expanding a folder changes the height estimates of the lazy stacks.
                // Re-anchor only if layout displaced the requested row. A new request,
                // a user scroll or a drag takes precedence over any pending correction.
                await Task.yield()
                for delay in [0, 100, 200, 400, 800] {
                    if delay > 0 {
                        try? await Task.sleep(for: .milliseconds(delay))
                    }
                    guard !Task.isCancelled, browser.hasCurrentTabReveal, browser.currentSpace === space,
                          browser.revealCurrentTabRequest == request, manualScrollRequest != request,
                          dragging.lift == nil else { return }
                    if delay > 0, let frame = dragging.rowFrames[target.id],
                       dragging.listFrame.contains(CGPoint(x: frame.midX, y: frame.midY)) { continue }
                    if let rootIndex, rootPins.count > 1 {
                        let fraction = CGFloat(rootIndex) / CGFloat(rootPins.count - 1)
                        proxy.scrollTo(Self.rootPinListID, anchor: UnitPoint(x: 0.5, y: fraction))
                    } else {
                        proxy.scrollTo(PinFolderSidebarRow.LayoutID.tab(target.id), anchor: .center)
                    }
                }
            }
            .id(space.id)
            .transition(.identity)
            .task(id: space.automaticGitHubFolderIDs) {
                let folderIDs = space.automaticGitHubFolderIDs
                guard !folderIDs.isEmpty else { return }
                let refreshInterval: TimeInterval = 900
                while !Task.isCancelled {
                    for folderID in folderIDs {
                        guard !Task.isCancelled else { return }
                        await browser.refreshGitHubPullRequests(in: space, existingFolderID: folderID)
                    }
                    try? await Task.sleep(for: .seconds(refreshInterval))
                }
            }
          }
        }
        .sheet(item: $sharingCollection) { collection in
            CollectionLinkSheet(collection)
        }
        .popover(item: $editingSpaceTheme) { space in
            SpaceThemeEditor(space: space) { browser.library.scheduleSave() }
        }
        .popover(item: $editingSpaceIcon) { space in
            SpaceIconGrid(symbol: Binding(get: { space.symbol }, set: { space.symbol = $0 })) {
                browser.library.scheduleSave()
                editingSpaceIcon = nil
            }
        }
        .environment(\.tabNumberHints, hints)
        .onAppear {
            guard shortcutModifierMonitor == nil else { return }
            heldModifiers = NSEvent.modifierFlags.intersection([.command, .control])
            shortcutModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                if browser.nsWindow?.isKeyWindow == true {
                    heldModifiers = event.modifierFlags.intersection([.command, .control])
                }
                return event
            }
        }
        .onDisappear {
            if let shortcutModifierMonitor { NSEvent.removeMonitor(shortcutModifierMonitor) }
            shortcutModifierMonitor = nil
            heldModifiers = []
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === browser.nsWindow { heldModifiers = [] }
        }
        .animation(nil, value: space.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDragging.coordinateSpace)) } action: {
            listFrame = $0
            dragging.listFrame = $0
        }
        // Dragging near the top or bottom edge scrolls the list, so any slot can be reached.
        .task(id: dragging.lift != nil) {
            guard dragging.lift != nil else { return }
            while !Task.isCancelled {
                let speed = dragging.autoscrollSpeed(in: listFrame)
                if speed != 0, maxOffset > 0 {
                    let next = min(max(offset + speed, 0), maxOffset)
                    if next != offset {
                        scroll.scrollTo(y: next)
                        dragging.retarget?()
                    }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        .frame(maxHeight: .infinity)
        // Tabs sliding between spaces never spill out of the sidebar.
        .clipped()
    }

    @ViewBuilder private func spaceMenu(for space: Space) -> some View {
        Button("Change Space Icon…", systemImage: "face.smiling") { editingSpaceIcon = space }
        Button("Rename Space…", systemImage: "pencil") {
            // Let the menu return keyboard focus before the field requests it.
            DispatchQueue.main.async { renamingSpace = space }
        }
        Button("Edit Theme Color…", systemImage: "paintpalette") { editingSpaceTheme = space }
        if space.id != Preferences.agentSpaceID {
            Menu("Set Profile") {
                SpaceProfileChoices(browser: browser, space: space)
            }
        }
        Divider()
        Button("New Folder", systemImage: "folder.badge.plus") { browser.newFolderSpaceID = space.id }
        Menu("Live Folders") {
            Button("Add Feed…") {
                showPinnedRows = true
                space.pinsCollapsed = false
                addingRootFeed = true
            }
            Button("GitHub") {
                Task { await browser.refreshGitHubPullRequests(in: space) }
            }
        }
        Divider()
        if space.id != Preferences.agentSpaceID,
           let archive = SpaceLinkArchive(space: space, websiteProfileName: browser.library.websiteProfileName(for: space)) {
            CollectionShareMenu("Share Space", archive: archive) {
                sharingCollection = CollectionSnapshot(id: space.id, archive: archive)
            }
            if browser.regularSpaces.count > 1 {
                Menu("Export “\(space.name)” into Folder", systemImage: "folder.badge.plus") {
                    ForEach(browser.regularSpaces) { destination in
                        Button {
                            if archive.copyIntoFolder(in: destination) { browser.library.scheduleSave() }
                        } label: {
                            SpaceSymbolView(destination.symbol).menuLabel(destination.name)
                        }
                        .labelStyle(.titleAndIcon)
                        .disabled(destination.id == space.id)
                    }
                }
            }
        }
        Button("Manage Spaces…", systemImage: "slider.horizontal.3") {
            browser.library.openSettings(pane: "spaces")
        }
        Divider()
        Button("Delete Space", systemImage: "trash", role: .destructive) {
            browser.spacePendingDeletion = space
        }
        .disabled(browser.regularSpaces.count <= 1)
    }

    private var shortcutHints: [UUID: Int] {
        guard showShortcutHints else { return [:] }
        let usesControl = UserDefaults.standard.bool(forKey: Preferences.spacesOnCommandKey)
        guard heldModifiers.contains(usesControl ? .control : .command) else { return [:] }
        let targets = browser.numberedSidebarItems
        var hints = Dictionary(uniqueKeysWithValues: targets.prefix(8).enumerated().map { ($0.element.id, $0.offset + 1) })
        if targets.count > 8 { hints[targets[ninthTab ? 8 : targets.count - 1].id] = 9 }
        let modifiers: KeyCombo.Modifiers = usesControl ? .control : .command
        return hints.filter { _, number in
            Shortcuts.shared.keys(for: ShortcutAction.sidebarItems[number - 1]).contains(KeyCombo(String(number), modifiers))
        }
    }

    private func firstGroupMembers(in rows: [BrowserTab]) -> Set<UUID> {
        var groups = Set<UUID>()
        return Set(rows.compactMap { tab in
            guard let id = tab.todayGroup?.id, groups.insert(id).inserted else { return nil }
            return tab.id
        })
    }

    @ViewBuilder private func row(_ slot: Slot, in space: Space, split: [[BrowserTab]]) -> some View {
        if let tab = slot.tab {
            let count = split.first { $0.contains { $0.id == tab.id } }?.count ?? 1
            DraggableTabRow(tab: tab, space: space, collapsed: slot.collapsed, paneCount: count,
                            flatPin: tab.isPinned && !showPinnedRows && !dragging.isPinPanel)
        } else if let lift = dragging.lift, !lift.isFavourite, dragging.rowGapTarget == lift.origin,
                  let tab = space.allTabs.first(where: { $0.id == lift.tabID }) {
            TabRow(tab: tab, selected: true, paneMembers: lift.paneMembers, isLifted: true)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            SidebarInsertionLine()
                .opacity(dragging.target == dragging.rowGapTarget ? 1 : 0)
        }
    }
}

enum SquarePin: LayoutValueKey {
    static let defaultValue = false
}

/// Keep the same view identity while dragging a pin between rows of tiles.
struct PinLayout: Layout {
    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let side = min(width, 48)
        var x: CGFloat = 0
        var y: CGFloat = 0
        return subviews.map { view in
            let tile = view[SquarePin.self]
            let itemWidth = tile ? side : width
            let size = view.sizeThatFits(.init(width: itemWidth, height: nil))
            guard size.height > 0 else { return CGRect(x: x, y: y, width: itemWidth, height: 0) }
            if x > 0 && (!tile || x + side > width) { x = 0; y += side + 2 }
            let frame = CGRect(x: x, y: y, width: itemWidth, height: tile ? side : size.height)
            if tile { x += side + 4 } else { y = frame.maxY + 2 }
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 260
        let last = frames(width: width, subviews: subviews).last { $0.height > 0 }
        return CGSize(width: width, height: last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// A tab row that can be picked up and dragged around the sidebar.
private struct DraggableTabRow: View {
    @Environment(\.sidebarDropColor) private var dropColor
    @Environment(\.isSidebarDragPreview) private var nativeDragPreview
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    let tab: BrowserTab
    let space: Space
    /// Being dragged: folded to nothing, but kept so its gesture lives on.
    let collapsed: Bool
    var paneCount = 1
    /// Distinguishes the temporary flat tile grid from the saved folder hierarchy.
    var flatPin = false
    @GestureState private var held = false
    @Namespace private var frameOwner

    @ViewBuilder private var splitDropIndicator: some View {
        if case .split(let id, let before) = dragging.target {
            let ids = browser.split(containing: tab.id, in: space)?.tabs ?? [tab.id]
            if let index = ids.firstIndex(of: id) {
                GeometryReader { geometry in
                    let width = geometry.size.width / CGFloat(ids.count)
                    RoundedRectangle(cornerRadius: 6).fill(dropColor.opacity(0.28))
                        .frame(width: width / 2)
                        .offset(x: width * (CGFloat(index) + (before ? 0 : 0.5)))
                }.allowsHitTesting(false)
            }
        }
    }

    private var insertionEdge: VerticalEdge? {
        guard !collapsed, case .folderSlot(let folderID, let index) = dragging.target,
              tab.pinFolderID == folderID else { return nil }
        let pins = space.pinned.filter { $0.pinFolderID == folderID }
        let groups = browser.sidebarSplitGroups(in: pins, space: space)
        let moving = groups.first { $0.contains { dragging.isLifted($0.id) } } ?? []
        let movingIDs = Set(moving.map(\.id))
        let siblings = browser.sidebarRows(pins, groups: groups).filter { !dragging.isLifted($0.id) && !movingIDs.contains($0.id) }
        if siblings.indices.contains(index), siblings[index].id == tab.id { return .top }
        if index == siblings.count, siblings.last?.id == tab.id { return .bottom }
        return nil
    }

    private func recordFrame(_ frame: CGRect) {
        let rows = dragging.isPinPanel || UserDefaults.standard.object(forKey: Preferences.showPinnedRowsKey) == nil
            || UserDefaults.standard.bool(forKey: Preferences.showPinnedRowsKey)
        // A disappearing row can report its old frame after its replacement has appeared.
        guard frame.height > 0, !tab.isPinned || flatPin != rows else { return }
        dragging.rowFrames.record(frame, for: tab.id, owner: frameOwner)
    }

    // Selection changes every time the user visits a tab. Only refresh the row
    // content, leaving the drag gesture and frame tracking intact.
    private struct RowContent: View {
        @Environment(Browser.self) private var browser
        let tab: BrowserTab
        let space: Space
        let paneCount: Int
        let isLifted: Bool

        var body: some View {
            let split = paneCount > 1 ? browser.split(containing: tab.id, in: space) : nil
            let members = split.flatMap { browser.splitMembers(of: $0, in: space) } ?? []
            let selection = browser.selectedTabID(in: space)
            TabRow(tab: tab, selected: selection == tab.id || members.contains { $0.id == selection },
                   bulkSelected: browser.selectedSidebarPinIDs.contains(tab.id) || browser.selectedSidebarTodayIDs.contains(tab.id),
                   paneMembers: members, isLifted: isLifted)
        }
    }

    var body: some View {
        RowContent(tab: tab, space: space, paneCount: paneCount, isLifted: collapsed || nativeDragPreview)
            .overlay { splitDropIndicator }
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDragging.coordinateSpace))
                .updating($held) { _, held, _ in held = true }
                .onChanged { dragging.changed(tab, $0, in: space, browser: browser) }
                .onEnded { value in
                    dragging.changed(tab, value, in: space, browser: browser)
                    dragging.ended(tab, in: space, browser: browser)
                })
            // A drag the system cancels (no onEnded) still puts the tab down.
            .onChange(of: held) { _, now in
                if !now {
                    // Give onEnded the release before cleaning up a cancelled gesture.
                    DispatchQueue.main.async {
                        dragging.cancelledUntilRelease = false
                        if dragging.isLifted(tab.id) { dragging.cancelSplitOrEnd(tab, in: space, browser: browser) }
                    }
                }
            }
            .frame(height: collapsed ? 0 : nil, alignment: .top)
            // Lazy rows can reappear at exactly their old position. Restore the
            // frame removed on disappearance even if the geometry didn't change.
            .background {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .named(SidebarDragging.coordinateSpace))
                    Color.clear
                        .onAppear { recordFrame(frame) }
                        .onChange(of: frame) { _, next in recordFrame(next) }
                        .onDisappear { dragging.rowFrames.remove(tab.id, owner: frameOwner) }
                }
                .allowsHitTesting(false)
            }
            .opacity(collapsed ? 0 : 1)
            .clipped()
            .overlay(alignment: insertionEdge == .bottom ? .bottom : .top) {
                if let edge = insertionEdge {
                    SidebarInsertionLine().offset(y: edge == .bottom ? 2 : -2)
                }
            }
            // Cancels the stack's spacing, so the folded row takes no room at all.
            .padding(.bottom, collapsed ? -2 : 0)
    }
}

struct TodaySectionHeader: View {
    @Environment(Browser.self) private var browser
    let space: Space

    var body: some View {
        HStack(spacing: space.isPrivate ? 6 : 8) {
            if space.isPrivate {
                SpaceSymbolView(space.symbol).font(.system(size: 11, weight: .semibold))
                Text(space.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                Spacer()
            } else {
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
                    .accessibilityHidden(true)
            }
            if !browser.clearableTodayTabs(in: space).isEmpty {
                Button { withAnimation(Motion.spring) { browser.clearToday() } } label: {
                    Text("Clear")
                        .frame(minWidth: 32, minHeight: 20)
                        .contentShape(.rect)
                }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear Tabs")
                    .chromeHint("Close the other Today tabs in this space")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: space.isPrivate ? 28 : 20)
    }
}

private struct NewTabRow: View {
    @Environment(Browser.self) private var browser
    @State private var hovering = false
    let commandHeld: Bool

    var body: some View {
        let pasteAndGo = hovering && commandHeld && NSPasteboard.general.singleWebURL != nil
        Button {
            if pasteAndGo { browser.pasteURLAsNewTab() }
            else { browser.showCommandBar(.newTab) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pasteAndGo ? "doc.on.clipboard" : "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16, height: 16)
                Text(pasteAndGo ? "Paste and Go" : "New Tab")
            }
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .chromeHint(pasteAndGo ? "Paste and Go" : "New Tab",
                    shortcut: Shortcuts.shared.display(pasteAndGo ? .pasteURLAsNewTab : .newTab))
        .font(.system(size: 13))
        .foregroundStyle(.primary)
        .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .background(MacHoverArea { inside in
            withAnimation(Motion.snappy) { hovering = inside }
        })
    }
}

/// One tab in the sidebar.
struct TabRow: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging
    @Environment(\.tabNumberHints) private var tabNumberHints
    @Environment(\.sidebarPreviewEdge) private var previewEdge
    @AppStorage(Preferences.dimSleepingTabsKey) private var dimSleepingTabs = false
    @AppStorage(Preferences.highContrastTabTextKey) private var highContrastTabText = false
    @AppStorage("ark.tabs.showActiveAddress") private var showActiveAddress = false
    @AppStorage(Preferences.showPinnedRowsKey) private var showPinnedRows = true
    @AppStorage(Preferences.pinPreviewsKey) private var pinPreviews = true
    @AppStorage(MacTabPreviewSettings.accountsKey) private var accountPreviews = true
    @AppStorage(MacTabPreviewSettings.recentPagesKey) private var recentPages = true
    @AppStorage(Preferences.clickActiveTabRenamesKey) private var clickActiveTabRenames = false
    @AppStorage(Preferences.clickActiveTabEditsAddressKey) private var clickActiveTabEditsAddress = false
    let tab: BrowserTab
    let selected: Bool
    var bulkSelected = false
    var paneMembers: [BrowserTab] = []
    private var paneCount: Int { max(1, paneMembers.count) }
    /// Drawn under the pointer while dragged.
    var isLifted = false
    @State private var hovering = false
    @State private var iconHovering = false
    @State private var hoveringClose = false
    @State private var pinPreview: NSImage?
    @State private var pinPreviewShown = false
    @State private var pinPreviewTask: Task<Void, Never>?
    /// Renaming in place: double-click the tab, or Rename Tab… in its menu.
    @State private var draft: String?
    @State private var renameOriginal = ""
    @State private var iconTargets: [BrowserTab] = []
    @FocusState private var nameFocused: Bool

    private var recentPageSource: MacRecentPageSource? {
        guard paneCount == 1 else { return nil }
        return MacRecentPageSource.tab(tab, in: browser, recentPagesEnabled: recentPages, accountsEnabled: accountPreviews)
    }

    private var previewSuspended: Bool {
        isLifted || hoveringClose || draft != nil || !iconTargets.isEmpty || browser.editingPinnedPage?.id == tab.id || dragging.lift != nil
    }

    private var offersThumbnail: Bool {
        pinPreviews && tab.isPinned && tab.hasLiveMacPage && !tab.isPrivate && !previewSuspended && !browser.currentSpace.isPrivate
            && browser.currentSpace.id != Preferences.agentSpaceID && recentPageSource == nil
    }

    var body: some View {
        let dimmed = dimSleepingTabs && !selected && !bulkSelected && !hovering && !isLifted && draft == nil
            && !tab.hasLiveMacPage && tab.url != nil && !browser.isShowing(tab.id)
        let square = tab.isPinned && ((!dragging.isPinPanel && !showPinnedRows) || (tab.pinFolderID == nil && tab.pinAsRow == false))
        let address = selected && draft == nil ? TabAddressAtRest.make(tab.url) : nil
        let showAddress = address.map { $0.warns || (showActiveAddress && !hovering) } ?? false
        HStack(spacing: square ? 0 : 10) {
            if square || paneMembers.isEmpty || draft != nil {
                ZStack {
                    if tab.canReturnToPinnedPage, let home = tab.pinnedHomeURL {
                        Button {
                            let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .option, .control, .shift])
                            browser.returnToPinnedPage(tab, keepingCurrentPage: flags == .command)
                        } label: {
                            ZStack {
                                TabIcon(tab: tab, size: 16).opacity(iconHovering ? 0 : 1)
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .opacity(iconHovering ? 1 : 0)
                            }
                            .frame(width: 16, height: 16)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { iconHovering = $0 }
                        .accessibilityLabel("Back to Pinned Page")
                        .accessibilityValue(home.absoluteString)
                        .chromeHint("Return to \(home.absoluteString). Command-click to open the current address in Today.")
                    } else {
                        TabIcon(tab: tab, size: 16)
                    }
                    if tab.isLoading && tab.estimatedProgress < 0.5 {
                        ProgressView().controlSize(.mini)
                    }
                    if paneCount > 1 {
                        Text("\(paneCount)")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 12, height: 12)
                            .background(Color.accentColor, in: Circle())
                            .offset(x: 5, y: 5)
                    }
                }
                .frame(width: 16, height: 16)
                .opacity(dimmed ? 0.55 : 1)
                .overlay(alignment: .topTrailing) {
                    if square, tab.hasLiveMacPage,
                       let unread = Self.unreadCount(title: tab.title, host: tab.url?.host()) {
                        TabUnreadBadge(count: unread)
                            .offset(x: 6, y: -5)
                    }
                }
            }
            if !square {
                Group {
                    if draft != nil {
                        TextField("Tab Name", text: Binding(get: { draft ?? "" }, set: { draft = $0 }),
                                  prompt: Text(tab.title.isEmpty ? "Tab Name" : tab.title))
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .onSubmit(commitRename)
                            .onExitCommand { draft = nil }
                            .onChange(of: nameFocused) { if !nameFocused { commitRename() } }
                            // Renaming a tab that isn't the selected one: switching to any tab keeps the name too.
                            .onChange(of: browser.currentTab?.id) { commitRename() }
                    } else if paneMembers.count > 1 {
                        HStack(spacing: 4) {
                            ForEach(paneMembers) { member in
                                if member.id != paneMembers.first?.id { Divider().frame(height: 14) }
                                Button {
                                    let flags = NSApp.currentEvent?.modifierFlags ?? []
                                    let multiSelect = flags.contains(.command) || flags.contains(.shift)
                                    browser.clickSidebarTab(multiSelect ? tab : member, modifiers: flags, groupedSplit: true)
                                } label: {
                                    HStack(spacing: 5) {
                                        TabIcon(tab: member, size: 14)
                                        Text(member.displayTitle).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(member.displayTitle)
                                .accessibilityAddTraits(browser.currentTab?.id == member.id ? .isSelected : [])
                                .chromeHint((hovering || voiceOver) && !previewSuspended ? member.hoverAddress : "")
                                if !member.isPinned {
                                    tabActionButton(for: member, visible: selected || hovering)
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 4) {
                                if showAddress, address?.warns == true {
                                    Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                                }
                                Text(showAddress ? (address?.text ?? tab.displayTitle) : tab.displayTitle)
                                    .lineLimit(1).truncationMode(showAddress ? .head : .tail).foregroundStyle(.primary)
                            }
                            if let group = tab.todayGroup {
                                TodayGroupLabel(group: group, highContrast: highContrastTabText)
                            }
                        }
                    }
                }
                .opacity(dimmed && !highContrastTabText ? 0.55 : 1)
                // Give the title the row's remaining width directly. A Spacer adds an HStack gap
                // before itself, which needlessly shortens long titles before trailing badges/buttons.
                .frame(maxWidth: .infinity, alignment: .leading)
                // The row already tracks the pointer. Avoid installing an AppKit
                // tooltip anchor for every title during a Space switch.
                .chromeHint((hovering || voiceOver) && paneMembers.count <= 1 && recentPageSource == nil
                            && !offersThumbnail && !previewSuspended ? tab.hoverAddress : "")
                if tab.isPlayingAudio || tab.isAudioMuted {
                    TabAudioButton(tab: tab)
                }
                if let call = tab.call {
                    CallBadge(call: call)
                        .transition(.scale.combined(with: .opacity))
                }
                let notes = openNoteCount(tab.url, in: browser.library)
                if notes > 0 {
                    // The close button reserves its width so this badge stays put on hover.
                    Button {
                        browser.select(tab)
                        if browser.panel != "notes" { browser.showPanel("notes") }
                    } label: {
                        Text(verbatim: "\(notes)")
                            .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NoteColor.ink)
                            .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                            .background(NoteColor.pin.opacity(0.85), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .chromeIconHint(notes == 1 ? "Show Note" : "Show \(notes) Notes")
                    .transition(.scale.combined(with: .opacity))
                }
                if let number = tabNumberHints[tab.id], draft == nil {
                    shortcutNumber(number)
                }
                if paneMembers.isEmpty || tab.isPinned {
                    let showSelectedAction = selected && (!paneMembers.isEmpty || (tab.isPinned && browser.isSidebarPeeking))
                    tabActionButton(for: tab, visible: hovering || isLifted || showSelectedAction)
                }
            }

        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(maxWidth: square ? .infinity : nil)
        .frame(height: square ? 48 : 34)
        .overlay(alignment: .topTrailing) {
            if square, let number = tabNumberHints[tab.id], draft == nil {
                shortcutNumber(number)
                    .padding(3)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if square, address?.warns == true {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
                    .padding(3).allowsHitTesting(false)
            }
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: square ? 9 : isLifted ? 10 : 17, style: .continuous)
            if isLifted {
                SidebarDragRowBackground(cornerRadius: square ? 9 : 10)
            } else {
                shape.fill(selected ? AnyShapeStyle(SelectedFill())
                        : AnyShapeStyle(bulkSelected ? Color.accentColor.opacity(0.14) : (hovering || square ? SidebarDragRowBackground.hoverFill : Color.clear)))
            }
        }
        .overlay {
            if selected && !square && !isLifted {
                Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.18), lineWidth: 0.75)
                    .allowsHitTesting(false)
            } else if bulkSelected && !selected && !isLifted {
                RoundedRectangle(cornerRadius: square ? 9 : 17, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.42), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(selected && !isLifted ? 0.08 : 0), radius: 1.5, y: 1)
        .contentShape(.rect)
        .onTapGesture {
            let modifiers = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
            if selected, draft == nil,
               modifiers.intersection([.command, .shift, .option, .control]).isEmpty {
                if clickActiveTabRenames, !square {
                    startRename()
                } else if clickActiveTabEditsAddress && !clickActiveTabRenames {
                    browser.showCommandBar(.editCurrent)
                } else {
                    browser.clickSidebarTab(tab, modifiers: modifiers, groupedSplit: !paneMembers.isEmpty)
                }
            } else {
                browser.clickSidebarTab(tab, modifiers: modifiers, groupedSplit: !paneMembers.isEmpty)
            }
        }
        // Alongside the single click, so selecting a tab never waits to see if a second click follows.
        .simultaneousGesture(TapGesture(count: 2).onEnded { startRename() })
        // Moving to another tab, however it happens, finishes a rename left open (clicking a row
        // doesn't take focus from the field, so its own focus change never comes).
        .onChange(of: selected) { if !selected { commitRename() } }
        .background {
            MacHoverArea { inside in
                hovering = inside
                updatePinPreview(hovered: inside)
            }
        }
        .onDisappear {
            hovering = false
            hoveringClose = false
            pinPreviewTask?.cancel()
            pinPreviewShown = false
            pinPreview = nil
        }
        .background {
            // Only live pins can produce a WebKit thumbnail. Ordinary Today
            // tabs and sleeping pins need no snapshot observers or popover.
            if pinPreviews && tab.isPinned && tab.hasLiveMacPage {
                thumbnailAnchor
            }
        }
        .modifier(MacRecentPagesPreview(source: recentPageSource, hovered: hovering, suspended: previewSuspended,
                                       fallbackHelp: square && !tab.canReturnToPinnedPage && !offersThumbnail ? tab.hoverAddress : nil))
        .accessibilityLabel(Text(address?.warns == true ? "\(tab.displayTitle), \(address?.text ?? "")" : tab.displayTitle), isEnabled: square)
        .popover(isPresented: Binding(get: { square && draft != nil }, set: { if !$0 { commitRename() } })) {
            TextField("Tab Name", text: Binding(get: { draft ?? "" }, set: { draft = $0 }))
                .focused($nameFocused)
                .onSubmit(commitRename)
                .onExitCommand { draft = nil }
                .padding(8).frame(width: 200)
        }
        .popover(isPresented: Binding(get: { !iconTargets.isEmpty }, set: { if !$0 { iconTargets = [] } })) {
            SidebarTabIconEditor(targets: $iconTargets)
        }
        .contextMenu { TabMenu(tab: tab, rename: startRename, editIcon: { iconTargets = $0 }, groupRow: paneCount > 1) }
    }

    private var thumbnailAnchor: some View {
        Color.clear
            .allowsHitTesting(false)
            .onDisappear { updatePinPreview(hovered: false) }
            .onChange(of: offersThumbnail, initial: true) { _, enabled in
                if hovering { updatePinPreview(hovered: enabled) }
            }
            .onChange(of: tab.url) { _, _ in updatePinPreview(hovered: false) }
            .onChange(of: browser.selectedSpaceID) { _, _ in updatePinPreview(hovered: false) }
            .onChange(of: browser.currentSpace.websiteProfileRevision) { _, _ in updatePinPreview(hovered: false) }
            .popover(isPresented: $pinPreviewShown, arrowEdge: previewEdge) {
                VStack(alignment: .leading, spacing: 8) {
                    if let pinPreview {
                        Image(nsImage: pinPreview).resizable().scaledToFit()
                            .frame(width: 240, height: 150).clipped()
                    }
                    Text(tab.displayTitle).font(.headline).lineLimit(2)
                    if tab.url != nil { Text(verbatim: tab.hoverAddress).font(.caption).foregroundStyle(.secondary) }
                    if let unread = Self.unreadCount(title: tab.title, host: tab.url?.host()) {
                        Text("\(unread) unread").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(12).frame(width: 264, alignment: .leading)
            }
    }

    private func shortcutNumber(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.regularMaterial, in: .capsule)
            .allowsHitTesting(false)
            .accessibilityLabel("Tab shortcut \(number)")
    }

    /// A best-effort count from the loaded page title, not a mailbox query.
    static func unreadCount(title: String, host: String?) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let mailHosts: Set<String> = ["mail.google.com", "outlook.live.com", "outlook.office.com",
                                      "outlook.office365.com", "mail.proton.me", "app.fastmail.com",
                                      "mail.yahoo.com", "mail.zoho.com", "app.hey.com"]
        let prefix = trimmed.components(separatedBy: " - ").first?.components(separatedBy: " – ").first ?? trimmed
        let source = trimmed.hasPrefix("(") ? trimmed : (mailHosts.contains(host?.lowercased() ?? "") ? prefix : "")
        guard let open = source.firstIndex(of: "("), let close = source[open...].firstIndex(of: ")") else { return nil }
        var digits = String(source[source.index(after: open)..<close])
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: " ", with: "")
        let more = digits.hasSuffix("+")
        if more { digits.removeLast() }
        guard (1...5).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let count = Int(digits), count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)\(more ? "+" : "")"
    }

    @ViewBuilder
    private func tabActionButton(for target: BrowserTab, visible: Bool) -> some View {
        if visible {
            tabActionButton(for: target)
                .onHover { hoveringClose = $0 }
                .onDisappear { hoveringClose = false }
        } else {
            // Reserve the button's space without observing the active tab and
            // split in every hidden close button on every selection change.
            Color.clear.frame(width: 18, height: 18).allowsHitTesting(false)
        }
    }

    private func tabActionButton(for target: BrowserTab) -> some View {
        let pins = target.isPinned ? (paneMembers.isEmpty ? [target] : paneMembers) : []
        let unload = pins.contains { $0.hasLiveMacPage || browser.isShowing($0.id) }
        let deletesPins = !pins.isEmpty && !unload
        let title = deletesPins ? "Move to Trash" : unload ? (pins.count > 1 ? "Unload Split View" : "Unload Tab") : "Close Tab"
        return Button {
            withAnimation(Motion.snappy) {
                if deletesPins {
                    browser.library.trashPinnedItem(pins)
                } else if unload && pins.count > 1 {
                    browser.closeSidebarRow(target)
                } else {
                    _ = browser.close(target)
                }
            }
        } label: {
            Image(systemName: unload ? "minus" : "xmark")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text(verbatim: title))
        .chromeIconHint(title, shortcut: browser.currentTab?.id == target.id && !deletesPins && pins.count <= 1 ? Shortcuts.shared.display(.close) : nil)
    }

    private func updatePinPreview(hovered: Bool) {
        pinPreviewTask?.cancel()
        guard hovered, offersThumbnail else {
            pinPreviewShown = false
            pinPreview = nil
            return
        }
        let space = browser.currentSpace
        let profileRevision = space.websiteProfileRevision
        func isCurrent() -> Bool {
            offersThumbnail && browser.currentSpace === space && space.websiteProfileRevision == profileRevision
                && space.pinned.contains(where: { $0 === tab })
        }
        pinPreviewTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, hovering, isCurrent(), let url = tab.url else { return }
            guard let controller = browser.library.existingController(for: tab),
                  let web = controller.page.view as? WKWebView, !web.bounds.isEmpty else { return }
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = 240
            let image = try? await web.takeSnapshot(configuration: config)
            guard !Task.isCancelled, hovering, isCurrent(), tab.url == url, browser.library.existingController(for: tab)?.page.view === web,
                  let image else { return }
            pinPreview = image
            pinPreviewShown = true
        }
    }

    private func startRename() {
        guard draft == nil else { return }
        updatePinPreview(hovered: false)
        renameOriginal = tab.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = tab.displayTitle
        DispatchQueue.main.async {
            nameFocused = true
            // The whole name selected, so typing replaces it, as when renaming in Finder.
            DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
        }
    }

    /// Keeps the new name, or goes back to the page's own title when the field is left empty.
    private func commitRename() {
        guard let draft else { return }
        self.draft = nil
        browser.renameSidebarTab(tab, from: renameOriginal, to: draft)
    }
}

extension Browser {
    func promptToRename(_ tab: BrowserTab) {
        guard let window = nsWindow, window.attachedSheet == nil else { return }
        let original = tab.displayTitle
        let field = NSTextField(string: original)
        field.frame.size = NSSize(width: 260, height: 24)
        let prompt = NSAlert()
        prompt.messageText = "Rename Tab"
        prompt.accessoryView = field
        prompt.addButton(withTitle: "Rename")
        prompt.addButton(withTitle: "Cancel")
        prompt.window.initialFirstResponder = field
        prompt.beginSheetModal(for: window) { [weak self, weak tab] response in
            guard response == .alertFirstButtonReturn, let self, let tab else { return }
            self.renameSidebarTab(tab, from: original, to: field.stringValue)
        }
    }

    func renameSidebarTab(_ tab: BrowserTab, from original: String, to draft: String) {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // A page can update its title while the editor is open.
        guard name != original.trimmingCharacters(in: .whitespacesAndNewlines), space(containing: tab) != nil else { return }
        tab.customTitle = name.isEmpty || name == tab.title ? nil : name
        library.scheduleSave()
        library.tabMirroringDidChange(tab)
    }
}

struct SidebarTabIconEditor: View {
    @Environment(Browser.self) private var browser
    @Binding var targets: [BrowserTab]

    var body: some View {
        let current = targets.first?.customIcon
        SidebarIconPicker(current: targets.allSatisfy { $0.customIcon == current } ? current : nil,
                          resetLabel: "Use Website Icon", canReset: targets.contains { $0.customIcon != nil }) { icon in
            let space = browser.currentSpace
            let changed = targets.filter { browser.space(containing: $0) === space && $0.customIcon != icon }
            targets = []
            guard !changed.isEmpty else { return }
            for tab in changed { tab.customIcon = icon }
            browser.library.scheduleSave()
            browser.library.tabMirroringDidChange(in: space, from: browser)
        }
    }
}

/// A live tab's sound indicator; unavailable engines show status without a mute action.
struct TabAudioButton: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab

    var body: some View {
        let canToggle = browser.library.canChangeAudioMute(for: tab)
        Button {
            browser.library.setAudioMuted(!tab.isAudioMuted, for: tab)
        } label: {
            Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canToggle)
        .accessibilityLabel(tab.isAudioMuted ? "Unmute Tab" : "Mute Tab")
        .chromeIconHint(canToggle ? (tab.isAudioMuted ? "Unmute Tab" : "Mute Tab") : "Tab is playing audio")
    }
}

struct TabUnreadBadge: View {
    let count: String

    var body: some View {
        Text(count)
            .font(.system(size: 8, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 3)
            .frame(minWidth: 12, minHeight: 12)
            .background(Color.red, in: Capsule())
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityLabel("\(count) unread")
    }
}

/// Marks a tab that's in a call, so it's easy to find your way back. Green while the camera is on and
/// orange with just the microphone, the colours macOS uses for the same thing; grey when muted.
struct CallBadge: View {
    let call: TabCall
    /// A round dot (on a favourite tile) instead of the row capsule.
    var compact = false

    private var symbol: String {
        if call.camera { return "video.fill" }
        return call.microphone ? "mic.fill" : "mic.slash.fill"
    }

    private var fill: Color {
        if call.camera { return .green }
        return call.microphone ? .orange : Color(nsColor: .systemGray)
    }

    private var label: String {
        if call.camera { return "In a call, camera on" }
        return call.microphone ? "In a call, microphone on" : "In a call, muted"
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: compact ? 7.5 : 9, weight: .bold))
            .foregroundStyle(.black.opacity(0.75))
            .frame(width: compact ? 15 : 22, height: compact ? 15 : 16)
            .background(fill, in: .capsule)
            .overlay { if compact { Capsule().strokeBorder(.background, lineWidth: 1.5) } }
            .contentTransition(.symbolEffect(.replace))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .chromeHint(label)
    }
}

private extension TabSplit {
    func canAddPane(beside id: UUID) -> Bool {
        [Axis.sideBySide, .stacked].contains { layout.splitting(id, with: id, on: $0) != nil }
    }
}

private struct SplitRowMenuActions: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let split: TabSplit
    let members: [BrowserTab]

    var body: some View {
        let links = members.compactMap(browser.sidebarLink).filter(SpaceLinkArchive.Link.isSafeWebURL)
        if !links.isEmpty {
            PageShareMenu(urls: links, isSplit: true)
            Divider()
        }
        Button("Separate All Tabs", systemImage: "rectangle.split.2x1") { browser.separateSplit(containing: tab) }
        Button("Add Tab…", systemImage: "plus") {
            browser.select(tab)
            browser.addBlankSplitPane(beside: tab)
        }
        .disabled(!split.canAddPane(beside: tab.id))
        if members.count == 2 {
            Button(split.axis == .sideBySide ? "Convert to Vertical Split View" : "Convert to Horizontal Split View") {
                browser.select(tab)
                browser.setSplitAxis(split.axis == .sideBySide ? .stacked : .sideBySide)
            }
        }
        Divider()
        Menu("Tab Options") {
            ForEach(members) { member in
                Menu(member.displayTitle) {
                    Button("Separate from Split View") {
                        browser.select(member)
                        browser.removeSplitPane(member)
                    }
                    let link = browser.sidebarLink(member)
                    if let link {
                        PageShareMenu(urls: [link])
                    }
                    Button(member.isAudioMuted ? "Unmute" : "Mute") {
                        browser.library.setAudioMuted(!member.isAudioMuted, for: member)
                    }
                    .disabled(!browser.library.canChangeAudioMute(for: member))
                    if let link {
                        Divider()
                        Button("Copy Link") { browser.copyLinks([link]) }
                        Button("Copy Link as Markdown") {
                            browser.copyLinkAsMarkdown(link, title: member.displayTitle, preserveURL: true)
                        }
                    }
                    if member.isPinned {
                        Divider()
                        Button("Unload Tab") { browser.close(member) }
                    }
                    if !member.isPrivate && member.favoriteID == nil {
                        Divider()
                        Button("Archive Item") { browser.library.archiveSplit(split, pane: member, in: browser) }
                            .disabled(member.url == nil)
                    }
                }
            }
        }
    }
}

struct TabMenu: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    /// Starts renaming the tab in place, where the menu's row can.
    var rename: (() -> Void)? = nil
    var editIcon: (([BrowserTab]) -> Void)? = nil
    /// The collapsed sidebar row represents the whole split, unlike a pane's own menu.
    var groupRow = false

    var body: some View {
        let selection = browser.selectedSidebarTabs
        if selection.count > 1, selection.contains(where: { $0 === tab }) {
            selectionMenu(selection)
        } else {
            singleRowMenu
        }
    }

    @ViewBuilder private func selectionMenu(_ selection: [BrowserTab]) -> some View {
        Button("Copy Links", systemImage: "link") { browser.copySidebarLinks(selection) }
            .disabled(!selection.contains { $0.url != nil || $0.loadError?.url != nil })
        if browser.canExportSpaceLinks, let archive = SpaceLinkArchive(selectedTabs: selection) {
            Button("Share \(selection.count) Items…", systemImage: "square.and.arrow.up") { CollectionFileShare.show(archive) }
        }
        Divider()
        iconAction(selection)
        muteAction(selection)
        Button("Open in Split View", systemImage: "rectangle.split.2x1") { browser.openSidebarSelectionInSplit(selection) }
            .disabled(browser.splitForSidebarSelection(selection) == nil)
        Button("Duplicate", systemImage: "plus.square.on.square") { browser.duplicateSidebarTabs(selection) }
        let space = browser.currentSpace
        let allToday = selection.allSatisfy { !$0.isPinned && $0.favoriteID == nil }
        if !space.isPrivate {
            moveMenu(selection, from: space)
            if browser.canCreateFolder(with: selection, in: space) {
                Button("New Folder with \(selection.count) Items…", systemImage: "folder.badge.plus") {
                    browser.beginFolder(with: selection)
                }
            }
            if selection.allSatisfy(\.isPinned) {
                if space.pinFolders.contains(where: { $0.feed == nil }) { movePinsMenu(selection, in: space) }
                Button("Remove Pins", systemImage: "pin.slash") {
                    withAnimation(Motion.snappy) { browser.setSidebarPins(selection, pinned: false) }
                }
            } else if allToday, browser.canCreateFolder(with: selection, in: space) {
                Button("Pin \(selection.count) Tabs", systemImage: "pin") {
                    withAnimation(Motion.snappy) { browser.setSidebarPins(selection, pinned: true) }
                }
                Button("Pin \(selection.count) Tabs as Rows", systemImage: "list.bullet") {
                    withAnimation(Motion.snappy) { browser.setSidebarPins(selection, pinned: true, asRows: true) }
                }
            }
            if allToday { archiveActions(selection) }
        }
        if allToday {
            Divider()
            Button("Close Tabs", systemImage: "xmark", role: .destructive) {
                withAnimation(Motion.snappy) { browser.closeTodayBatch(selection) }
            }
        }
    }

    @ViewBuilder private func iconAction(_ tabs: [BrowserTab]) -> some View {
        if let editIcon { Button("Change Icon…", systemImage: "face.smiling") { editIcon(tabs) } }
    }

    private func muteAction(_ tabs: [BrowserTab]) -> some View {
        let audioTargets = tabs.filter { browser.library.canChangeAudioMute(for: $0) }
        let unmute = !audioTargets.isEmpty && audioTargets.allSatisfy(\.isAudioMuted)
        return Button(unmute ? "Unmute" : "Mute", systemImage: unmute ? "speaker.wave.2" : "speaker.slash") {
            for target in audioTargets { browser.library.setAudioMuted(!unmute, for: target) }
        }
        .disabled(audioTargets.isEmpty)
    }

    private func moveMenu(_ moving: [BrowserTab], from source: Space) -> some View {
        Menu("Move to") {
            if !browser.isStandaloneWindow && browser.canCreateFolder(with: moving, in: source) {
                ForEach(source.pinFolders.filter { $0.feed == nil }) { folder in
                    Button(source.pinFolderName(folder), systemImage: "folder") {
                        browser.moveSelection(moving, toFolder: folder.id, in: source)
                    }
                }
            }
            if browser.isStandaloneWindow {
                ForEach(browser.regularSpaces) { destination in
                    Button {
                        browser.moveSidebarTabs(moving, to: destination)
                    } label: {
                        SpaceSymbolView(destination.symbol).menuLabel(destination.name)
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(!browser.canMoveSidebarRow(tab, to: destination))
                }
            } else { Picker("Space", selection: Binding(
                get: { source.id },
                set: { id in
                    guard id != source.id, let destination = browser.regularSpaces.first(where: { $0.id == id }) else { return }
                    withAnimation(Motion.spring) {
                        browser.moveSidebarTabs(moving, to: destination)
                    }
                }
            )) {
                ForEach(browser.regularSpaces) { destination in
                    SpaceSymbolView(destination.symbol).menuLabel(destination.name).tag(destination.id)
                        .disabled(destination.id != source.id && groupRow && !browser.canMoveSidebarRow(tab, to: destination))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            }
            Divider()
            Button("New Space…", systemImage: SpaceSymbolView.newSpaceIcon) { browser.presentSpaceCreation(moving: tab, movingTabs: moving) }
        }
    }

    private func movePinsMenu(_ selectedPins: [BrowserTab], in space: Space) -> some View {
        Menu("Move \(selectedPins.count) Pins to Folder") {
            ForEach(space.pinFolders.filter { $0.feed == nil }) { folder in
                Button(space.pinFolderName(folder), systemImage: "folder") {
                    browser.moveSelectedPins(selectedPins, into: folder.id)
                }
                .disabled(selectedPins.allSatisfy { $0.pinFolderID == folder.id })
            }
            if selectedPins.contains(where: { $0.pinFolderID != nil }) {
                Divider()
                Button("Remove from Folder", systemImage: "folder") {
                    browser.moveSelectedPins(selectedPins, into: nil)
                }
                .disabled(selectedPins.allSatisfy { $0.pinFolderID == nil })
            }
        }
    }

    @ViewBuilder private func archiveActions(_ tabs: [BrowserTab]) -> some View {
        archiveAction(tabs.count > 1 ? "Archive Tabs" : "Archive Tab", tabs: tabs, scope: .selected)
        archiveAction("Archive Other Tabs", tabs: tabs, scope: .others)
        archiveAction("Archive Tabs Below", tabs: tabs, scope: .below)
        archiveAction("Archive Tabs Above", tabs: tabs, scope: .above)
    }

    @ViewBuilder private var singleRowMenu: some View {
        let space = browser.space(containing: tab)
        let split = groupRow ? space.flatMap { browser.split(containing: tab.id, in: $0) } : nil
        let members = split.flatMap { browser.splitMembers(of: $0, in: browser.currentSpace) }
        if let split, let members {
            SplitRowMenuActions(tab: tab, split: split, members: members)
            Divider()
        } else if let link = browser.sidebarLink(tab) {
            Button("Copy Link") { browser.copyLinks([link]) }
                .keyboardShortcut(Shortcuts.shared.shortcut(.copyLink))
            PageShareMenu(urls: [link])
            Divider()
        }
        iconAction([tab])
        if let rename { Button("Rename…", action: rename) }
        if !groupRow {
            muteAction([tab])
            if tab.isPinned && !tab.isPrivate {
                Menu("Edit Pinned Page") {
                    Button("Replace Pinned URL with Current") {
                        guard let url = tab.url, tab.isPinned, browser.space(containing: tab) != nil else { return }
                        tab.pinnedHomeURL = url
                        browser.scheduleSave()
                    }
                    .disabled(tab.url == nil || tab.pinnedHomeURL == tab.url)
                    Button("Edit…") { browser.editingPinnedPage = tab }
                }
            } else if !tab.isPrivate, let url = tab.url, !browser.library.agents.isInAgentSpace(tab),
                      SiteStyles.host(of: url) != nil {
                customizePage
            }
        }
        Divider()
        if !groupRow, let url = tab.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            Button(tab === browser.currentTab ? "Add Split View" : "Open in Split View") {
                browser.openInSplit(tab)
            }
            .disabled(!browser.canOpenInSplit(tab))
        }
        Button("Duplicate") { browser.duplicateSidebarTabs(members ?? [tab]) }
        if !tab.isPrivate, let space {
            moveMenu(browser.sidebarMoveTargets(tab, groupRow: groupRow), from: space)
        }
        Menu("More") {
            if let split {
                Button("Add Existing Tab…") {
                    browser.select(tab)
                    browser.isSplitPickerPresented = true
                }
                .disabled(!split.canAddPane(beside: tab.id))
                Button("Open Split in New Window") { browser.openSplitInNewWindow(tab, split: split) }
                    .disabled(!browser.canShowSplit(split, in: browser.currentSpace))
            } else if tab === browser.currentTab, browser.activeSplit == nil, browser.canOpenInSplit(tab) {
                SplitPaneButton(tab: tab, axis: .sideBySide)
                SplitPaneButton(tab: tab, axis: .stacked)
            }
            if !groupRow, tab.isPinned, !tab.isPrivate, let url = tab.url,
               !browser.library.agents.isInAgentSpace(tab), SiteStyles.host(of: url) != nil {
                customizePage
            }
            additionalActions
        }
        if let split, let members, !tab.isPrivate, members.allSatisfy({ $0.favoriteID == nil }) {
            Divider()
            Button("Archive Item") { browser.library.archiveSplit(split, in: browser) }
                .disabled(members.contains { $0.url == nil })
        } else if tab.isPinned && !tab.isPrivate && !browser.isStandaloneWindow {
            Divider()
            Button("Remove Pin") {
                withAnimation(Motion.snappy) { browser.pinTabs(from: tab) }
            }
        } else if !groupRow, !tab.isPrivate, tab.favoriteID == nil {
            Divider()
            archiveActions([tab])
        }
    }

    private var customizePage: some View {
        Button("Customize Page…") {
            browser.select(tab)
            browser.editSiteStyle()
        }
    }

    @ViewBuilder private var additionalActions: some View {
        if !groupRow, let space = browser.space(containing: tab) {
            TodayGroupMenu(tab: tab, tabs: browser.listedToday(in: space), select: { browser.select($0) }, edit: { create in
                browser.groupEdit = TodayGroupEdit(space: space, tab: tab, createsGroup: create)
            }, save: {
                browser.scheduleSave()
                browser.library.tabMirroringDidChange(in: space, from: browser)
            })
        }
        if !groupRow, tab.awakeSiteHost != nil {
            Button(browser.settings.keepsAwake(tab) ? "Allow This Site to Sleep" : "Keep This Site Awake",
                   systemImage: "moon") {
                browser.settings.toggleKeepAwake(tab)
                browser.scheduleSave()
            }
        }
        if tab.isPinned, tab.pinFolderID == nil,
           (tab.pinAsRow == false || browser.space(containing: tab).map({ browser.split(containing: tab.id, in: $0) == nil }) == true) {
            Button(tab.pinAsRow == false ? "Show Pin as Row" : "Show Pin as Tile",
                   systemImage: tab.pinAsRow == false ? "list.bullet" : "square.grid.2x2") {
                tab.pinAsRow = tab.pinAsRow == false
                browser.library.scheduleSave()
            }
        }
        if tab.customTitle != nil {
            Button("Use Page Title", systemImage: "arrow.uturn.backward") {
                tab.customTitle = nil
                browser.library.scheduleSave()
                browser.library.tabMirroringDidChange(tab)
            }
        }
        if !tab.isPrivate && !browser.isStandaloneWindow {
            let pinTargets = browser.pinTargets(for: tab)
            let rowTargets = groupRow ? browser.sidebarMoveTargets(tab, groupRow: true) : pinTargets
            if tab.isPinned && groupRow {
                Button("Remove Pins") {
                    withAnimation(Motion.snappy) { browser.setSidebarPins(rowTargets, pinned: false) }
                }
            } else if !tab.isPinned {
                Button(rowTargets.count > 1 ? "Pin \(rowTargets.count) Tabs" : "Pin Tab", systemImage: "pin") {
                    withAnimation(Motion.snappy) {
                        if groupRow && rowTargets.count > 1 {
                            browser.setSidebarPins(rowTargets, pinned: true, asRows: true)
                        } else { browser.pinTabs(from: tab) }
                    }
                }
                Button(rowTargets.count > 1 ? "Pin \(rowTargets.count) Tabs as Rows" : "Pin Tab as Row", systemImage: "list.bullet") {
                    withAnimation(Motion.snappy) {
                        if pinTargets.count == 1, let space = browser.space(containing: tab),
                           let split = browser.split(containing: tab.id, in: space),
                           let group = browser.splitMembers(of: split, in: space),
                           group.allSatisfy({ member in !member.isPrivate && !member.isPinned && member.favoriteID == nil && space.today.contains(where: { $0.id == member.id }) }) {
                            for member in group {
                                if !member.isPinned { browser.library.move(member, before: nil, pinned: true, fallback: space) }
                                if member.isPinned { member.pinAsRow = true }
                            }
                            browser.library.scheduleSave()
                        } else {
                            if let space = browser.space(containing: tab),
                               browser.split(containing: tab.id, in: space) != nil {
                                _ = browser.detachSplit(containing: tab, in: space)
                            }
                            browser.pinTabs(from: tab)
                            for target in pinTargets where target.isPinned { target.pinAsRow = true }
                            browser.library.scheduleSave()
                        }
                    }
                }
            }
            if let space = browser.space(containing: tab) {
                MovePinMenu(tab: tab, space: space, save: browser.library.scheduleSave) { folderID in
                    guard groupRow else { space.setPinFolder(folderID, for: tab); return }
                    let siblings = space.pinned.filter { $0.pinFolderID == tab.pinFolderID }
                    let split = browser.sidebarSplitMembers(containing: tab, in: siblings, space: space)
                    let targets = split.contains(where: { $0.id == tab.id }) ? split : [tab]
                    for target in targets { space.setPinFolder(folderID, for: target) }
                }
            }
        }
        if groupRow, !browser.isStandaloneWindow, !tab.isPrivate, let split = browser.split(containing: tab.id, in: browser.currentSpace) {
            Button("Add Split to Favourites", systemImage: "star") { browser.favoriteSplit(split) }
                .disabled(browser.savedFavoriteSplit(split) == nil || browser.favorites.contains { $0.id == split.favoriteID })
        }
        if !groupRow, let url = tab.url {
            if tab.canReturnToPinnedPage {
                Button("Back to Pinned Page", systemImage: "arrow.uturn.backward") {
                    browser.returnToPinnedPage(tab)
                }
            }
            PreviewLinkButton(url: url, tab: tab)
            if browser.canManageFavorite(for: tab) {
                Button(browser.isFavorite(url) ? "Already a Favourite" : "Add to Favourites", systemImage: "star") {
                    withAnimation(Motion.snappy) { browser.addFavorite(from: tab) }
                }
                .disabled(browser.isFavorite(url))
            }
            if !tab.isPrivate, browser.space(containing: tab)?.isPrivate == false {
                Button("Add to New Tab Sites", systemImage: "plus.square") { browser.addPageToNewTabTiles(tab) }
            }
            if !tab.isPrivate, let host = url.host() {
                Menu("Site Information…", systemImage: "info.circle") {
                    Text(URLNormalizer.displayHost(url)).disabled(true)
                    if browser.settings.blockContent {
                        Toggle("Block Ads and Trackers", isOn: Binding(
                            get: { !browser.settings.blockingDisabled(for: host) },
                            set: { _ in browser.toggleBlocking(for: tab) }
                        ))
                    }
                    SitePermissionPicker("Camera", .camera, host: host, tab: tab)
                    SitePermissionPicker("Microphone", .microphone, host: host, tab: tab)
                }
            }
        }
        if !groupRow {
            let destinations = browser.moveDestinations(for: tab)
            if !destinations.isEmpty {
                Menu("Move to Window", systemImage: "macwindow") {
                    ForEach(destinations, id: \.id) { destination in
                        Button(destination.currentTab?.displayTitle ?? destination.currentSpace.name) {
                            browser.move(tab, toWindow: destination)
                        }
                    }
                }
            }
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { browser.openInNewWindow(tab) }
        }
        Divider()
        if !tab.isPinned && !groupRow && !browser.otherTodayTabs(than: tab).isEmpty {
            Button("Close Other Tabs") { withAnimation(Motion.spring) { browser.closeOtherTabs(than: tab) } }
        }
        Button(groupRow ? (tab.isPinned ? "Unload Split Tabs" : "Close Split Tabs") : (tab.isPinned ? "Unload Tab" : "Close Tab"), systemImage: "xmark", role: .destructive) {
            withAnimation(Motion.snappy) { if groupRow { browser.closeSidebarRow(tab) } else { browser.close(tab) } }
        }
    }

    @ViewBuilder private func archiveAction(_ title: String, tabs: [BrowserTab], scope: Browser.SidebarArchiveScope) -> some View {
        if !browser.sidebarArchiveTargets(tabs, scope: scope).isEmpty {
            Button(title) { withAnimation(Motion.spring) { browser.archiveSidebarTabs(tabs, scope: scope) } }
        }
    }
}

struct PinnedPageEditor: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    let tab: BrowserTab
    @State private var address: String

    init(tab: BrowserTab) {
        self.tab = tab
        _address = State(initialValue: (tab.pinnedHomeURL ?? tab.url)?.absoluteString ?? "")
    }

    private var validURL: URL? {
        guard let url = URLNormalizer.urlIfNavigable(address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 2048 else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Pinned Page").font(.headline)
            TextField("Address", text: $address).focused($focused)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(validURL == nil)
            }
        }
        .padding(24)
        .frame(width: 400)
        .onAppear { focused = true }
        .onSubmit(save)
    }

    private func save() {
        guard let url = validURL, tab.isPinned, browser.space(containing: tab) != nil else { return }
        tab.pinnedHomeURL = url
        browser.scheduleSave()
        dismiss()
    }
}

// MARK: - Command Palette and recent downloads

struct SidebarCommandButton: View {
    var tabBarEdge: Edge?
    var onPreviewVisibility: ((UUID, Bool) -> Void)?
    @AppStorage(Preferences.previewDownloadsKey) private var previewDownloads = true
    @Environment(Browser.self) private var browser
    @Environment(SidebarDragging.self) private var dragging: SidebarDragging?
    @State private var anchor = PopupAnchor()
    @State private var hovering = false
    @State private var preview: NSPopover?
    @State private var previewID = UUID()

    static func recent(_ downloads: [EngineDownload], isPrivate: Bool) -> [EngineDownload] {
        let visible = downloads.filter { $0.isPrivate == isPrivate }
        let active = visible.filter { $0.status == .running }
        // Keep a long-running download reachable after newer files have finished.
        let ids = Set((active + visible.filter { $0.status != .running }).prefix(5).map(\.id))
        return visible.filter { ids.contains($0.id) }
    }

    var body: some View {
        let downloads = browser.downloads
        let running = downloads.filter { $0.status == .running }
        let eligible = previewDownloads && !downloads.isEmpty && !browser.isShowingDownloads
            && dragging?.lift == nil && browser.horizontalTabDrag.source == nil && !browser.horizontalTabDrag.draggingFromPanel
            && browser.draftSpace == nil && !browser.isSpacePickerPresented
            && browser.sidebarSiteMenu == nil && browser.commandBar == nil
        Button {
            preview?.close()
            browser.showCommandBar(.commands)
        } label: {
            ZStack {
                if !running.isEmpty {
                    Circle().stroke(.quaternary, lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.04, running.map(\.progress).reduce(0, +) / Double(running.count)))
                        .stroke(.secondary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: "command")
                    .font(.system(size: running.isEmpty ? 14 : 11, weight: .medium))
            }
            .frame(width: 20, height: 20)
            .frame(width: tabBarEdge == nil ? 28 : 26, height: 26)
            .contentShape(.rect)
        }
        .accessibilityLabel("Command Palette")
        .accessibilityValue(running.isEmpty ? "" : "\(running.count) downloading")
        .buttonStyle(.plain)
        .foregroundStyle(hovering ? .primary : .secondary)
        .background {
            if hovering { Circle().fill(.primary.opacity(0.09)) }
        }
        .background(MacHoverArea(updateAnchor: { anchor.view = $0 }) { hovering = $0 })
        .chromeIconHint(eligible ? "" : "Command Palette", shortcut: Shortcuts.shared.display(.commands))
        .task(id: hovering && eligible) {
            guard hovering, eligible, NSEvent.pressedMouseButtons == 0 else { return }
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            guard let view = anchor.view, let window = view.window, window.isKeyWindow,
                  window.attachedSheet == nil, NSEvent.pressedMouseButtons == 0,
                  view.bounds.contains(view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)) else { return }
            guard preview == nil, let content = window.contentView else { return }
            let popover = NSPopover()
            // Keep clicks on the Command Palette button working while the preview is open.
            popover.behavior = .applicationDefined
            popover.animates = false
            let host = NSHostingController(rootView: RecentDownloads(
                browser: browser, dismiss: { [weak popover] in popover?.close() }))
            host.view.identifier = NSUserInterfaceItemIdentifier("Ark.RecentDownloads")
            popover.contentViewController = host
            popover.contentSize = host.view.fittingSize
            popover.show(relativeTo: view.convert(view.bounds, to: content), of: content,
                         preferredEdge: tabBarEdge == .top ? .minY : .maxY)
            preview = popover
        }
        .task(id: preview != nil) {
            guard let popover = preview else { return }
            onPreviewVisibility?(previewID, true)
            defer {
                popover.close()
                if preview === popover { preview = nil }
                onPreviewVisibility?(previewID, false)
            }
            // Moving across windows can skip hover events. Track only while open
            // and allow a short crossing between the button and the popover.
            var outside = 0
            while popover.isShown, let view = anchor.view, let window = view.window {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
                let point = NSEvent.mouseLocation
                let button = window.convertToScreen(view.convert(view.bounds, to: nil))
                let panel = popover.contentViewController?.view.window?.frame ?? button
                // Bridge the gap whether AppKit placed the preview above or below the button.
                let crossing = button.union(CGRect(x: button.minX, y: panel.minY,
                                                   width: button.width, height: panel.height))
                outside = crossing.contains(point) || panel.contains(point) ? 0 : outside + 1
                if outside >= 3 || !window.isVisible || !NSApp.isActive { return }
            }
        }
        .onChange(of: eligible) { if !eligible { preview?.close() } }
        .onChange(of: browser.selectedSpaceID) { preview?.close() }
        .onChange(of: tabBarEdge) { preview?.close() }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            preview?.close()
            hovering = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            preview?.close()
            hovering = false
        }
    }
}

private struct RecentDownloads: View {
    let browser: Browser
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                let count = browser.downloads.filter { $0.status == .running }.count
                Text(count > 1 ? "Downloading \(count) files" : "Recent Downloads").font(.headline)
                Spacer()
                Button("Show All") {
                    dismiss()
                    browser.openDownloads()
                }.buttonStyle(.link).chromeHint("Show All Downloads")
            }
            Divider()
            ForEach(SidebarCommandButton.recent(browser.library.downloads, isPrivate: browser.showingPrivateContent)) { item in
                DownloadRow(item: item)
                    .contextMenu {
                        if item.isActive || item.canResume {
                            Button("Cancel Download", systemImage: "xmark", action: item.cancel)
                        }
                    }
            }
        }
        .frame(width: 280)
        .padding(12)
        .onExitCommand(perform: dismiss)
    }
}

private struct DragsAsCopy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Marker() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            (view as? NSTableView)?.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        }
    }
}

/// Downloads, as a panel tool beside the page: newest first, full height, with Finder actions.
struct DownloadsPanel: View {
    @Environment(Browser.self) private var browser
    @State private var selection: UUID?
    @State private var preview: URL?

    @State private var query = ""
    @State private var fileKind: DownloadKind?


    var body: some View {
        let downloads = browser.downloads
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = downloads.filter {
            (fileKind == nil || fileKind == $0.kind) && (term.isEmpty || $0.filename.localizedCaseInsensitiveContains(term)
                || $0.sourceURL?.host()?.localizedCaseInsensitiveContains(term) == true)
        }
        VStack(spacing: 0) {
            if !downloads.isEmpty {
                HStack {
                    TextField("Search Downloads…", text: $query).textFieldStyle(.roundedBorder)
                    Menu {
                        Picker("File type", selection: $fileKind) {
                            Text("All files").tag(nil as DownloadKind?)
                            ForEach(DownloadKind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                        }
                    } label: {
                        Label("Filter", systemImage: fileKind == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .fixedSize()
                    .accessibilityLabel("Filter Downloads")
                    .accessibilityValue(fileKind?.rawValue ?? "All files")
                }
                .padding(8)
            }
            if downloads.isEmpty {
                PanelEmptyState(title: "No Downloads", symbol: "arrow.down.circle",
                                message: "Files you download in Ark appear here, newest first.") {
                    Button("Open Downloads Folder", action: openFolder)
                }
            } else if visible.isEmpty {
                ContentUnavailableView("No Matching Downloads", systemImage: "magnifyingglass")
            } else {
                let today = Date.now
                let groups = Dictionary(grouping: visible) { LibraryListPeriod($0.startedAt, today: today) }
                List(selection: $selection) {
                    ForEach(groups.keys.sorted(), id: \.self) { period in
                        Section(period.title) {
                            ForEach(groups[period] ?? []) { item in
                                DownloadRow(item: item).tag(item.id)
                                    .itemProvider {
                                        guard let file = item.availableFile else { return nil }
                                        return NSItemProvider(object: file as NSURL)
                                    }
                                    .background(DragsAsCopy())
                                    .libraryPanelRow()
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onKeyPress(.space) {
                    guard let url = visible.first(where: { $0.id == selection })?.availableFile else { return .ignored }
                    preview = url
                    return .handled
                }
                .onDeleteCommand { if visible.contains(where: { $0.id == selection }) { remove(selection) } }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first, let item = visible.first(where: { $0.id == id }) { menu(for: item) }
                } primaryAction: { ids in
                    if let id = ids.first, let item = visible.first(where: { $0.id == id }) { open(item) }
                }
            }
            if !downloads.isEmpty {
                Divider().opacity(0.5)
                HStack {
                    Button("Open Downloads Folder", systemImage: "folder", action: openFolder)
                    Spacer()
                    Button(term.isEmpty && fileKind == nil ? "Clear" : "Clear Matches") {
                        let finished = Set(visible.filter { !$0.isActive }.map(\.id))
                        browser.library.downloads.removeAll { finished.contains($0.id) }
                    }
                        .disabled(!visible.contains { !$0.isActive })
                        .chromeHint("Clear the list and discard stopped transfers. Completed files stay.")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .padding(.horizontal, 12)
                .frame(height: 36)
            }
        }
        .quickLookPreview($preview)
    }

    private func openFolder() {
        NSWorkspace.shared.open(browser.library.engine.downloadsDirectory)
    }

    @ViewBuilder private func menu(for item: EngineDownload) -> some View {
        if item.canStop {
            Button("Stop Download", systemImage: "xmark.circle", action: item.stop)
        }
        if item.canResume {
            Button("Resume Download", systemImage: "arrow.clockwise", action: item.resume)
        }
        if item.isActive || item.canResume {
            Button("Cancel Download", systemImage: "xmark", action: item.cancel)
        } else if item.canRetry {
            Button("Retry Download", systemImage: "arrow.clockwise", action: item.retry)
        } else if item.status == .finished {
            Button("Open", systemImage: "arrow.up.forward.app") { open(item) }.disabled(item.availableFile == nil)
            Button("Quick Look", systemImage: "eye") { preview = item.availableFile }
                .disabled(item.availableFile == nil)
            Button("Show in Finder", systemImage: "folder") {
                if let url = item.availableFile { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .disabled(item.availableFile == nil)
        }
        if let source = item.sourceURL {
            Button("Copy Download Address", systemImage: "link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(source.absoluteString, forType: .string)
            }
        }
        if !item.isActive {
            Divider()
            Button("Remove from List", systemImage: "minus.circle") { remove(item.id) }
        }
    }

    private func open(_ item: EngineDownload) {
        if let url = item.availableFile { NSWorkspace.shared.open(url) }
    }

    private func remove(_ id: UUID?) {
        guard let id else { return }
        browser.library.downloads.removeAll { $0.id == id && !$0.isActive }
    }
}

private enum DownloadKind: String, CaseIterable {
    case image = "Images", video = "Videos", audio = "Audio", document = "Documents"
    case archive = "Archives", diskImage = "Disk images", other = "Other"
}

private extension EngineDownload {
    var kind: DownloadKind {
        let ext = (filename as NSString).pathExtension
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .diskImage) { return .diskImage }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .text) || type.conforms(to: .compositeContent) { return .document }
        return .other
    }

    var availableFile: URL? {
        guard status == .finished, let url = fileURL, url.isFileURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
}

private struct DownloadRow: View {
    let item: EngineDownload
    @State private var hovered = false
    @FocusState private var actionFocused: Bool

    var body: some View {
        if let url = item.availableFile {
            row(file: url)
        } else {
            row(file: nil)
        }
    }

    private func row(file: URL?) -> some View {
        HStack(spacing: 10) {
            if item.status == .running {
                ZStack {
                    Circle().stroke(.secondary.opacity(0.25), lineWidth: 2)
                    Circle().trim(from: 0, to: min(1, max(0, item.progress)))
                        .stroke(Color.accentColor, lineWidth: 2).rotationEffect(.degrees(-90))
                    Image(systemName: "arrow.down").font(.caption)
                }
                .frame(width: 24, height: 24)
            } else {
                Image(nsImage: item.fileURL.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .data))
                    .resizable().frame(width: 24, height: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.filename).lineLimit(1).truncationMode(.middle).foregroundStyle(.primary)
                switch item.status {
                case .running: Text(transferDetail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                case .finished: Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                case .stopping: Text("Stopping…").font(.caption).foregroundStyle(.secondary)
                case .stopped:
                    Text(item.canResume ? "\(transferDetail) — stopped" : "Stopped · Restart required")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                case .failed(let why):
                    Text("Stopped · \(why)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .help(why)
                }
            }
            Spacer(minLength: 0)
            if item.status == .running {
                let title = item.canStop ? "Stop Download" : "Cancel Download"
                Button {
                    if item.canStop { item.stop() } else { item.cancel() }
                } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24) }
                .buttonStyle(.plain).foregroundStyle(.secondary).chromeIconHint(title)
                .accessibilityLabel(Text(title))
            } else if item.canResume || item.canRetry {
                let title = item.canResume ? "Resume Download" : "Retry Download"
                Button {
                    if item.canResume { item.resume() } else { item.retry() }
                } label: { Image(systemName: "arrow.clockwise.circle").frame(width: 24, height: 24) }
                .buttonStyle(.plain).chromeIconHint(title).accessibilityLabel(Text(title))
            } else if file != nil {
                Button {
                    if let url = item.availableFile { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                } label: { Image(systemName: "magnifyingglass.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).chromeIconHint("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                    .focused($actionFocused)
                    .opacity(hovered || actionFocused ? 1 : 0)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private var transferDetail: String {
        let received = ByteCountFormatter.string(fromByteCount: item.bytesReceived, countStyle: .file)
        guard item.totalBytes > 0 else { return received }
        let total = ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)
        return "\(received) of \(total)"
    }

    private var detail: String {
        let ext = (item.filename as NSString).pathExtension
        let type = UTType(filenameExtension: ext)?.localizedDescription ?? "Download"
        guard let host = item.sourceURL?.host() else { return type }
        return "\(type) from \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)"
    }
}
