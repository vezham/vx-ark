# VxUpdates

Use this package for Developer ID apps on macOS 26 or later. One Sparkle
session drives Settings, the app menu and the Liquid Glass update notice.
The app supplies its own activity checks and Settings navigation.

## Add to a Mac target

Link the local Swift package `packages-apple/vx-updates` and include
`vx-updates-apple` in the app's Nx dependencies. Include `vx-updates`,
`vx-about` and `vx-brand` in the app's source export. SwiftPM resolves Sparkle
and the Settings row gets its system-styled `VxAppIcon` from `VxAbout`.

Give each app its own feed and public key under
`targets.macos.release.sparkle` in `vx.deploy.yaml`. Use these Info.plist
properties in the Mac target's XcodeGen configuration.

```yaml
VxUpdatesEnabled: $(VX_SPARKLE_UPDATES)
SUFeedURL: $(VX_SPARKLE_FEED_URL)
SUPublicEDKey: $(VX_SPARKLE_PUBLIC_KEY)
SUEnableAutomaticChecks: true
SUAllowsAutomaticUpdates: false
```

Default `VX_SPARKLE_UPDATES` to `NO`. The [Developer ID release script](../../vx/tools/release-apple/release-mac.sh)
sets it to `YES`. The shared driver handles background downloads so users
can choose when to install. Keep Sparkle's silent installer disabled.

## Connect the UI

Create one updater on the main actor at launch and retain it for the app's
lifetime. This example uses a single window.

```swift
import SwiftUI
import VxUpdates

@MainActor
func makeUpdater(hasEdits: @escaping @MainActor () -> Bool,
                 openSettings: @escaping @MainActor () -> Void) -> VxUpdater {
    VxUpdater(
        enabled: Bundle.main.object(forInfoDictionaryKey: "VxUpdatesEnabled") as? String == "YES",
        activity: { hasEdits() ? [.unsavedInput] : [] },
        openSettings: openSettings
    )
}
```

- Pass `.environment(updates)` to the main window and Settings. Overlay
  `VxUpdateNotice()` on the window. Only expose update pages, shortcuts
  and search destinations when `updates.isEnabled` is true.
- Add `VxUpdateMenuItems(updates: updates)` to a `CommandGroup(after: .appInfo)`.
  The supplied `openSettings` action should navigate to Software Update.
- For multiple windows, give each notice a stable `window` UUID. Pass a
  `keyWindow` closure to the menu and a `noticeTarget` closure to the updater
  to select a fallback when the original window closes.

## Settings navigation

Give **General → Software Update** one destination in the host's navigation
history. The first row shows progress and install choices. The inline
Automatic Updates section contains the check switch, frequency picker
and download switch. Turning off checks disables the two dependent controls.

```swift
Form {
    Section {
        VxUpdateSettingsRow().id("Check for Updates…")
    }
    VxAutomaticUpdatesSection()
}
.formStyle(.grouped)
```

Use `VxUpdateStatusLink { openSoftwareUpdate() }` in the app overview. This
compact row reads the same session. The supplied action should only navigate
so Back returns to the overview without changing a download or install choice.
Keep release notes in the host app.

For search, index `VxAutomaticUpdatesSection.searchItems` with the Software
Update page. Each title also identifies the corresponding control for
`ScrollViewReader`. Restore the search and selection on Back and Forward. See
[Ark's Settings](../../apps/ark/Mac/Sources/Views/SettingsView.swift) and the
[Mac QA checklist](../../apps-docs/docs/content/docs/ark/mac-releases.mdx#testing-an-update).

## Protect work during relaunch

Report work in every window, including background activity. Use `.call`,
`.playback`, `.download`, `.unsavedInput`, `.prompt` or `.other("Waiting for export.")`.
The package also checks window visibility, modal dialogs and the Mac's
sleep and lock state. Relaunch When Idle requires ten quiet seconds.

In `applicationShouldTerminate`, return `.terminateCancel` if
`updates.allowTermination()` is false. Keep the app's normal quit checks
and call `updates.terminationCancelled()` if they cancel a requested restart.
See [Ark's integration](../../apps/ark/Mac/Sources/Support/UpdateActivity.swift)
and [app delegate](../../apps/ark/Mac/Sources/ArkMacApp.swift).

Run `pnpm nx run vx-updates-apple:test-swift` from the workspace root.
