import SwiftUI
#if os(macOS)
import AppKit
import Suggest
#endif

public extension EnvironmentValues {
    @Entry var sidebarDropColor: Color = .accentColor
}

#if os(macOS)

public extension EnvironmentValues {
    @Entry var sidebarFolderIconColor: Color = .primary
    @Entry var folderPreviewTabIcon: (BrowserTab) -> AnyView = { _ in AnyView(Image(systemName: "globe")) }
    @Entry var isSidebarDragPreview = false
    @Entry var sidebarPreviewEdge: Edge = .trailing
}

/// The sidebar hover tint, shared by rows and their drag previews.
public struct SidebarDragRowBackground: View {
    @Environment(\.sidebarDropColor) private var dropColor
    public static let hoverFill = Color.primary.opacity(0.06)
    private let cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 10) { self.cornerRadius = cornerRadius }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(dropColor.opacity(0.14))
    }
}

public extension NSPasteboard {
    var singleWebURL: URL? {
        guard let items = pasteboardItems, items.count == 1,
              let raw = items.first?.string(forType: .URL) ?? items.first?.string(forType: .string) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URLNormalizer.urlIfNavigable(text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false else { return nil }
        return url
    }
}
#endif

#if os(macOS)
public struct SidebarInsertionLine: View {
    @Environment(\.sidebarDropColor) private var dropColor
    public init() {}

    public var body: some View {
        Capsule()
            .fill(dropColor)
            .frame(height: 2)
            .padding(.horizontal, 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The hollow leading mark shows the hierarchy level of a folder insertion.
private struct FolderInsertionLine: View {
    @Environment(\.sidebarDropColor) private var dropColor
    var body: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(lineWidth: 2).frame(width: 8, height: 8)
            Rectangle().frame(height: 2)
        }
        .foregroundStyle(dropColor)
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension EnvironmentValues {
    @Entry var folderReceivingDrop = false
}

private struct FolderDropHighlight: View {
    @Environment(\.sidebarDropColor) private var color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        shape.fill(color.opacity(0.23))
            .overlay { shape.strokeBorder(color.opacity(0.8), lineWidth: 1) }
    }
}

private struct FolderDropFeedback: ViewModifier {
    let space: Space
    let tabTargeted: Bool
    let folder: PinFolder
    let height: CGFloat
    let targeted: Bool
    @State private var placement: PinFolder.DropPlacement?
    @State private var sourceFolderID: UUID?

    private var receivingDrop: Bool {
        if tabTargeted { return true }
        guard targeted, placement == .inside, let sourceFolderID else { return false }
        return space.canMovePinFolder(sourceFolderID, into: folder.id)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .environment(\.folderReceivingDrop, receivingDrop)
                .onDropSessionUpdated { session in
                    guard let value = NSPasteboard(name: .drag).string(forType: .string),
                          let source = PinFolderDragItem.folderID(value) else {
                        sourceFolderID = nil
                        placement = nil
                        return
                    }
                    sourceFolderID = source
                    placement = folder.dropPlacement(at: session.location.y / max(1, height))
                }
                .background {
                    if targeted && (receivingDrop || placement == nil) {
                        FolderDropHighlight()
                    }
                }
                .overlay(alignment: placement == .before ? .top : .bottom) {
                    if targeted, let placement, placement != .inside {
                        FolderInsertionLine().offset(y: placement == .before ? -4 : 4)
                    }
                }
        } else {
            content.background { if targeted { FolderDropHighlight() } }
        }
    }
}

/// A tipped-forward cover distinguishes a drop into the folder from a reorder.
private struct OpenDropFolderIcon: View {
    var fill: Color? = nil
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 20, y: size.height / 16)
            var back = Path()
            back.move(to: CGPoint(x: 3.7, y: 14))
            back.addLine(to: CGPoint(x: 0.8, y: 2))
            back.addQuadCurve(to: CGPoint(x: 2, y: 1), control: CGPoint(x: 0.6, y: 1))
            back.addLine(to: CGPoint(x: 6, y: 1))
            back.addLine(to: CGPoint(x: 8.2, y: 3))
            back.addLine(to: CGPoint(x: 14, y: 3))
            back.addLine(to: CGPoint(x: 15, y: 5))
            if let fill { context.fill(back, with: .color(fill.opacity(0.65))) }
            context.stroke(back, with: .foreground, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))

            var cover = Path()
            cover.move(to: CGPoint(x: 4, y: 14.4))
            cover.addLine(to: CGPoint(x: 7, y: 5))
            cover.addLine(to: CGPoint(x: 19, y: 5))
            cover.addLine(to: CGPoint(x: 16.1, y: 14.4))
            cover.closeSubpath()
            if let fill { context.fill(cover, with: .color(fill)) }
            context.stroke(cover, with: .foreground, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(width: 16, height: 13)
        .accessibilityHidden(true)
    }
}
#endif

public struct PinFolderIcon: View {
    let folder: PinFolder

    private let showsRevealedTab: Bool
    public init(folder: PinFolder, showsRevealedTab: Bool = false) {
        self.folder = folder
        self.showsRevealedTab = showsRevealedTab
    }
    #if os(macOS)
    @Environment(\.sidebarFolderIconColor) private var expandedColor
    private var iconColor: Color { folder.isCollapsed ? .primary : expandedColor }
    @Environment(\.folderReceivingDrop) private var receivingDrop
    #endif

    public var body: some View {
        #if os(macOS)
        if receivingDrop { OpenDropFolderIcon().foregroundStyle(iconColor) } else { glyph.foregroundStyle(iconColor) }
        #else
        glyph
        #endif
    }

    @ViewBuilder private var glyph: some View {
        if let icon = folder.icon.flatMap(Space.normalizedPinFolderIcon) {
            if icon.hasPrefix("symbol:") {
                Image(systemName: String(icon.dropFirst(7)))
            } else {
                Text(icon)
            }
        } else {
            #if os(macOS)
            if folder.feed != nil {
                Image(systemName: "dot.radiowaves.left.and.right")
            } else if !folder.isCollapsed {
                OpenDropFolderIcon(fill: iconColor.opacity(0.65))
            } else {
                ZStack {
                    Image(systemName: "folder.fill").foregroundStyle(iconColor.opacity(0.65))
                    Image(systemName: "folder")
                    if showsRevealedTab {
                        Image(systemName: "ellipsis").font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.background).offset(y: 1)
                    }
                }
            }
            #else
            Image(systemName: folder.feed != nil ? "dot.radiowaves.left.and.right" : folder.isCollapsed ? "folder" : "folder.fill")
            #endif
        }
    }
}

public enum PinFolderDragItem {
    public static func pin(_ id: UUID) -> String { "pin:\(id.uuidString)" }
    public static func folder(_ id: UUID) -> String { "folder:\(id.uuidString)" }

