# VxAbout

Link the local Swift package `packages-apple/vx-about` to a macOS 26 or iOS 26
target. Keep `vx-brand` next to it. SwiftPM resolves the shared logo and
company details through that dependency.

```swift
import SwiftUI
import VxAbout

struct AboutNotes: View {
    @State private var showingCredits = false

    var body: some View {
        VxAboutView(appName: "Notes", credits: { showingCredits = true })
            .sheet(isPresented: $showingCredits) {
                VxCreditsView(introduction: "Made by Vezham.", notices: [])
            }
    }
}
```

Use the view as the content of a Mac window or an iPhone or iPad navigation
destination. The host provides its short product name. The view reads the
app icon, version and build from the host. Pass an `icon` to override the
default. Use `VxAppVersion().display` to show the same version in Settings.

On macOS, use `VxAppIcon().frame(width: 32, height: 32)` wherever the host
app icon appears. It follows the Mac’s icon style even when the window
uses a different color scheme. A custom `icon` passed to About stays fixed.

Optional inputs include a `badge` such as Dev or Beta, a `detail` such as an
engine version, a GitHub `repository` URL and actions for `whatsNew` and
`credits`. Omitted actions take no space. Links use SwiftUI’s `openURL`
environment. Copy Version Info includes the app name, badge, version, detail,
OS and architecture.

For offline credits, pass the licences included in your app as
`VxCreditsView.Notice(title:text:)` values. Each title should be unique.
The app controls its release notes, resources and navigation. See
`apps/ark/Shared/AboutArk.swift` and `apps/ark/Shared/ArkCreditsPage.swift`.

Run `pnpm nx run vx-about-apple:test-swift` from the workspace root.
