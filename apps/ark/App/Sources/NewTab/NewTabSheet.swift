import SwiftUI
import BrowserCore
import Suggest

/// The sheet behind every plus button. Keyboard is up immediately. Before typing: favourites grid,
/// top sites and recent tabs. While typing: favourites shrink to one row and suggestions take over.
struct NewTabSheet: View {
    @Environment(BrowserState.self) private var browser
    @State private var model: NewTabModel
    @State private var editingFavorite: Favorite?
    @State private var renameText = ""
    private let initialText: String
    /// When editing the current page: the URL whose short host label (as shown in the pill)
    /// slides over into the field and becomes the full, selected address.
    private let morphFrom: URL?
    @State private var morphed = false
    /// Copy Link shows while the field still holds the page's address, and goes once you type.
    @State private var edited = false
    @State private var copies = 0
    /// A layout with no room for the page's controls shows them here, under the address.
    private let showsPageActions: Bool

    init(engine: SuggestEngine, isPrivate: Bool, initialText: String, morphFrom: URL? = nil, showsPageActions: Bool = false) {
        _model = State(initialValue: NewTabModel(engine: engine, isPrivate: isPrivate))
        self.initialText = initialText
        self.morphFrom = morphFrom
        self.showsPageActions = showsPageActions
        _morphed = State(initialValue: morphFrom == nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsPageActions, let morphFrom, !edited {
                PageActionsRow(url: morphFrom).transition(.opacity)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        FavoritesGrid(favorites: browser.favorites.sorted { $0.order < $1.order },
                                      compact: model.isTyping,
                                      onOpen: { browser.openFavorite($0.url) },
                                      onRename: { renameText = $0.displayName; editingFavorite = $0 },
                                      onRemove: { browser.removeFavorite($0) })
                        if model.isTyping {
                            SuggestionList(results: model.results, highlightedID: model.highlightedSuggestion?.id ?? model.results?.local.first { $0.action == model.results?.defaultAction }?.id) {
                                browser.perform($0)
                            }
                        } else if let zero = model.zero {
                            ZeroStateSections(zero: zero, highlightedID: model.highlightedSuggestion?.id) {
                                browser.perform($0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .animation(Motion.snappy, value: model.isTyping)
                }
                .scrollDismissesKeyboard(.interactively)
                // Keep the arrow-key highlight on screen without jumping when it already is.
                .onChange(of: model.highlightedSuggestion?.id) { _, id in
                    guard let id else { return }
                    withAnimation(Motion.snappy) { proxy.scrollTo(id) }
                }
            }
        }
        .task { await model.loadZeroState() }
        .task {
            guard !morphed else { return }
            // Let the sheet get underway first, so the slide reads as part of it.
            if !Motion.reduced { try? await Task.sleep(for: .milliseconds(160)) }
            withAnimation(Motion.spring) { morphed = true }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .alert("Rename favourite", isPresented: .init(get: { editingFavorite != nil },
                                                    set: { if !$0 { editingFavorite = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let f = editingFavorite { browser.renameFavorite(f, to: renameText) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            field
            Button("Close", systemImage: "xmark") { browser.isNewTabSheetPresented = false }
                .glassCircleButton()
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }

    /// The search capsule: icon, text, then one trailing control (Copy Link until you type, the
    /// field's own clear button after that).
    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                .opacity(morphed ? 1 : 0)
                .scaleEffect(morphed || Motion.reduced ? 1 : 0.6)
            AddressField(initialText: initialText, inline: model.inline,
                         // Always with the keyboard and the whole address selected, so you can type
                         // straight over it. The page's controls stay in reach above the keyboard.
                         placeholder: AddressPrompt.placeholder,
                         showsClearButton: morphFrom == nil || edited,
                         onTextChange: { text, inserted in
                             if !edited, text != initialText { withAnimation(Motion.snappy) { edited = true } }
                             model.textChanged(text, lastEditWasInsertion: inserted)
                         },
                         onSubmit: { text in
                             let shortcutText = model.inline?.fullText == text ? model.typed : text
                             if model.highlighted == nil, browser.settings.searchShortcuts.contains(where: { $0.resolve(shortcutText) != nil }) {
                                 browser.perform(.search(shortcutText))
                             } else if let action = model.submitAction(fieldText: text) { browser.perform(action) }
                         },
                         onMoveHighlight: { model.moveHighlight($0) },
                         onEscape: {
                             // First Esc leaves the list, second closes the sheet (like Spotlight).
                             if model.highlighted != nil { model.clearHighlight() }
                             else { browser.isNewTabSheetPresented = false }
                         })
                .frame(height: 44)
                // The field fades in under the host label as it slides left.
                .opacity(morphed ? 1 : 0)
                .overlay {
                    if let url = morphFrom {
                        HStack(spacing: 8) {
                            FaviconView(url: url, size: 18)
                            Text(URLNormalizer.displayHost(url)).font(.callout).lineLimit(1)
                        }
                        // Starts centred like the pill that was tapped, then glides to the
                        // field's leading edge while the full URL takes its place.
                        .frame(maxWidth: .infinity, alignment: morphed ? .leading : .center)
                        .opacity(morphed ? 0 : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            if let url = morphFrom, !edited {
                // Copying the address shouldn't mean a trip to the share sheet. It's here, where the
                // address is, rather than taking a toolbar slot.
                Button {
                    browser.copyToPasteboard(url)
                    copies += 1
                } label: {
                    Image(systemName: copies > 0 ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(copies > 0 ? "Link copied" : "Copy Link")
                .sensoryFeedback(.success, trigger: copies)
                .opacity(morphed ? 1 : 0)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: BarMetrics.capsuleHeight)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// MARK: - Favourites

struct FavoritesGrid: View {
    @Environment(BrowserState.self) private var browser
    let favorites: [Favorite]
    /// One horizontal row while the user is typing; full grid otherwise.
    let compact: Bool
    var onOpen: (Favorite) -> Void
    var onRename: (Favorite) -> Void
    var onRemove: (Favorite) -> Void

    private let columns = [GridItem(.adaptive(minimum: 64, maximum: 88), spacing: 12)]
    /// Tiles pop in one after another the first time the sheet opens.
    @State private var appeared = false
    @State private var previewFavorite: Favorite?

    var body: some View {
        Group {
            if favorites.isEmpty {
                EmptyView()
            } else if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(favorites) { tile($0, size: 36) } }
                }
                .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Favourites").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(favorites.prefix(12).enumerated()), id: \.element.id) { i, fav in
                            tile(fav, size: 52)
                                .scaleEffect(appeared || Motion.reduced ? 1 : 0.82)
                                .opacity(appeared ? 1 : 0)
                                // ~25 ms apart: reads as a ripple, done before the keyboard lands.
                                .animation(Motion.bouncy.delay(Double(i) * 0.025), value: appeared)
                        }
                    }
                }
                .transition(.opacity)
                .onAppear { appeared = true }
            }
        }
        .sheet(item: $previewFavorite) { favorite in
            FavoriteRecentPages(favorite: favorite).environment(browser)
        }
        .onChange(of: browser.selectedSpaceID) { _, _ in previewFavorite = nil }
        .onChange(of: browser.currentSpace.websiteProfileRevision) { _, _ in previewFavorite = nil }
        .onChange(of: browser.currentTab?.isPrivate) { _, isPrivate in
            if isPrivate == true { previewFavorite = nil }
        }
    }

    private func tile(_ fav: Favorite, size: CGFloat) -> some View {
        Button { onOpen(fav) } label: {
            VStack(spacing: 6) {
                FaviconView(url: fav.url, size: size)
                if !compact {
                    Text(fav.displayName).font(.caption2).lineLimit(1).foregroundStyle(.primary)
                }
            }
            .frame(minWidth: size)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !browser.currentSpace.isPrivate, browser.currentTab?.isPrivate != true {
                Button("Recent Pages", systemImage: "clock") { previewFavorite = fav }
            }
            Button("Rename", systemImage: "pencil") { onRename(fav) }
            Button("Remove", systemImage: "star.slash", role: .destructive) { onRemove(fav) }
        }
        .accessibilityLabel(fav.displayName)
    }
}

private struct FavoriteRecentPages: View {
    @Environment(BrowserState.self) private var browser
    @Environment(\.dismiss) private var dismiss
    let favorite: Favorite
    @State private var pages: [HistoryEntry]?

    var body: some View {
        NavigationStack {
            Group {
                if let pages {
                    if pages.isEmpty {
                        ContentUnavailableView("No Recent Pages", systemImage: "clock", description: Text("Pages visited from this site will appear here."))
                    } else {
                        List(pages, id: \.url) { page in
                            Button {
                                dismiss()
                                browser.openFavorite(page.url)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(page.title.isEmpty ? page.url.absoluteString : page.title).lineLimit(1)
                                    Text(page.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(favorite.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { pages = await browser.recentPages(forFavorite: favorite.url) }
        }
    }
}

// MARK: - Zero state

struct ZeroStateSections: View {
    let zero: ZeroState
    var highlightedID: String? = nil
    var onAction: (SuggestionAction) -> Void

    var body: some View {
        if !zero.topSites.isEmpty {
            section("Frequently visited") {
                ForEach(zero.topSites) { s in
                    SuggestionRow(suggestion: s, highlighted: s.id == highlightedID) { onAction(s.action) }
                }
            }
        }
        if !zero.recentTabs.isEmpty {
            section("Recent tabs") {
                ForEach(zero.recentTabs.map(NewTabModel.row(for:))) { s in
                    SuggestionRow(suggestion: s, highlighted: s.id == highlightedID) { onAction(s.action) }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

// MARK: - Suggestions

struct SuggestionList: View {
    let results: SuggestResults?
    var highlightedID: String? = nil
    var onAction: (SuggestionAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let results {
                ForEach(results.local) { row($0) }
                if let p = results.primary { row(p) }
                ForEach(results.remote) { row($0) }
            }
        }
        // Remote rows append below; animate only insertions so nothing on screen jumps.
        .animation(.snappy(duration: 0.15), value: results?.remote.count)
    }

    private func row(_ s: Suggestion) -> some View {
        SuggestionRow(suggestion: s, highlighted: s.id == highlightedID) { onAction(s.action) }
    }
}

struct SuggestionRow: View {
    let suggestion: Suggestion
    var highlighted = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(suggestion.title).lineLimit(1).foregroundStyle(.primary)
                    if let sub = suggestion.subtitle {
                        Text(sub).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if suggestion.kind == .favorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background {
                // Arrow-key highlight: a tinted rounded rect, like Spotlight.
                if highlighted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.tint.opacity(0.16))
                }
            }
            .contentShape(.rect(cornerRadius: 10))
            .padding(.horizontal, -8)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)   // trackpad / pointer
        .id(suggestion.id)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private var accessibilityText: String {
        let what: String
        switch suggestion.kind {
        case .openTab: what = "Switch to tab"
        case .command: what = "Command"
        case .archived: what = "Archived tab"
        case .favorite: what = "Favourite"
        case .searchSuggestion, .searchQuery: what = suggestion.url == nil ? "Search" : "Open"
        default: what = "Open"
        }
        return [what, suggestion.title, suggestion.subtitle].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var icon: some View {
        switch suggestion.kind {
        case .searchSuggestion, .searchQuery where suggestion.url == nil:
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        case .openTab:
            Image(systemName: "square.on.square").foregroundStyle(.secondary)
        case .command:
            Image(systemName: "command").foregroundStyle(.tint)
        case .archived:
            Image(systemName: "archivebox").foregroundStyle(.secondary)
        default:
            if let url = suggestion.url { FaviconView(url: url, size: 24) }
            else { Image(systemName: "globe").foregroundStyle(.secondary) }
        }
    }
}