    public static func pinID(_ value: String) -> UUID? {
        guard value.hasPrefix("pin:") else { return nil }
        return UUID(uuidString: String(value.dropFirst(4)))
    }

    public static func folderID(_ value: String) -> UUID? {
        guard value.hasPrefix("folder:") else { return nil }
        return UUID(uuidString: String(value.dropFirst(7)))
    }

    @MainActor
    public static func moveToRoot(_ value: String, in space: Space, moveToday: ((UUID) -> Bool)? = nil) -> Bool {
        if let folder = folderID(value) { return space.movePinFolder(folder, into: nil) }
        if let pin = pinID(value) { return space.movePinnedTab(pin, into: nil) }
        guard let tab = UUID(uuidString: value) else { return false }
        return moveToday?(tab) ?? false
    }
}

public enum PinFolderPreview {
    public static let enabledKey = "ark.pins.folderPreview"
}

public enum PinFolderSidebarRow: Identifiable {
    /// Keep layout and scroll identity stable without formatting every UUID on Space changes.
    public enum LayoutID: Hashable, Sendable {
        case tab(UUID), folder(UUID), article(UUID, URL), gap
    }

    public var layoutID: LayoutID {
        switch self {
        case .folder(let folder, _): .folder(folder.id)
        case .tab(let tab, _, _): .tab(tab.id)
        case .article(let folderID, let article, _): .article(folderID, article.id)
        }
    }

    case folder(PinFolder, depth: Int)
    case tab(BrowserTab, depth: Int, paneCount: Int)
    case article(UUID, LiveFolderFeed.Article, depth: Int)

    public var id: String {
        switch self {
        case .folder(let folder, _): "folder-\(folder.id)"
        case .tab(let tab, _, _): "tab-\(tab.id)"
        case .article(let folderID, let article, _): "article-\(folderID)-\(article.id)"
        }
    }
}

public extension Space {
    func hasRevealedPin(in folder: PinFolder, remembered: [UUID: Set<UUID>]) -> Bool {
        guard folder.isCollapsed, let ids = remembered[folder.id], !ids.isEmpty else { return false }
        return pinnedTabs(inFolder: folder.id).contains { ids.contains($0.id) }
    }

    func sidebarFolderRows(includeArticles: Bool, revealedTabs: [UUID: Set<UUID>] = [:], splitGroups: ([BrowserTab]) -> [[BrowserTab]]) -> [PinFolderSidebarRow] {
        guard !pinFolders.isEmpty else { return [] }
        let children = Dictionary(grouping: pinFolders, by: \.parentID)
        let pins = Dictionary(grouping: pinned, by: \.pinFolderID)
        var result: [PinFolderSidebarRow] = []
        func appendPinRows(_ tabs: [BrowserTab], depth: Int, showing returned: Set<UUID>? = nil) {
            guard !tabs.isEmpty else { return }
            let groups = splitGroups(tabs)
            var groupIndex: [UUID: Int] = [:]
            for (index, members) in groups.enumerated() {
                for member in members { groupIndex[member.id] = index }
            }
            var shown = Set<Int>()
            for tab in tabs {
                let group = groupIndex[tab.id]
                if let group, !shown.insert(group).inserted { continue }
                let members = group.map { groups[$0] } ?? [tab]
                if let returned, !members.contains(where: { returned.contains($0.id) }) { continue }
                result.append(.tab(tab, depth: depth, paneCount: members.count))
            }
        }
        func addChildren(of parent: UUID?, depth: Int) {
            for folder in children[parent] ?? [] {
                result.append(.folder(folder, depth: depth))
                if folder.isCollapsed {
                    if let returned = revealedTabs[folder.id], !returned.isEmpty {
                        appendPinRows(pinnedTabs(inFolder: folder.id), depth: depth + 1, showing: returned)
                    }
                } else {
                    addChildren(of: folder.id, depth: depth + 1)
                    appendPinRows(pins[folder.id] ?? [], depth: depth + 1)
                    if includeArticles, folder.feed != nil {
                        for article in folder.visibleArticles { result.append(.article(folder.id, article, depth: depth + 1)) }
                    }
                }
            }
        }
        addChildren(of: nil, depth: 0)
        return result
    }
}

/// SwiftUI evaluates a menu's builder when constructing its parent. Keep
/// expensive archive and destination lookups in the menu's own view body.
public struct DeferredMenuContent<Content: View>: View {
    private let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View { content() }
}

public struct PinFolderList<TabRow: View>: View {
    @Environment(\.sidebarDropColor) private var dropColor
    private let indent: CGFloat = 12
    private let space: Space
    private let save: () -> Void
    private let dropTarget: UUID?
    @Binding private var revealedTabs: [UUID: Set<UUID>]
    private let folderLayout: ((UUID, CGRect?) -> Void)?
    private let coordinateSpace: String?
    private let openArticle: ((URL) -> Void)?
    private let openAllFolderTabs: ((PinFolder) -> Void)?
    private let selectFolderTab: ((BrowserTab) -> Void)?
    private let refreshGitHub: ((UUID) async throws -> Void)?
    private let moveTodayTab: ((UUID, UUID?, UUID?, Bool) -> Bool)?
    private let didCopyFolderPins: (([UUID: UUID]) -> Void)?
    private let folderSplitGroups: (([BrowserTab]) -> [[BrowserTab]])?
    private let folderSplitMembers: (([BrowserTab]) -> [BrowserTab])?
    private let moveFolderDestinations: [Space]
    private let moveFolderToSpace: ((UUID, UUID) -> Void)?
    private let moveFolderToNewSpace: ((UUID) -> Void)?
    private let turnFolderIntoSpace: ((PinFolder) -> Void)?
    private let deleteFolder: ((UUID) -> Void)?
    @State private var folderToDelete: PinFolder?
    private let rootFeedRequest: Binding<Bool>?
    @State private var linkCollection: CollectionSnapshot?
    private let shareHostedFolder: ((UUID, SpaceLinkArchive) -> Void)?
    private let allowsCollectionSharing: Bool
    private let tabRow: (BrowserTab, Int) -> TabRow
    @State private var parentID: UUID?
    @State private var renameID: UUID?
    @State private var folderName = ""
    @State private var editing = false
    @State private var iconFolderID: UUID?
    @State private var folderIcon = ""
    @State private var editingIcon = false
    @State private var addingFeed = false
    @State private var loadingFeed = false
    @State private var feedAddress = ""
    @State private var feedError: String?
    #if os(macOS)
    @State private var gutterTarget: (row: UUID, ancestor: UUID, level: Int)?
    #endif
    @State private var folderDropTarget: UUID?
    @State private var pinDropTarget: UUID?
    @State private var folderRowSizes: [UUID: CGSize] = [:]
    @State private var pinRowHeights: [UUID: CGFloat] = [:]
    #if os(macOS)
    @Environment(\.sidebarPreviewEdge) private var previewEdge
    @State private var creatingInline = false
    @State private var inlineRenameID: UUID?
    @AppStorage(PinFolderPreview.enabledKey) private var hoverPreviewsEnabled = true
    @State private var searchFolderID: UUID?
    @State private var hoverPreviewID: UUID?
    @State private var hoveredPreviewID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredFolderID: UUID?
    #endif

