import SwiftUI
import BrowserCore
import VxWorkspace

/// The new Space is a draft until Create is pressed, so cancelling never changes the library.
struct SpaceCreationSidebar: View {
    @Bindable var browser: Browser
    private let newProfileID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    @Bindable var draft: Space
    @State private var showIcon = false
    @State private var showTheme = false

    var body: some View {
        WorkspaceSpaceForm(
            name: $draft.name,
            details: "Separate your tabs for life, work, projects, and more.",
            canCreate: draft.websiteProfileID != newProfileID ||
                !browser.draftProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            create: create,
            cancel: { browser.dismissSpaceCreation() }
        ) {
            Button { showIcon.toggle() } label: {
                SpaceSymbolView(draft.symbol)
                    .frame(width: 24, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose Space icon")
            .chromeIconHint("Choose Space icon")
            .popover(isPresented: $showIcon) {
                SpaceIconGrid(symbol: $draft.symbol) {
                    showIcon = false
                }
            }
        } fields: {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                Text("Profile").fontWeight(.semibold)
                Picker("Profile", selection: $draft.websiteProfileID) {
                    Text("Default").tag(UUID?.none)
                    ForEach(browser.settings.websiteProfiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                    Divider()
                    Text("New Profile…").tag(Optional(newProfileID))
                }
                .labelsHidden()
                Spacer(minLength: 0)
                Image(systemName: "info.circle")
                    .chromeHint("Spaces sharing a profile share website data.")
            }
            .workspaceCreationRow()
            if draft.websiteProfileID == newProfileID {
                TextField("Profile name", text: $browser.draftProfileName)
                    .textFieldStyle(.plain)
                    .workspaceCreationRow()
            }
            Button { showTheme.toggle() } label: {
                HStack {
                    Image(systemName: "paintbrush.fill").foregroundStyle(.secondary)
                    Text("Choose a Theme").fontWeight(.semibold)
                    Spacer()
                    SpaceThemeSwatch(space: draft).frame(width: 16, height: 16)
                }
                .workspaceCreationRow()
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showTheme) { SpaceThemeEditor(space: draft, save: {}) }
        } footer: {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(browser.regularSpaces) { space in
                        Button {
                            browser.dismissSpaceCreation()
                            browser.selectSpace(space)
                        } label: {
                            Circle().fill(.primary.opacity(0.25)).frame(width: 4, height: 4)
                                .frame(width: 12, height: 18)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .chromeHint(space.name)
                        .accessibilityLabel("Switch to \(space.name)")
                    }
                    Circle().fill(.primary.opacity(0.65)).frame(width: 8, height: 8)
                        .frame(width: 12, height: 18)
                        .accessibilityLabel("Creating a Space")
                }
            }
            .defaultScrollAnchor(.trailing)
            .defaultScrollAnchor(.center, for: .alignment)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        } cancelLabel: {
            Text("Cancel")
                #if DEBUG
                .background { ColumnsCheck.SpaceActionMarker(title: "Cancel").allowsHitTesting(false) }
                #endif
        }
    }

    private func create() {
        let profileID = draft.websiteProfileID
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let library = browser.library
        guard !trimmed.isEmpty, !browser.currentSpace.isPrivate else { return }
        if let profileID, profileID != newProfileID,
           !library.settings.websiteProfiles.contains(where: { $0.id == profileID }) { return }
        let folderSource: (Space, UUID)?
        if let request = browser.folderMovingToNewSpace {
            guard let source = library.regularSpaces.first(where: { $0.id == request.spaceID }),
                  source.pinFolders.contains(where: { $0.id == request.folderID }) else { return }
            folderSource = (source, request.folderID)
        } else { folderSource = nil }
        let selectedProfileID: UUID?
        if draft.websiteProfileID == newProfileID {
            guard let profile = WebsiteProfile(name: browser.draftProfileName) else { return }
            library.settings.websiteProfiles.append(profile)
            selectedProfileID = profile.id
        } else { selectedProfileID = profileID }
        let space = library.addSpace()
        space.name = trimmed
        space.symbol = draft.symbol
        space.colorIndex = draft.colorIndex
        space.gradient = draft.gradient
        space.themeHue = draft.themeHue
        space.themeShade = draft.themeShade
        space.appearance = draft.appearance
        library.assignWebsiteProfile(selectedProfileID, to: space)
        let movingTab = browser.tabMovingToNewSpace
        if let movingTab, library.space(containing: movingTab) != nil {
            browser.moveSidebarTabs(browser.tabsMovingToNewSpace, to: space)
        }
        if let (source, folderID) = folderSource { library.movePinFolder(folderID, from: source, to: space) }
        browser.selectSpace(space)
        if let movingTab, library.space(containing: movingTab)?.id == space.id { browser.select(movingTab) }
        library.scheduleSave()
        browser.dismissSpaceCreation()
    }
}
