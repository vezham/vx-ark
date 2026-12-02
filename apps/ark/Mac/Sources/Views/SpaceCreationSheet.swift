import SwiftUI
import BrowserCore

enum SpaceCreationMode: String, Identifiable {
    case space, profile
    var id: Self { self }
}

/// The new Space is a draft until Create is pressed, so cancelling never changes the library.
struct SpaceCreationSidebar: View {
    let browser: Browser
    @FocusState private var nameFocused: Bool
    @State private var name = ""
    @State private var profileID: UUID?
    @State private var profileName = ""
    private let newProfileID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
    @State private var draft: Space
    @State private var showIcon = false
    @State private var showTheme = false

    init(browser: Browser) {
        self.browser = browser
        _profileID = State(initialValue: browser.currentSpace.websiteProfileID)
        let used = Set(browser.library.spaces.map(\.colorIndex))
        let color = (0..<SpacePalette.colors.count).first { !used.contains($0) } ?? browser.library.spaces.count
        _draft = State(initialValue: Space(name: "", symbol: "circle.fill", colorIndex: color))
    }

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
                            Image(systemName: draft.symbol == "circle.fill" ? "plus.square.dashed" : draft.symbol)
                                .frame(width: 24, height: 28)
                        }
                        .buttonStyle(.plain)
                        .help("Choose Space icon")
                        .popover(isPresented: $showIcon) {
                            SpaceIconGrid(symbol: Binding(get: { draft.symbol }, set: { draft.symbol = $0 })) {
                                showIcon = false
                            }
                        }
                        TextField("Space name…", text: $name)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .onSubmit(create)
                    }
                    .creationRow()
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                        Text("Profile").fontWeight(.semibold)
                        Picker("Profile", selection: $profileID) {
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
                            .help("Spaces sharing a profile share website data.")
                    }
                    .creationRow()
                    if profileID == newProfileID {
                        TextField("Profile name", text: $profileName)
                            .textFieldStyle(.plain)
                            .creationRow()
                    }
                    Button { showTheme.toggle() } label: {
                        HStack {
                            Image(systemName: "paintbrush.fill").foregroundStyle(.secondary)
                            Text("Choose a Theme").fontWeight(.semibold)
                            Spacer()
                            Circle().fill(SpacePalette.color(for: draft)).frame(width: 16, height: 16)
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
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (profileID == newProfileID && profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    .keyboardShortcut(.defaultAction)
                Button("Cancel") { browser.dismissSpaceCreation() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(browser.regularSpaces) { space in
                            Button {
                                browser.dismissSpaceCreation()
                                browser.selectSpace(space)
                            } label: {
                                Circle().fill(.primary.opacity(0.25)).frame(width: 5, height: 5)
                                    .frame(width: 12, height: 18)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(space.name)
                            .accessibilityLabel("Switch to \(space.name)")
                        }
                    }
                }
                Circle().fill(.primary.opacity(0.65)).frame(width: 8, height: 8)
                    .frame(width: 12, height: 18)
                    .accessibilityLabel("Creating a Space")
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .onAppear { nameFocused = true }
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
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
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
        if profileID == newProfileID {
            guard let profile = WebsiteProfile(name: profileName) else { return }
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
        if let movingTab, library.space(containing: movingTab) != nil { browser.moveSidebarRow(movingTab, to: space) }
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

struct SpaceCreationSheet: View {
    let browser: Browser
    let mode: SpaceCreationMode
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var name = ""
    @State private var profileName = ""
    @State private var profile: ProfileChoice

    private enum ProfileChoice: Hashable {
        case standard, existing(UUID), new
    }

    init(browser: Browser, mode: SpaceCreationMode) {
        self.browser = browser
        self.mode = mode
        _profile = State(initialValue: browser.currentSpace.websiteProfileID.map(ProfileChoice.existing) ?? .standard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(mode == .space ? "New Space" : "New Profile").font(.title2.bold())
            Form {
                TextField(mode == .space ? "Space name" : "Profile name", text: $name)
                    .focused($nameFocused)
                if mode == .space {
                    Picker("Website profile", selection: $profile) {
                        Text("Default").tag(ProfileChoice.standard)
                        ForEach(browser.settings.websiteProfiles) { item in
                            Text(item.name).tag(ProfileChoice.existing(item.id))
                        }
                        Divider()
                        Text("New Profile…").tag(ProfileChoice.new)
                    }
                    if profile == .new { TextField("Profile name", text: $profileName) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (mode == .space && profile == .new && profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { nameFocused = true }
        .onSubmit(create)
    }

    private func create() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !browser.currentSpace.isPrivate else { return }
        let library = browser.library
        if mode == .profile {
            guard let item = WebsiteProfile(name: name) else { return }
            library.settings.websiteProfiles.append(item)
            if let spaceID = browser.profileCreationSpaceID,
               let space = library.regularSpaces.first(where: { $0.id == spaceID }) {
                library.assignWebsiteProfile(item.id, to: space)
            }
        } else {
            let folderSource: (Space, UUID)?
            if let request = browser.folderMovingToNewSpace {
                guard let source = library.regularSpaces.first(where: { $0.id == request.spaceID }),
                      source.pinFolders.contains(where: { $0.id == request.folderID }) else { return }
                folderSource = (source, request.folderID)
            } else {
                folderSource = nil
            }
            let profileID: UUID?
            switch profile {
            case .standard: profileID = nil
            case .existing(let id):
                guard library.settings.websiteProfiles.contains(where: { $0.id == id }) else { return }
                profileID = id
            case .new:
                guard let item = WebsiteProfile(name: profileName) else { return }
                library.settings.websiteProfiles.append(item)
                profileID = item.id
            }
            let space = library.addSpace()
            space.name = name
            library.assignWebsiteProfile(profileID, to: space)
            let movingTab = browser.tabMovingToNewSpace
            if let movingTab, library.space(containing: movingTab) != nil {
                browser.move(movingTab, to: space)
            }
            if let (source, folderID) = folderSource {
                library.movePinFolder(folderID, from: source, to: space)
            }
            browser.selectSpace(space)
            if let movingTab, library.space(containing: movingTab)?.id == space.id {
                browser.select(movingTab)
            }
        }
        library.scheduleSave()
        dismiss()
    }
}
