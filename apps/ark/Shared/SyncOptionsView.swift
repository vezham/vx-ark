import SwiftUI
import BrowserCore

struct SyncOptionsView: View {
    let coordinator: BrowserSyncCoordinator
    let sync: @MainActor () async -> Void

    private var options: Binding<BrowserSyncOptions> {
        Binding(get: { coordinator.options }, set: { value in
            coordinator.setOptions(value)
            Task { await sync() }
        })
    }

    var body: some View {
        Section {
            Toggle("Spaces, folders and pins", isOn: options.spaces).id("Spaces, folders and pins")
            Toggle("Favorites", isOn: options.favorites).id("Favorites")
            Picker("Today tabs", selection: options.today) {
                ForEach(BrowserSyncOptions.Today.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode).disabled(mode == .mirror && !coordinator.options.spaces)
                }
            }.id("Today tabs")
            Toggle("History & Archive", isOn: options.history).id("History & Archive")
            Toggle("Browser preferences", isOn: options.preferences).id("Browser preferences")
        } header: {
            Text("What to sync")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if coordinator.options.today == .mirror {
                    Text("Opening, moving or closing a Today tab changes the same Space on your other mirrored devices.")
                } else if coordinator.options.today == .otherDevices {
                    Text("Share page titles and links. Open a copy from Tabs from other devices.")
                } else {
                    Text("Today tabs stay on this device. Mirroring requires Space sync.")
                }
                Text("History & Archive includes visited addresses and titles. Deletions sync too. Private tabs never sync.")
                if coordinator.folderName != nil {
                    Text("Anyone with access to the shared folder can read its synced data. Turning off a category stops syncing it and leaves previous copies in place.")
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
        .disabled(!coordinator.isConfigured || coordinator.connectingCloud)
    }
}

enum ArchiveSection: String, CaseIterable {
    case history = "All History"
    case archived = "Archived Tabs"
    case recent = "Recently Closed"
}
