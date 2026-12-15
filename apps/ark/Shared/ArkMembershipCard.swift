import BrowserCore
import SwiftUI
import VxMembership

struct ArkMembershipCard: View {
    // Shared across windows and profiles, independent of the browser sync coordinator.
    static let store: VxMembershipStore = {
        #if os(macOS)
        let snapshot = Library.defaultSnapshotURL()
        #else
        let snapshot = BrowserState.defaultSnapshotURL()
        #endif
        var container = BrowserCloudBridge.containerIdentifier
        var storageKey = "ark.membership"
        #if DEBUG
        if CommandLine.arguments.contains("--ui-testing") {
            container = nil
            storageKey += ".ui-test"
        }
        #endif
        return VxMembershipStore(
            storageKey: storageKey,
            installationDirectory: snapshot.deletingLastPathComponent(),
            cloudContainer: container
        )
    }()

    var body: some View {
        #if os(macOS)
        VxMembershipCard(appName: "Ark", store: Self.store, suggestedName: NSUserName())
        #else
        VxMembershipCard(appName: "Ark", store: Self.store)
        #endif
    }
}
