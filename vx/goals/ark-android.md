# Ark for Android roadmap

**Goal** — Ship a native Android browser that keeps tabs and Spaces intact across phones, tablets and foldables, protects private sessions, and can exchange browsing data with Ark on Apple devices by explicit choice.

**Current milestone** — The 0.1.0 development build is ready for its first device pass on the mini. The remaining phases are proposed work. Progress depends on the checks below. There is no committed release date.

[Android project and setup](../../apps/ark-android/README.md) · [Upstream revisions](../TODO/ark-sync-log.md#search-android) · [Apple feature comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx)

## Phase 0 · Import and build — complete

- [x] Bring in the Search-Android Kotlin, Compose and System WebView sources. Keep the upstream SHA and local changes in the sync log and ship the MIT notice in the app.
- [x] Set the Ark identity, add Nx build, test, lint and install targets, and verify the debug APK signature.
- [x] Add tests for folder sync and media permissions. Keep Search folder sync opt-in and distinguish it from Ark sync.

**Evidence** — 16 JVM tests passed. Android lint completed with zero errors and 13 warnings. Device behavior is unverified.

## Phase 1 · Establish the device baseline — next on the mini

- [ ] Follow the [mini checklist](../../apps/ark-android/README.md#testing-on-the-mini) on a phone, a tablet and a foldable, one emulator at a time. Include API 26 and a current Android release across the matrix. Record Android and WebView versions.
- [ ] Test a clean launch, launcher shortcuts, default-browser handoff, search, redirects, Back, tab switching, pin reset, downloads and restoration after process death.
- [ ] Exercise cancellation and unavailable authentication, last-private-tab cleanup, camera and microphone decisions, and folder access revocation with disposable test data.
- [ ] Capture reproducible failures with build SHA, steps, expected and actual results. Add regression checks for confirmed defects.

**Done when** — Each device class has recorded results. Launch, browsing and recovery work consistently. Crashes, lost state and privacy failures are fixed and retested before expanding the pilot.

## Phase 2 · Protect sessions and stabilize navigation

- [ ] Verify that normal and private cookies, storage, snapshots, history, suggestions and sync stay separate. Exercise backgrounding, screen lock, recent-app previews, fullscreen video and WebView process loss.
- [ ] Check the site-permission lifecycle across redirects, tab switches, Android permission revocation and request cancellation. Keep location and private downloads disabled until their privacy behavior is specified and tested.
- [ ] Test file pickers, downloads, external app links, pop-ups, certificate failures, offline recovery and renderer crashes. Review script bridges and per-site exceptions.
- [ ] Measure cold launch, tab-switch delay, memory with many tabs, and session restore on a reference device. Use the results to set regression limits.

**Done when** — A repeatable privacy and recovery suite passes on a physical phone and an emulator. Unsupported profile isolation fails safely. No known loss of non-private session data remains in the tested flows.

## Phase 3 · Make Spaces the organizing model

- [ ] Give Spaces, tabs, pins, folders and favorites stable IDs and ordering. Migrate the imported flat tab list into a default Space with a recoverable pre-migration snapshot.
- [ ] Support creating, renaming, switching and reordering Spaces. Add Today tabs, nested pin folders, favorites and move-between-Space actions. Preserve pinned home addresses and selection after restart.
- [ ] Separate Space membership from website profile identity. Verify intentional profile sharing and isolation, and keep private or local-only Spaces out of exports.
- [ ] Isolate Kotlin state, persistence and WebView operations from Compose. Extract shared modules only when a second consumer or a clear testing need emerges.

**Done when** — An existing 0.1.0 session migrates once without duplicate or missing tabs. Two populated Spaces restore their own selection, order, folders and profiles through a cold restart.

## Phase 4 · Adapt the Ark interface to each device

- [ ] Refine one-handed navigation, address entry, the tab gallery, Space switching, gestures and predictive Back on phones.
- [ ] Add persistent sidebar controls, keyboard shortcuts, pointer support and split browsing on larger screens. Handle narrow multi-window layouts.
- [ ] Account for hinge bounds and folding posture in addition to the existing window-size breakpoint. Keep the same tab and page alive while resizing.
- [ ] Test TalkBack, focus order, large text, contrast, dark mode, touch targets and English/French copy.

**Done when** — The same browsing session survives phone rotation, tablet resizing and fold/unfold transitions without losing input, scroll position or navigation history. Essential controls are reachable with touch, keyboard and TalkBack.

## Phase 5 · Exchange portable backups

- [ ] Use [SpaceLinkArchive](../../packages-apple/browser-kit/Sources/BrowserCore/SpaceLinkArchive.swift) and [BrowserSpacesBackup](../../packages-apple/browser-kit/Sources/BrowserCore/BrowserSpacesBackup.swift) as format references. Start with a read-only import preview, followed by export.
- [ ] Validate schema versions, sizes, links, nesting and duplicate identifiers before changing local data. Preview conflicts, explain skipped records and allow recovery from an interrupted import.
- [ ] Keep bookmark HTML and Search JSON as separate migration paths. Exclude private tabs, cookies, credentials, granted permissions and WebView session bundles.

**Done when** — A common fixture makes an Apple → Android → Apple round trip with names, folder hierarchy, link order and pinned homes intact. Malformed input leaves the original profile unchanged.

## Phase 6 · Add opt-in Ark sync

- [ ] Implement the Apple [record model](../../packages-apple/browser-kit/Sources/BrowserCore/BrowserSyncItems.swift), [merge rules](../../packages-apple/browser-kit/Sources/BrowserCore/BrowserSyncMerge.swift) and [versioned folder files](../../packages-apple/browser-kit/Sources/BrowserCore/BrowserSyncFolderTransport.swift) in Kotlin. Compare Kotlin and Swift results against shared fixtures.
- [ ] Keep Search and Ark formats separate. Start with a read-only comparison, then enable writes for Spaces, pins, folders and favorites. Add explicitly shared device tabs and supported settings after that.
- [ ] Test concurrent edits, clock skew, deletions, stale peers, interrupted writes and reconnection. Add last-success status, retry and disconnect controls. Keep logs free of browsing data.
- [ ] Verify with an Android device and a Mac using an agreed shared folder. Document how users make that folder available on both platforms. Evaluate hosted transport separately.

**Done when** — Both devices converge after offline edits and a repeated sync makes no further changes. Deleted items stay deleted, private records stay local and a failed write leaves a recoverable copy.

## Phase 7 · Prepare a signed beta

- [ ] Run Nx build, JVM tests and Android lint in CI. Add device smoke tests for launch, tab recovery, permissions, Spaces and the enabled sync flows.
- [ ] Review SDK and dependency updates, unresolved lint warnings, memory pressure, battery use, accessibility and site compatibility. Test sign-in flows, uploads, media, reader mode, content blocking and downloads on physical hardware.
- [ ] Choose the pilot distribution channel and signing owner. Prepare a signed non-debug build, approved artwork, release notes, third-party notices, data disclosures and a rollback procedure. Keep signing material outside Git.

**Done when** — A clean install and an upgrade from the previous pilot build pass on the device matrix. Every release-blocking issue has a fix and retest record. A release owner can reproduce and verify the signed artifact.

## Phase 8 · Release and maintain

- [ ] Review beta findings, confirm the supported device and feature matrix, and stage distribution with explicit release approval.
- [ ] Monitor reported crashes, restore failures and sync conflicts using privacy-preserving diagnostics. Pause rollout for confirmed data loss or isolation failures.
- [ ] Review upstream changes by commit range and record accepted, deferred and skipped changes with verification in the [sync log](../TODO/ark-sync-log.md#search-android).
- [ ] Revisit extensions, developer tools, hosted sync or a different browser engine against measured gaps and maintenance cost.

**Done when** — The approved release can be installed, updated and recovered reliably, and the team has practiced the next patch and upstream review cycle.

## Evidence to keep

For each device pass, record the Git SHA, build type, device or emulator, Android API, WebView version, check results and remaining blockers. Use sanitized fixtures and captures. Keep upstream review history in the sync log, runtime folder diagnostics in Logcat, and milestone decisions here.
