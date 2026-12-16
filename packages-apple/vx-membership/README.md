# VxMembership

Add the local Swift package `packages-apple/vx-membership` and link the
`VxMembership` product to a macOS 26 or iOS 26 app target. Keep the sibling
`vx-brand` package alongside it for the shared Vezham mark. The card includes
four designs, anniversary stamps and PNG export.

```swift
import SwiftUI
import VxMembership

struct MyNotes: View {
    static let store = VxMembershipStore(
        storageKey: "notes.membership",
        cloudContainer: "iCloud.app.vezham.notes"
    )

    var body: some View {
        VxMembershipCard(appName: "Notes", store: Self.store, stampCode: "NTS")
    }
}
```

Use your own provisioned CloudKit container. Omit `cloudContainer` for a
local build. Share the store across windows and call `MyNotes.store.refresh()`
when the app becomes active. The card also refreshes when displayed, after
edits and every minute while open. A short stamp code helps long app names
fit. The default is the uppercase app name.

Users can edit their name with the pencil. An optional `suggestedName` stays
local until the user saves the name. The name prints on the front and in
exports of that side. Pass an app-specific `installationDirectory` to seed
the issued date. Otherwise the first use sets the date.

## Private iCloud sync

Use the same stable storage key and container on every platform for a product.
Each product and active iCloud account gets a separate private `VxMembershipCard`
record. Its `card` field holds encrypted bytes. Access is by record ID.
Test in Development and have the release owner review and deploy this record
type before distributing a Production build. No public access or indexes are needed.

The earliest issued day wins. Name and design use their own last-edit times.
Stamps are calculated from the issued day. After confirming the active account,
the store can display its local copy and retain offline edits for the next sync.
Signing out switches to a separate local card. Signing back in restores that
account’s card. Local names never transfer between accounts.

Run `pnpm nx run vx-membership-apple:test-swift` from the workspace root.