    public init(
        space: Space, save: @escaping () -> Void,
        dropTarget: UUID? = nil, coordinateSpace: String? = nil,
        revealedTabs: Binding<[UUID: Set<UUID>]> = .constant([:]),
        folderLayout: ((UUID, CGRect?) -> Void)? = nil,
        openArticle: ((URL) -> Void)? = nil,
        openAllFolderTabs: ((PinFolder) -> Void)? = nil,
        selectFolderTab: ((BrowserTab) -> Void)? = nil,
        refreshGitHub: ((UUID) async throws -> Void)? = nil,
        moveTodayTab: ((UUID, UUID?, UUID?, Bool) -> Bool)? = nil,
        folderSplitMembers: (([BrowserTab]) -> [BrowserTab])? = nil,
        folderSplitGroups: (([BrowserTab]) -> [[BrowserTab]])? = nil,
        didCopyFolderPins: (([UUID: UUID]) -> Void)? = nil,
        moveFolderDestinations: [Space] = [],
        moveFolderToSpace: ((UUID, UUID) -> Void)? = nil,
        moveFolderToNewSpace: ((UUID) -> Void)? = nil,
        turnFolderIntoSpace: ((PinFolder) -> Void)? = nil,
        deleteFolder: ((UUID) -> Void)? = nil,
        allowsCollectionSharing: Bool = true,
        shareHostedFolder: ((UUID, SpaceLinkArchive) -> Void)? = nil,
        rootFeedRequest: Binding<Bool>? = nil,
        @ViewBuilder tabRow: @escaping (BrowserTab, Int) -> TabRow
    ) {
        self.deleteFolder = deleteFolder
        self.space = space
        self.save = save
        self.dropTarget = dropTarget
        self.coordinateSpace = coordinateSpace
        self._revealedTabs = revealedTabs
        self.folderLayout = folderLayout
        self.openArticle = openArticle
        self.openAllFolderTabs = openAllFolderTabs
        self.selectFolderTab = selectFolderTab
        self.refreshGitHub = refreshGitHub
        self.moveTodayTab = moveTodayTab
        self.didCopyFolderPins = didCopyFolderPins
        self.folderSplitGroups = folderSplitGroups
        self.folderSplitMembers = folderSplitMembers
        self.moveFolderDestinations = moveFolderDestinations
        self.moveFolderToSpace = moveFolderToSpace
        self.moveFolderToNewSpace = moveFolderToNewSpace
        self.turnFolderIntoSpace = turnFolderIntoSpace
        self.shareHostedFolder = shareHostedFolder
        self.allowsCollectionSharing = allowsCollectionSharing
        self.rootFeedRequest = rootFeedRequest
        self.tabRow = tabRow
    }

    private var rows: [PinFolderSidebarRow] {
        space.sidebarFolderRows(includeArticles: openArticle != nil, revealedTabs: revealedTabs) { pins in
            folderSplitGroups?(pins) ?? [folderSplitMembers?(pins) ?? space.splitMembers(in: pins) ?? []]
        }
    }

