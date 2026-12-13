import AppKit
import BrowserCore
import SwiftUI

/// The trigger lives in the strip, while its presentation belongs to the window
/// so a shortcut can reveal an undocked strip and keep it up during filtering.
struct HorizontalSpacePicker: View {
    let above: Bool
    @Environment(Browser.self) private var browser
    @State private var hovering = false

    var body: some View {
        @Bindable var browser = browser
        let space = browser.currentSpace
        let active = hovering || browser.isSpacePickerPresented
        Button { browser.perform(.changeSpace) } label: {
            HStack(spacing: 7) {
                SpaceSymbolView(space.symbol).frame(width: 17)
                Text(verbatim: space.name).lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(maxWidth: 128, minHeight: 32)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(active ? .regular.interactive() : .identity, in: .capsule)
        .disabled(browser.isPrivateWindow || browser.isStandaloneWindow)
        .onHover { hovering = $0 }
        .accessibilityLabel("Change Space")
        .accessibilityValue(space.name)
        .chromeHint("Change Space", shortcut: Shortcuts.shared.display(.changeSpace))
        .popover(isPresented: $browser.isSpacePickerPresented, arrowEdge: above ? .bottom : .top) {
            SpacePickerContent(browser: browser)
        }
        .onChange(of: space.id) { browser.isSpacePickerPresented = false }
    }
}

private struct SpacePickerContent: View {
    let browser: Browser
    @State private var filter = ""
    @State private var highlighted: Choice?
    @FocusState private var searching: Bool

    private enum Choice: Hashable {
        case space(UUID), pins, newSpace
    }

    private var term: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var selection: Choice { highlighted ?? .space(browser.currentSpace.id) }

    private var choices: [Choice] {
        let space = browser.currentSpace
        let query = term
        var result = browser.shownSpaces.compactMap { item -> Choice? in
            query.isEmpty || item.name.localizedStandardContains(query) ? .space(item.id) : nil
        }
        guard !space.isPrivate, !browser.isStandaloneWindow else { return result }
        if query.isEmpty {
            if space.pinsCollapsed || !space.pinned.isEmpty || !space.pinFolders.isEmpty { result.append(.pins) }
            result.append(.newSpace)
        } else if !browser.shownSpaces.contains(where: { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }) {
            result.append(.newSpace)
        }
        return result
    }

    var body: some View {
        let items = choices
        let spaces = browser.shownSpaces
        let rows = items.prefix { if case .space = $0 { true } else { false } }
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(browser.currentSpace.isPrivate ? "Filter Spaces…" : "Filter or create…", text: $filter)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Filter Spaces")
                    .focused($searching)
                    .onSubmit { activate(selection) }
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in move(-1); return .handled }
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in move(1); return .handled }
                    .onExitCommand {
                        if filter.isEmpty { browser.isSpacePickerPresented = false }
                        else { filter = "" }
                    }
                if !filter.isEmpty {
                    Button { filter = ""; searching = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 12))

            if !rows.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(rows, id: \.self) { choice in
                                if case .space(let id) = choice, let space = spaces.first(where: { $0.id == id }) {
                                    row(choice, title: space.name, current: space === browser.currentSpace,
                                        shortcut: Shortcuts.shared.keys(for: .space(id), in: spaces).first?.display) {
                                        SpaceSymbolView(space.symbol)
                                    }
                                }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: CGFloat(min(rows.count, 9)) * 28)
                    .onChange(of: selection, initial: true) { _, value in proxy.scrollTo(value) }
                }
            }
            if items.isEmpty {
                Text("No matching Spaces").foregroundStyle(.secondary).padding(.vertical, 8)
            }
            if items.count > rows.count {
                if !rows.isEmpty { Divider() }
                VStack(spacing: 0) {
                    if items.contains(.pins) {
                        let collapsed = browser.currentSpace.pinsCollapsed
                        row(.pins, title: collapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs") {
                            Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        }
                    }
                    row(.newSpace, title: term.isEmpty ? "New Space…" : "New Space “\(term)”",
                        shortcut: Shortcuts.shared.display(.newSpace)) {
                        Image(systemName: "plus.rectangle.on.rectangle")
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .padding(6)
        .frame(width: 228)
        .onAppear { searching = true }
        .onChange(of: filter) { highlighted = term.isEmpty ? nil : choices.first }
    }

    private func row(_ choice: Choice, title: String, current: Bool = false, shortcut: String? = nil,
                     @ViewBuilder icon: () -> some View) -> some View {
        let selected = selection == choice
        return Button { activate(choice) } label: {
            HStack(spacing: 7) {
                icon().frame(width: 17).accessibilityHidden(true)
                Text(verbatim: title).lineLimit(1)
                Spacer(minLength: 0)
                if current { Image(systemName: "checkmark").fontWeight(.semibold) }
                if let shortcut { Text(shortcut).font(.system(size: 12)).opacity(0.7).fixedSize() }
            }
            .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(current ? .isSelected : [])
        .onHover { if $0 { highlighted = choice } }
    }

    private func move(_ step: Int) {
        let items = choices
        guard !items.isEmpty else { return }
        let current = items.firstIndex(of: selection) ?? 0
        highlighted = items[(current + step + items.count) % items.count]
    }

    private func activate(_ choice: Choice) {
        guard choices.contains(choice) else { return }
        browser.isSpacePickerPresented = false
        switch choice {
        case .space(let id):
            if let space = browser.shownSpaces.first(where: { $0.id == id }) { browser.selectSpace(space) }
        case .pins: browser.togglePinnedSection()
        case .newSpace: browser.presentSpaceCreation(name: term)
        }
    }
}
