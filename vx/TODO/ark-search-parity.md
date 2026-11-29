# Search feature parity

**Goal:** Account for every user-facing behavior at the pinned Search revision and implement each applicable behavior in Ark. Check the macOS and iOS builds sequentially. Record platform dependencies and distinguish compilation from live service verification.

The revision is recorded in the [upstream marker](ark-sync-log.md). Search's developer tools (Lite and Full inspectors, recorder, device emulation and native tool distribution) are a separate, deferred goal. The Arc comparison has its own [work queue](ark-mac-batch.md).

## Current coverage

| Behavior | Ark entry point | Outstanding work |
| --- | --- | --- |
| Zen workspace import, custom engine suggestions, Mac Backspace navigation, opaque address-entry background, partitioned CloudKit records | [1.0.7 release notes](../../apps-docs/docs/content/docs/ark/whats-new.md) | Live iCloud requires an Ark container and provisioned builds. |
| Handoff of the active webpage | General settings on Mac and browser settings on iOS; WebpageHandoff on each browser window | Check real-device continuity and withdrawal when switching to a private tab. |
| Compose email links in webmail | Email links open in, on Mac and iOS | Mac also registers the mailto scheme and offers an explicit system default-handler request. Verify with a signed installation. |
| Confirm an explicit Quit command | Mac General settings and Quit Ark | System termination and updater handling use the existing delegate. |

## Completion checklist

- [ ] Reconcile the pinned settings index against reachable Ark controls. The upstream file has 194 entries with a group, including informational rows and developer tools. This count is an inventory aid, not a parity percentage.
- [ ] Cross-check the README, menu commands, tab and site menus, import formats and extension compatibility against their implementations. These include behaviors without a Settings entry.
- [ ] Cover browsing, sidebar and tab lifecycle, Spaces and profiles, downloads, bookmarks, reading, media, accessibility, privacy, platform password and passkey integrations, updates and continuity.
- [ ] Record which desktop-only integrations apply on macOS and which shared behaviors have an iOS entry point.
- [ ] Resolve every applicable implementation gap and record explicit external dependencies before declaring completion.