    @ViewBuilder private func folderStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
        if coordinateSpace != nil {
            LazyVStack(alignment: .leading, spacing: 0, content: content)
        } else {
            VStack(alignment: .leading, spacing: 0, content: content)
        }
        #else
        VStack(alignment: .leading, spacing: 0, content: content)
        #endif
    }

    public var body: some View {
        if !space.isPrivate {
            folderStack {
                #if os(macOS)
                if creatingInline && parentID == nil { newFolderRow }
                #endif
                ForEach(rows, id: \.layoutID) { row in
                    #if os(macOS)
                    // One child per identifier lets the lazy stack skip offscreen
                    // rows when jumping to a pin, including inline folder editors.
                    VStack(alignment: .leading, spacing: 0) { folderEntry(row) }
                    #else
                    folderEntry(row)
                    #endif
                }
                if rootFeedRequest == nil { creationRows }
            }
            .background {
                // The Mac sidebar already presents its own sheet for shared folders.
                if shareHostedFolder == nil && allowsCollectionSharing {
                    Color.clear.allowsHitTesting(false)
                        .sheet(item: $linkCollection) { CollectionLinkSheet($0) }
                }
            }
            .onChange(of: rootFeedRequest?.wrappedValue, initial: true) { _, requested in
                guard requested == true else { return }
                rootFeedRequest?.wrappedValue = false
                if !loadingFeed { editFeed() }
            }
            .alert("Delete “\(folderToDelete?.name ?? "")” folder?", isPresented: Binding(
                get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }
            ), presenting: folderToDelete) { folder in
                Button("Cancel", role: .cancel) {}
                Button("Delete Folder", role: .destructive) { deleteFolder?(folder.id) }
            } message: { _ in
                Text("This folder, its pinned tabs and nested folders will move to Trash on this Mac for 30 days.")
            }
            .alert(renameID == nil ? "New Pin Folder" : "Rename Pin Folder", isPresented: $editing) {
                TextField("Folder Name", text: $folderName)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let renameID {
                        space.renamePinFolder(renameID, to: folderName)
                    } else {
                        space.addPinFolder(named: folderName, inside: parentID)
                    }
                    save()
                }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            #if !os(macOS)
            .alert("Change Folder Icon", isPresented: $editingIcon) {
                TextField("Emoji", text: $folderIcon)
                Button("Cancel", role: .cancel) { iconFolderID = nil }
                Button("Save") {
                    if let iconFolderID { space.setPinFolderIcon(iconFolderID, to: folderIcon); save() }
                    iconFolderID = nil
                }
            } message: {
                Text("Enter an emoji, or leave it empty to use the folder icon.")
            }
            #endif
            .alert("New Live Folder", isPresented: $addingFeed) {
                TextField("Feed or Website Address", text: $feedAddress)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                Button("Cancel", role: .cancel) {}
                Button("Add") { addFeed() }
                    .disabled(feedAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("Enter an RSS or Atom feed address, or a website that links to one.")
            }
            .alert("Live Folder", isPresented: Binding(
                get: { feedError != nil },
                set: { if !$0 { feedError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(feedError ?? "")
            }
            .task(id: space.id) {
                guard openArticle != nil else { return }
                let refreshInterval: TimeInterval = 900
                while !Task.isCancelled {
                    for folder in space.pinFolders where folder.feed != nil && folder.feed?.isGitHubPullRequests != true {
                        guard !Task.isCancelled else { return }
                        if (try? await space.refreshLiveFolder(folder.id, minimumAge: refreshInterval, allowActivation: false)) == true { save() }
                    }
                    try? await Task.sleep(for: .seconds(refreshInterval))
                }
            }
        }
    }

    @ViewBuilder private func folderEntry(_ row: PinFolderSidebarRow) -> some View {
        switch row {
        case .folder(let folder, let depth):
            // The heading sets the row height. Drop lanes fill its indentation
            // without taking any of the sidebar's spare vertical space.
            measuredFolderRow(folder)
                .padding(.leading, CGFloat(depth) * indent)
                .overlay(alignment: .leading) {
                    if depth > 0 { outdentGutter(for: folder) }
                }
            #if os(macOS)
            .overlay(alignment: .bottom) {
                if let gutterTarget, gutterTarget.row == folder.id {
                    FolderInsertionLine()
                        .padding(.leading, CGFloat(gutterTarget.level) * indent)
                        .offset(y: 4)
                }
            }
            #endif
            #if os(macOS)
            if creatingInline && parentID == folder.id {
                newFolderRow.padding(.leading, CGFloat(depth + 1) * indent)
            }
            #endif
        case .tab(let tab, let depth, let paneCount):
            pinnedTabRow(tab, depth: depth, paneCount: paneCount).padding(.vertical, 1)
                .id("reveal-\(tab.id)")
        case .article(_, let article, let depth):
            Button { openArticle?(article.url) } label: {
                Label(article.title, systemImage: "doc.text")
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.callout)
            .padding(.leading, CGFloat(depth) * indent)
        }
    }

    @ViewBuilder private func pinnedTabRow(_ tab: BrowserTab, depth: Int, paneCount: Int) -> some View {
        let isDropTarget = pinDropTarget == tab.id
        let row = tabRow(tab, paneCount)
            .padding(.leading, CGFloat(depth) * indent)
            .background {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 8).fill(dropColor.opacity(0.18))
                }
            }
        row
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pinRowHeights[tab.id] = $0 }
            #if !os(macOS)
            .draggable(PinFolderDragItem.pin(tab.id)) { tabRow(tab, paneCount) }
            #endif
            .dropDestination(for: String.self) { items, location in
                guard let value = items.first else { return false }
                if let folderID = PinFolderDragItem.folderID(value) {
                    guard space.movePinFolder(folderID, into: tab.pinFolderID) else { return false }
                } else if let pinID = PinFolderDragItem.pinID(value) {
                    guard space.movePinnedTab(pinID, into: tab.pinFolderID, relativeTo: tab.id,
                                              after: location.y >= (pinRowHeights[tab.id] ?? 44) / 2) else { return false }
                } else if let todayID = UUID(uuidString: value),
                          moveTodayTab?(todayID, tab.pinFolderID, tab.id,
                                        location.y >= (pinRowHeights[tab.id] ?? 44) / 2) == true {
                    // The dragged Today tab was inserted beside this pin.
                } else {
                    return false
                }
                save()
                return true
            } isTargeted: { targeted in
                if targeted { pinDropTarget = tab.id }
                else if pinDropTarget == tab.id { pinDropTarget = nil }
            }
    }

    /// Each indentation step is a drop lane beside the corresponding ancestor.
    /// Keep the heading's own frame separate for tab and split drop hit testing.
    private func outdentGutter(for folder: PinFolder) -> some View {
        var ancestors: [PinFolder] = []
        var parentID = folder.parentID
        while let id = parentID, let parent = space.pinFolders.first(where: { $0.id == id }),
              !ancestors.contains(where: { $0.id == id }) {
            ancestors.append(parent)
            parentID = parent.parentID
        }
        return HStack(spacing: 0) {
            ForEach(ancestors.reversed()) { ancestor in
                Color.clear.frame(width: indent)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self, action: { items, _ in
                        guard let value = items.first, let id = PinFolderDragItem.folderID(value),
                              space.movePinFolder(id, relativeTo: ancestor.id, verticalFraction: 1) else { return false }
                        save()
                        return true
                    }, isTargeted: { targeted in
                        #if os(macOS)
                        if targeted, let value = NSPasteboard(name: .drag).string(forType: .string),
                           PinFolderDragItem.folderID(value) != nil, let index = ancestors.firstIndex(of: ancestor) {
                            gutterTarget = (folder.id, ancestor.id, ancestors.count - index - 1)
                        } else if gutterTarget?.row == folder.id && gutterTarget?.ancestor == ancestor.id {
                            gutterTarget = nil
                        }
                        #endif
                    })
            }
        }
    }

    @ViewBuilder private func measuredFolderRow(_ folder: PinFolder) -> some View {
        if let coordinateSpace, let folderLayout {
            folderRow(folder)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(coordinateSpace)) } action: {
                    folderLayout(folder.id, $0)
                }
                .onDisappear { folderLayout(folder.id, nil) }
        } else {
            folderRow(folder)
        }
    }

    @ViewBuilder private func folderRow(_ folder: PinFolder) -> some View {
        #if os(macOS)
        if inlineRenameID == folder.id {
            folderLabel(folder) {
                SidebarNameField("Folder Name", name: folder.name) { newName in
                    guard inlineRenameID == folder.id else { return }
                    inlineRenameID = nil
                    if let newName, !newName.isEmpty, newName != folder.name {
                        space.renamePinFolder(folder.id, to: newName)
                        save()
                    }
                }
            }
        } else {
            folderButton(folder)
        }
        #else
        folderButton(folder)
        #endif
    }

    private func folderLabel<Title: View>(_ folder: PinFolder, @ViewBuilder title: () -> Title) -> some View {
        return HStack(spacing: 7) {
            #if os(macOS)
            PinFolderIcon(folder: folder, showsRevealedTab: space.hasRevealedPin(in: folder, remembered: revealedTabs))
                .fixedSize()
                .frame(width: 22)
            #else
            Image(systemName: folder.isCollapsed ? "chevron.right" : "chevron.down")
                .font(.caption2)
                .frame(width: 10)
            PinFolderIcon(folder: folder).frame(width: 16)
            #endif
            title()
        }
        .font(.callout)
        .padding(.horizontal, 8)
        #if os(macOS)
        .frame(height: 34)
        .background {
            if hoveredFolderID == folder.id {
                RoundedRectangle(cornerRadius: 10).fill(SidebarDragRowBackground.hoverFill)
            }
        }
        #else
        .padding(.vertical, 6)
        #endif
        .contentShape(Rectangle())
        .background {
            #if os(macOS)
            let targeted = dropTarget == folder.id
            #else
            let targeted = dropTarget == folder.id || folderDropTarget == folder.id
            #endif
            if targeted {
                #if os(macOS)
                FolderDropHighlight()
                #else
                RoundedRectangle(cornerRadius: 8).fill(dropColor.opacity(0.23))
                #endif
            }
        }
    }

    private func folderButton(_ folder: PinFolder) -> some View {
        #if os(macOS)
        let shouldShowPreview = hoveredFolderID == folder.id && folder.isCollapsed && folder.feed == nil
            && hoverPreviewsEnabled && selectFolderTab != nil && dropTarget == nil && folderDropTarget == nil
            && searchFolderID == nil
        let shouldDismissPreview = hoverPreviewID == folder.id && hoveredFolderID != folder.id && hoveredPreviewID != folder.id
        #endif
        return Button {
            #if os(macOS)
            let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .option, .control, .shift]) ?? []
            closeFolderPreview()
            if flags == .command, folder.feed == nil, let openAllFolderTabs {
                openAllFolderTabs(folder)
                return
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                space.togglePinFolder(folder.id)
            }
            #else
            space.togglePinFolder(folder.id)
            #endif
            save()
        } label: {
            folderLabel(folder) {
                Text(folder.name).lineLimit(1)
                    #if os(macOS)
                    .fontWeight(.semibold)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { edit(folder) })
                    #endif
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        #if os(macOS)
        .focusable(true, interactions: .activate)
        .popover(isPresented: Binding(
            get: { editingIcon && iconFolderID == folder.id },
            set: { if !$0 { editingIcon = false; iconFolderID = nil } }
        )) {
            SidebarIconPicker(current: folder.icon, resetLabel: "Use Folder Icon") { icon in
                space.setPinFolderIcon(folder.id, to: icon ?? "")
                save()
                editingIcon = false
                iconFolderID = nil
            }
        }
        .background {
            MacHoverArea { hovered in
                if hovered { hoveredFolderID = folder.id }
                else if hoveredFolderID == folder.id { hoveredFolderID = nil }
            }
        }
        .task(id: shouldShowPreview) {
            guard shouldShowPreview else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard NSEvent.pressedMouseButtons == 0, NSApp.isActive,
                  !space.pinnedTabs(inFolder: folder.id).isEmpty else { return }
            hoverPreviewID = folder.id
        }
        .task(id: shouldDismissPreview) {
            guard shouldDismissPreview else { return }
            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            hoverPreviewID = nil
        }
        .popover(isPresented: Binding(
            get: { folder.isCollapsed && searchFolderID == folder.id },
            set: { if !$0 { dismissPreview(for: folder.id) } }
        ), arrowEdge: previewEdge) {
            FolderPreviewContent(space: space, folder: folder, select: selectFromPreview)
        }
        .background { hoverPreview(for: folder) }
        .onChange(of: folder.isCollapsed) { _, _ in
            revealedTabs[folder.id] = nil
            dismissPreview(for: folder.id)
        }
        .onChange(of: hoverPreviewsEnabled) { _, enabled in
            if !enabled && hoverPreviewID == folder.id { dismissPreview(for: folder.id) }
        }
        .onDisappear {
            if hoveredFolderID == folder.id { hoveredFolderID = nil }
            dismissPreview(for: folder.id)
        }
        #endif
        .accessibilityValue(folder.isCollapsed ? "Collapsed" : "Expanded")
        .accessibilityHint("Drag above or below another folder to reorder, or to the center of a folder to nest.")
        .draggable(PinFolderDragItem.folder(folder.id)) {
            #if os(macOS)
            HStack(spacing: 10) {
                PinFolderIcon(folder: folder).frame(width: 16)
                Text(folder.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(width: folderRowSizes[folder.id]?.width, height: 34)
            .background { SidebarDragRowBackground() }
            .environment(\.sidebarDropColor, dropColor)
            #else
            Label { Text(folder.name) } icon: { PinFolderIcon(folder: folder) }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            #endif
        }
        .dropDestination(for: String.self, action: { items, location in
            guard let value = items.first else { return false }
            let moved: Bool
            if let pinID = PinFolderDragItem.pinID(value) {
                moved = space.movePinnedTab(pinID, into: folder.id)
            } else if let id = PinFolderDragItem.folderID(value) {
                let fraction = location.y / max(folderRowSizes[folder.id]?.height ?? 32, 1)
                moved = space.movePinFolder(id, relativeTo: folder.id, verticalFraction: fraction)
            } else if let todayID = UUID(uuidString: value) {
                moved = moveTodayTab?(todayID, folder.id, nil, false) ?? false
            } else {
                moved = false
            }
            if moved { save() }
            return moved
        }, isTargeted: { targeted in
                if targeted { folderDropTarget = folder.id }
                else if folderDropTarget == folder.id { folderDropTarget = nil }
            }
        )
        #if os(macOS)
        .modifier(FolderDropFeedback(space: space, tabTargeted: dropTarget == folder.id,
                                     folder: folder, height: folderRowSizes[folder.id]?.height ?? 32,
                                     targeted: folderDropTarget == folder.id))
        #endif
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            if folderRowSizes[folder.id] != size { folderRowSizes[folder.id] = size }
        }
        .contextMenu { DeferredMenuContent { folderMenu(folder) } }
    }

    @ViewBuilder private func folderMenu(_ folder: PinFolder) -> some View {
        Group {
            let tabs = space.pinnedTabs(inFolder: folder.id)
            let archive = allowsCollectionSharing ? SpaceLinkArchive(space: space, folderID: folder.id) : nil
            if let archive {
                CollectionShareMenu("Share Folder", archive: archive) {
                    if let shareHostedFolder { shareHostedFolder(folder.id, archive) }
                    else { linkCollection = CollectionSnapshot(id: folder.id, archive: archive) }
                }
            }
            if space.canNestPinFolder(in: folder.id) {
                Button("New Nested Folder…", systemImage: "folder.badge.plus") { edit(inside: folder.id) }
            }
            if folder.feed == nil, let turnFolderIntoSpace {
                Button("Turn “\(folder.name)” into Space", systemImage: "rectangle.stack") { turnFolderIntoSpace(folder) }
            }
            #if os(macOS)
            Divider()
            if let archive, !archive.pinned.isEmpty {
                Button("Copy All Links", systemImage: "link") {
                    copyFolderLinks(archive, asMarkdown: false)
                }
                Button("Copy All Links as Markdown", systemImage: "doc.text") {
                    copyFolderLinks(archive, asMarkdown: true)
                }
            }
            Divider()
            #endif
            Button("Change Icon…", systemImage: "face.smiling") {
                iconFolderID = folder.id
                folderIcon = folder.icon ?? ""
                editingIcon = true
            }
            Button("Rename…", systemImage: "pencil") { edit(folder) }
            #if os(macOS)
            Divider()
            #endif
            Button("Duplicate", systemImage: "plus.square.on.square") {
                if space.duplicatePinFolder(folder.id, didCopyPins: didCopyFolderPins) != nil { save() }
            }
            #if !os(macOS)
            moveFolderMenu(folder)
            #endif
            if moveFolderToSpace != nil || moveFolderToNewSpace != nil {
                Menu("Move to", systemImage: "rectangle.stack") {
                    if let moveFolderToSpace {
                        Picker("Space", selection: Binding(
                            get: { space.id },
                            set: { if $0 != space.id { moveFolderToSpace(folder.id, $0) } }
                        )) {
                            ForEach(moveFolderDestinations) { destination in
                                SpaceSymbolView(destination.symbol).menuLabel(destination.name).tag(destination.id)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    if let moveFolderToNewSpace {
                        if !moveFolderDestinations.isEmpty { Divider() }
                        Button("New Space…", systemImage: SpaceSymbolView.newSpaceIcon) { moveFolderToNewSpace(folder.id) }
                    }
                }
            }
            #if os(macOS)
            Menu("More") {
                if !space.isPrivate, folder.feed == nil {
                    Button("Paste URL as New Tab", systemImage: "doc.on.clipboard") {
                        guard let url = NSPasteboard.general.singleWebURL,
                              space.addPinnedLink(url, toFolder: folder.id) else {
                            NSSound.beep()
                            return
                        }
                        save()
                    }
                }
                if folder.isCollapsed, !tabs.isEmpty, selectFolderTab != nil {
                    Button("Search Folder…", systemImage: "magnifyingglass") {
                        hoverPreviewID = nil
                        searchFolderID = folder.id
                    }
                }
                moveFolderMenu(folder)
                folderOpeningActions(folder, tabs: tabs)
            }
            #else
            Divider()
            folderOpeningActions(folder, tabs: tabs)
            #endif
            if folder.feed != nil {
                if !folder.githubOwners.isEmpty {
                    Menu("Organizations") {
                        ForEach(folder.githubOwners, id: \.self) { owner in
                            Toggle(owner, isOn: Binding(
                                get: { space.pinFolders.first(where: { $0.id == folder.id })?.showsGitHubOwner(owner) ?? true },
                                set: { space.setGitHubOwner(owner, shown: $0, in: folder.id); save() }
                            ))
                        }
                    }
                }
                if !folder.githubRepositories.isEmpty {
                    Menu("Repositories") {
                        ForEach(folder.githubRepositories, id: \.self) { repository in
                            Toggle(repository, isOn: Binding(
                                get: { space.pinFolders.first(where: { $0.id == folder.id })?.hiddenGitHubRepositories?.contains(repository) != true },
                                set: { space.setGitHubRepository(repository, shown: $0, in: folder.id); save() }
                            ))
                        }
                    }
                }
                Button(folder.feedNeedsActivation == true ? "Resume Feed" : "Refresh Feed", systemImage: "arrow.clockwise") {
                    Task {
                        do {
                            if folder.feed?.isGitHubPullRequests == true {
                                guard let refreshGitHub else { return }
                                try await refreshGitHub(folder.id)
                            } else if try await space.refreshLiveFolder(folder.id) { save() }
                        } catch {
                            feedError = error.localizedDescription
                        }
                    }
                }
                .disabled(folder.feed?.isGitHubPullRequests == true && refreshGitHub == nil)
            }
            #if os(macOS)
            Divider()
            #endif
            if let deleteFolder {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    if tabs.isEmpty { deleteFolder(folder.id) }
                    else { folderToDelete = folder }
                }
            } else {
                Button("Remove Folder", systemImage: "folder.badge.minus") {
                    space.removePinFolder(folder.id)
                    save()
                }
            }
        }
    }

    private func moveFolderMenu(_ folder: PinFolder) -> some View {
        Menu("Move to Folder", systemImage: "folder") {
            Button("Top Level") {
                if space.movePinFolder(folder.id, into: nil) { save() }
            }
            .disabled(folder.parentID == nil || !space.canMovePinFolder(folder.id, into: nil))
            ForEach(space.pinFolders.filter { $0.id != folder.id && $0.feed == nil }) { destination in
                Button(space.pinFolderName(destination)) {
                    if space.movePinFolder(folder.id, into: destination.id) { save() }
                }
                .disabled(destination.id == folder.parentID || !space.canMovePinFolder(folder.id, into: destination.id))
            }
        }
    }

    @ViewBuilder private func folderOpeningActions(_ folder: PinFolder, tabs: [BrowserTab]) -> some View {
        if let openAllFolderTabs, tabs.contains(where: { ($0.pinnedHomeURL ?? $0.url) != nil }) {
            Button("Open All Tabs in Folder", systemImage: "square.stack") { openAllFolderTabs(folder) }
        }
        if space.canNestPinFolder(in: folder.id) {
            if openArticle != nil {
                Button("New Live Subfolder…", systemImage: "dot.radiowaves.left.and.right") { editFeed(inside: folder.id) }
                    .disabled(loadingFeed)
            }
        }
    }

    #if os(macOS)
    private func copyFolderLinks(_ archive: SpaceLinkArchive, asMarkdown: Bool) {
        let links = archive.pinned.map { link in
            let url = link.pinnedHomeURL ?? link.url
            guard asMarkdown else { return url.absoluteString }
            let title = link.title.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            let address = url.absoluteString.replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
            return "[\(title)](\(address))"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
    }
    #endif

    #if os(macOS)
    @ViewBuilder private func hoverPreview(for folder: PinFolder) -> some View {
        if hoverPreviewID == folder.id {
            FolderHoverPopover(edge: previewEdge) {
                FolderPreviewContent(space: space, folder: folder, showsFolderTitle: false, select: selectFromPreview)
                    .background(MacHoverArea { inside in
                        if inside { hoveredPreviewID = folder.id }
                        else if hoveredPreviewID == folder.id { hoveredPreviewID = nil }
                    })
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                dismissPreview(for: folder.id)
            }
        }
    }

    private func dismissPreview(for id: UUID) {
        if searchFolderID == id { searchFolderID = nil }
        if hoverPreviewID == id { hoverPreviewID = nil }
        if hoveredPreviewID == id { hoveredPreviewID = nil }
    }

    private func closeFolderPreview() {
        searchFolderID = nil
        hoverPreviewID = nil
        hoveredPreviewID = nil
    }

    private func selectFromPreview(_ tab: BrowserTab) {
        closeFolderPreview()
        selectFolderTab?(tab)
    }
    #endif

    @ViewBuilder private var creationRows: some View {
        Button { edit() } label: {
            Label("New Pin Folder", systemImage: "folder.badge.plus")
                .font(.callout)
                #if !os(macOS)
                .foregroundStyle(.secondary)
                #endif
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { items, _ in
            guard let value = items.first else { return false }
            let moved = PinFolderDragItem.moveToRoot(value, in: space) { id in
                moveTodayTab?(id, nil, nil, false) ?? false
            }
            guard moved else { return false }
            save()
            return true
        }
        if openArticle != nil {
            Button { editFeed() } label: {
                Label(loadingFeed ? "Adding Live Folder…" : "New Live Folder", systemImage: "dot.radiowaves.left.and.right")
                    .font(.callout)
                    #if !os(macOS)
                    .foregroundStyle(.secondary)
                    #endif
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .disabled(loadingFeed)
        }
    }

    #if os(macOS)
    private var newFolderRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "folder")
            SidebarNameField("Folder Name", name: "") { name in
                guard creatingInline else { return }
                creatingInline = false
                if let name, space.addPinFolder(named: name, inside: parentID) != nil {
                    if let parent = space.pinFolders.first(where: { $0.id == parentID }), parent.isCollapsed {
                        space.togglePinFolder(parent.id)
                    }
                    save()
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
    #endif

    private func edit(_ folder: PinFolder? = nil, inside parent: UUID? = nil) {
        #if os(macOS)
        if let folder {
            closeFolderPreview()
            inlineRenameID = folder.id
        } else {
            parentID = parent
            creatingInline = true
        }
        #else
        renameID = folder?.id
        parentID = parent
        folderName = folder?.name ?? ""
        editing = true
        #endif
    }

    private func editFeed(inside parent: UUID? = nil) {
        parentID = parent
        feedAddress = ""
        addingFeed = true
    }

    private func addFeed() {
        let address = feedAddress
        let parent = parentID
        loadingFeed = true
        Task {
            defer { loadingFeed = false }
            do {
                if try await space.addLiveFolder(address: address, inside: parent) != nil { save() }
            } catch {
                feedError = error.localizedDescription
            }
        }
    }
}

#if os(macOS)
/// A hover preview accepts clicks inside it without taking focus from the page on arrival.
private final class FolderHoverPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Adding the child window keeps page focus. A click inside must route keys
        // to the panel, including when the hit view is SwiftUI's hosting view.
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
        isMovable = false
    }
}

private struct FolderHoverPopover<Content: View>: NSViewRepresentable {
    let edge: Edge
    @ViewBuilder var content: () -> Content

    final class Anchor: NSView {
        let panel = FolderHoverPopoverPanel()
        var edge = Edge.trailing
        private var fullHeight: CGFloat = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            guard let window, !bounds.isEmpty, let host = panel.contentView else { return }
            let size = host.fittingSize
            let row = window.convertToScreen(convert(bounds, to: nil))
            let screen = window.screen?.visibleFrame ?? window.frame
            let x = edge == .leading ? row.minX - size.width - 3 : row.maxX + 3
            // Keep the search field under the pointer as the filtered results shrink.
            fullHeight = max(fullHeight, size.height)
            let top = min(screen.maxY, max(screen.minY + fullHeight, row.midY + fullHeight / 2))
            let origin = CGPoint(x: max(screen.minX, min(x, screen.maxX - size.width)),
                                 y: top - size.height)
            panel.appearance = window.appearance
            panel.setFrame(CGRect(origin: origin, size: size), display: true)
            if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        anchor.edge = edge
        let root = Group {
            if #available(macOS 26, *) {
                content().glassEffect(in: .rect(cornerRadius: 16))
            } else {
                content().background(.regularMaterial, in: .rect(cornerRadius: 16))
            }
        }
        .environment(\.folderPreviewTabIcon, context.environment.folderPreviewTabIcon)
        .fixedSize()
        if let host = anchor.panel.contentView as? NSHostingView<AnyView> {
            host.rootView = AnyView(root)
        } else {
            anchor.panel.contentView = NSHostingView(rootView: AnyView(root))
        }
        anchor.needsLayout = true
    }

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) {
        anchor.panel.parent?.removeChildWindow(anchor.panel)
        anchor.panel.orderOut(nil)
    }
}

public struct FolderPreviewContent: View {
    let space: Space
    let folder: PinFolder
    let select: (BrowserTab) -> Void

    let showsFolderTitle: Bool

    public init(space: Space, folder: PinFolder, showsFolderTitle: Bool = true, select: @escaping (BrowserTab) -> Void) {
        self.showsFolderTitle = showsFolderTitle
        self.space = space
        self.folder = folder
        self.select = select
    }

    @Environment(\.folderPreviewTabIcon) private var tabIcon
    @State private var searchText = ""
    @State private var highlightedID: UUID?

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matchingTabs: [BrowserTab] {
        let search = query
        return space.pinnedTabs(inFolder: folder.id).filter { tab in
            search.isEmpty || tab.displayTitle.localizedStandardContains(search)
                || tab.pinnedHomeURL?.absoluteString.localizedStandardContains(search) == true
                || tab.url?.absoluteString.localizedStandardContains(search) == true
        }.sorted { $0.lastActive > $1.lastActive }
    }

    public var body: some View {
        let tabs = matchingTabs
        let selected = tabs.first { $0.id == highlightedID } ?? tabs.first
        VStack(alignment: .leading, spacing: 4) {
            if showsFolderTitle {
                Label { Text(folder.name) } icon: { PinFolderIcon(folder: folder) }
                    .font(.headline).padding(.horizontal, 8).padding(.bottom, 4)
            }
            FolderSearchField(text: $searchText, move: { delta in
                guard let index = tabs.firstIndex(where: { $0.id == selected?.id }) else { return }
                highlightedID = tabs[min(max(index + delta, 0), tabs.count - 1)].id
            }, submit: { if let selected { select(selected) } })
            .onChange(of: query) { highlightedID = nil }
            if tabs.isEmpty {
                Text(query.isEmpty ? "No pinned tabs" : "No matching tabs")
                    .foregroundStyle(.secondary).padding(6)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(tabs) { tab in
                            Button { select(tab) } label: {
                                HStack(spacing: 9) {
                                    tabIcon(tab).frame(width: 16, height: 16).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.displayTitle)
                                        Text(tab.lastActive, format: .relative(presentation: .named))
                                            .font(.caption)
                                    }
                                }
                                .lineLimit(1).padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 38)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(selected?.id == tab.id ? Color.accentColor.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .onHover { inside in
                                if inside { highlightedID = tab.id }
                            }
                            .accessibilityAddTraits(selected?.id == tab.id ? .isSelected : [])
                            .id(tab.id)
                        }
                    }
                }
                .onChange(of: selected?.id) { _, id in
                    if let id { scroll.scrollTo(id) }
                }
            }.frame(height: min(320, CGFloat(tabs.count) * 40))
        }
        .padding(8).frame(width: 244)
    }
}

