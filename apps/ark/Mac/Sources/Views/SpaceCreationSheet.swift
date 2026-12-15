import SwiftUI
import BrowserCore

/// The new Space is a draft until Create is pressed, so cancelling never changes the library.
struct SpaceCreationSidebar: View {
    @Bindable var browser: Browser
    @FocusState private var nameFocused: Bool
    private let newProfileID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    @Bindable var draft: Space
    @State private var showIcon = false
    @State private var showTheme = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    spaceIllustration
                        .padding(.top, 32)
                        .accessibilityHidden(true)
                    Text("Create a Space").font(.title3.bold()).padding(.top, 4)
                    Text("Separate your tabs for life, work, projects, and more.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 20)
                    HStack(spacing: 8) {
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
                        TextField("Space name…", text: $draft.name)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .task {
                                await Task.yield()
                                guard !Task.isCancelled else { return }
                                nameFocused = true
                            }
                            .onSubmit(create)
                    }
                    .creationRow()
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
                    .creationRow()
                    if draft.websiteProfileID == newProfileID {
                        TextField("Profile name", text: $browser.draftProfileName)
                            .textFieldStyle(.plain)
                            .creationRow()
                    }
                    Button { showTheme.toggle() } label: {
                        HStack {
                            Image(systemName: "paintbrush.fill").foregroundStyle(.secondary)
                            Text("Choose a Theme").fontWeight(.semibold)
                            Spacer()
                            SpaceThemeSwatch(space: draft).frame(width: 16, height: 16)
                        }
                        .creationRow()
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showTheme) { SpaceThemeEditor(space: draft, save: {}) }
                }
                .padding(.horizontal, 14)
            }
            Spacer(minLength: 10)
            VStack(spacing: 12) {
                Button(action: create) {
                    Text("Create Space").frame(maxWidth: .infinity)
                }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (draft.websiteProfileID == newProfileID && browser.draftProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    .keyboardShortcut(.defaultAction)
                Button("Cancel") { browser.dismissSpaceCreation() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    #if DEBUG
                    .background { ColumnsCheck.SpaceActionMarker(title: "Cancel").allowsHitTesting(false) }
                    #endif
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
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
        }
    }

    private var spaceIllustration: some View {
        ZStack {
            illustrationCard("🌴").rotationEffect(.degrees(-15)).offset(x: -19, y: 2)
            illustrationCard("📚").rotationEffect(.degrees(15)).offset(x: 19, y: 2)
            illustrationCard("💻")
        }
        .frame(width: 76, height: 48)
    }

    private func illustrationCard(_ emoji: String) -> some View {
        Text(emoji).font(.system(size: 22))
            .frame(width: 32, height: 42)
            .background(.white, in: .rect(cornerRadius: 3))
            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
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

private extension View {
    func creationRow() -> some View {
        self.padding(10)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(.primary.opacity(0.08), in: .rect(cornerRadius: 8))
    }
}
