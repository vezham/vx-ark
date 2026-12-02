import SwiftUI
import BrowserCore

enum SpaceCreationMode: String, Identifiable {
    case space, profile
    var id: Self { self }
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