private struct FolderSearchField: NSViewRepresentable {
    @Binding var text: String
    let move: (Int) -> Void
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search tabs in folder"
        field.setAccessibilityLabel("Search tabs in folder")
        field.setAccessibilityIdentifier("folder-preview-search")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: FolderSearchField
        init(_ parent: FolderSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            default: return false
            }
            return true
        }
    }
}

public struct SidebarNameField: View {
    private let label: String
    @State private var draft: String
    @FocusState private var focused: Bool
    @State private var mouseMonitor: Any?
    let finish: (String?) -> Void

    public init(_ label: String, name: String, finish: @escaping (String?) -> Void) {
        self.label = label
        _draft = State(initialValue: name)
        self.finish = finish
    }

    public var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.plain)
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand { finish(nil) }
            .onChange(of: focused) { _, hasFocus in
                if !hasFocus { commit() }
            }
            .onAppear {
                focused = true
                DispatchQueue.main.async {
                    guard focused, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                          editor.isFieldEditor else { return }
                    editor.selectAll(nil)
                }
                // Empty sidebar space and plain SwiftUI buttons can leave the field editor focused.
                mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                    MainActor.assumeIsolated {
                        guard focused, let window = event.window,
                              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return }
                        let field: NSView = (editor.delegate as? NSTextField) ?? editor
                        if !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) { commit() }
                    }
                    return event
                }
            }
            .onDisappear {
                if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
                mouseMonitor = nil
                commit()
            }
    }

    private func commit() {
        finish(draft.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
#endif

public struct MovePinMenu: View {
    let tab: BrowserTab
    let space: Space
    let save: () -> Void
    let movePins: ((UUID?) -> Void)?

    public init(tab: BrowserTab, space: Space, save: @escaping () -> Void,
                movePins: ((UUID?) -> Void)? = nil) {
        self.tab = tab
        self.space = space
        self.save = save
        self.movePins = movePins
    }

    public var body: some View {
        if tab.isPinned, space.pinFolders.contains(where: { $0.feed == nil }) {
            Menu("Move to Folder", systemImage: "folder") {
                Button("Top Level") { move(to: nil) }.disabled(tab.pinFolderID == nil)
                ForEach(space.pinFolders.filter { $0.feed == nil }) { folder in
                    Button(space.pinFolderName(folder)) { move(to: folder.id) }
                        .disabled(tab.pinFolderID == folder.id)
                }
            }
        }
    }

    private func move(to folderID: UUID?) {
        if let movePins { movePins(folderID) }
        else { space.setPinFolder(folderID, for: tab) }
        save()
    }
}

public struct SidebarIconPicker: View {
    let current: String?
    let canReset: Bool
    let resetLabel: String
    let select: (String?) -> Void

    private let symbols: [String]
    @State private var showSymbols: Bool
    @State private var query = ""
    @FocusState private var searching: Bool

    public init(current: String?, resetLabel: String, canReset: Bool? = nil,
                symbols: [String]? = nil, select: @escaping (String?) -> Void) {
        self.canReset = canReset ?? (current != nil)
        self.current = current
        self.resetLabel = resetLabel
        self.select = select
        self.symbols = symbols ?? Self.defaultSymbols
        _showSymbols = State(initialValue: current?.hasPrefix("symbol:") == true)
    }

    private static let defaultSymbols = ["star.fill", "bookmark.fill", "heart.fill", "flag.fill", "bolt.fill", "bell.fill", "lightbulb.fill", "square.grid.2x2.fill", "folder.fill", "calendar", "envelope.fill", "book.fill", "person.2.fill", "terminal.fill", "moon.fill", "sun.max.fill", "leaf.fill", "cloud.fill", "pawprint.fill", "gift.fill", "airplane", "music.note", "paintpalette.fill", "chevron.left.forwardslash.chevron.right"]
    @State private var category = 0
    private static let categories = [
        ("Smileys & Emotion", "face.smiling"), ("Animals & Nature", "sun.max"),
        ("Food & Drink", "cup.and.saucer"), ("Activities", "medal"),
        ("Travel & Places", "car"), ("Objects", "gift"),
        ("Symbols", "heart"), ("Flags", "flag")
    ]
    private static let emojiCatalog: [(group: String, glyph: String, name: String)] = {
        guard let url = Bundle.module.url(forResource: "emoji", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t")
            guard fields.count == 3 else { return nil }
            let group = fields[0] == "People & Body" ? "Smileys & Emotion" : String(fields[0])
            return (group, String(fields[1]), String(fields[2]))
        }
    }()

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var choices: [(value: String, label: String)] {
        if showSymbols {
            return symbols.compactMap { symbol in
                let label = symbol.replacingOccurrences(of: ".", with: " ").capitalized
                guard term.isEmpty || label.localizedCaseInsensitiveContains(term)
                    || symbol.localizedCaseInsensitiveContains(term) else { return nil }
                return ("symbol:" + symbol, label)
            }
        }
        if term.count == 1, term.unicodeScalars.contains(where: { $0.properties.isEmoji && !$0.isASCII }) {
            return [("emoji:" + term, Self.emojiCatalog.first(where: { $0.glyph == term })?.name ?? term)]
        }
        return Self.emojiCatalog.compactMap { item in
            guard term.isEmpty ? item.group == Self.categories[category].0 : item.name.localizedCaseInsensitiveContains(term) else { return nil }
            return ("emoji:" + item.glyph, item.name)
        }
    }

    public var body: some View {
        let results = choices
        VStack(spacing: 10) {
            Picker("Icon type", selection: $showSymbols) {
                Text("Emoji").tag(false)
                Text("Icon").tag(true)
            }.pickerStyle(.segmented)
            TextField(showSymbols ? "Search icons" : "Search or enter an emoji", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onSubmit { if let first = results.first { select(first.value) } }
            ScrollView {
                if results.isEmpty {
                    Text("No matches").foregroundStyle(.secondary).padding()
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: showSymbols ? 8 : 0), count: showSymbols ? 6 : 8), spacing: 6) {
                        ForEach(results, id: \.value) { item in
                            Button { select(item.value) } label: {
                                Group {
                                    if showSymbols { Image(systemName: String(item.value.dropFirst(7))) }
                                    else { Text(String(item.value.dropFirst(6))).font(.system(size: 21)) }
                                }
                                .frame(width: 30, height: 30)
                                .background(current == item.value ? Color.accentColor.opacity(0.2) : .clear,
                                            in: .rect(cornerRadius: 6))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(item.label)
                            .accessibilityLabel(item.label)
                        }
                    }
                }
            }
            .frame(height: 158)
            .id(showSymbols.description + query + String(category))
            if !showSymbols {
                HStack(spacing: 0) {
                    ForEach(Self.categories.indices, id: \.self) { index in
                        let (name, symbol) = Self.categories[index]
                        Button {
                            query = ""
                            category = index
                        } label: {
                            Image(systemName: symbol).frame(maxWidth: .infinity)
                                .foregroundStyle(category == index && term.isEmpty ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(name)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(category == index && term.isEmpty ? .isSelected : [])
                    }
                }
            }
            if canReset { Button(resetLabel) { select(nil) } }
        }
        .padding(16).frame(width: 280)
        .onAppear { searching = true }
        .onChange(of: showSymbols) { searching = true }
    }
}
