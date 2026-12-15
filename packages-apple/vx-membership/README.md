# VxMembership

Add the local Swift package `packages-apple/vx-membership` and link the
`VxMembership` product to a macOS 26 or iOS 26 app target. The package includes
the Vezham mark, four card designs, anniversary stamps and PNG export.

```swift
import SwiftUI
import VxMembership

struct MyNotes: View {
    var body: some View {
        VxMembershipCard(
            appName: "Notes",
            memberName: "Sam",
            stampCode: "NTS",
            storageKey: "notes.membership"
        )
    }
}
```

The app supplies the display name. It appears on the front and in exported
images of that side. Use a short stamp code for long app names. The default
is the uppercase app name.

Pass an app-specific `installationDirectory` to start anniversaries on its
creation date. Otherwise the first display sets the issue date. The card
stores its issue date and selected design locally under the supplied key
with `.issued` and `.design` suffixes. Keep the key stable across updates.

Run `pnpm nx run vx-membership-apple:test-swift` from the workspace root.
