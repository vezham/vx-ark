import BrowserCore
import SwiftUI
import VxMembership
#if os(iOS)
import UIKit
#endif

struct ArkMembershipCard: View {
    // One local card across Spaces, profiles and private windows.
    var body: some View {
        #if os(macOS)
        let memberName = NSUserName()
        let snapshot = Library.defaultSnapshotURL()
        #else
        let memberName = UIDevice.current.model
        let snapshot = BrowserState.defaultSnapshotURL()
        #endif
        VxMembershipCard(
            appName: "Ark", memberName: memberName, storageKey: "ark.membership",
            installationDirectory: snapshot.deletingLastPathComponent()
        )
    }
}
