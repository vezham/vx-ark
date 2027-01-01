import VxWorkspace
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
    var body: some View {
        let spaces = browser.shownSpaces
        WorkspaceSpacePicker(spaces, currentID: browser.currentSpace.id,
            canCreate: !browser.currentSpace.isPrivate && !browser.isStandaloneWindow,
            name: { $0.name }, shortcut: { Shortcuts.shared.keys(for: .space($0.id), in: spaces).first?.display },
            newShortcut: Shortcuts.shared.display(.newSpace), newSymbol: SpaceSymbolView.newSpaceIcon,
            select: { browser.selectSpace($0) }, create: { browser.presentSpaceCreation(name: $0) },
            dismiss: { browser.isSpacePickerPresented = false }) {
                SpaceSymbolView($0.symbol)
            } newMarker: {
                #if DEBUG
                ColumnsCheck.SpaceActionMarker(title: "New Space…").allowsHitTesting(false)
                #endif
            }
    }
}
