# Ark Mac completion batches

## Mac beta roadmap checkpoint

- [x] Milestones 1 and 2 verified. Ark 1.1.0 passed the Arc import, daily browsing, quit and session-restore path in a disposable installation.
- [ ] Milestone 3 has two remaining QA checks, passkey sign-in and DRM playback. Two-Mac CloudKit sync passed. Milestone 4 packaged-app verification passed for Ark QA 1.1.0 (4) on clean and previously populated profiles. Keep Rex’s sidebar glass, Space colors and four tab placements. [Mac sidebar roadmap](../goals/ark-mac-sidebar.md)

This is the execution queue for the Mac pass. The [comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx) remains the source of feature ratings and evidence. A build or upstream review alone does not establish parity. Group compatible changes and run the existing Mac build and focused runtime tour after each substantial batch; do not add new test files or push commits.

## Batch 1: browsing and organization

- **Live folders:** the signed-in vx-vtpl Space displayed a private test PR and opened its exact GitHub URL from the sidebar after a relaunch. The test PR was closed and its branch removed. The Mac owner menu has an interaction check. Shared-code fixtures checked profile-switch cleanup, stale in-flight responses, and deletion during refresh; RSS lifecycle has local fixture evidence.
- **Peek:** a local WebKit navigation followed a link in Glance and promoted the loaded view to a tab. Back and Forward through the History menu use Glance history. Normal and cache-bypassing reload passed a local page fixture without changing the source tab; Stop canceled a committed preview load while a local resource was pending. A local fixture checked that the per-site cache setting targets the preview host and private preview settings are cleared on close. A real macOS window selection started a live Peek stream. Dismissing Peek ended the video track while the QA harness still held the WebKit view. Ark’s denial reached the requesting website in a live Peek. Local prompt cancellation and promotion have fixture evidence.
- **Boosts:** an isolated WebKit fixture checked reordered and replaced nodes, duplicate matches and text changes; ambiguous guarded matches were shown until unique again. A public IANA page accepted and removed a heading hide and link accent in an isolated Mac WebKit window. The native picker exposed its accessibility instructions on IANA and kept a pointer-selected heading hidden after replacement.
- **Current Mac Easels.** The native tour passed note editing, movement, doodles, image annotation, undo, clear, reload, PNG and ZIP export, and share preparation. ZIP contents preserved a single-point doodle, a real newline and a literal backslash-n. The independent redesign is deferred.
- **Web-app previews:** an isolated Mac fixture moved the pointer from a favorite into its recent-page popover, waited past the dismissal delay and opened the page in a new tab while retaining the source. A separate two-profile fixture confirmed the old preview closes on profile change and re-hovering shows only the new profile’s history. The signed-in Mac Space displayed Gmail’s unread badge, a populated Calendar month, and Outlook mailbox controls. Gmail’s first unread preview row opened and its unread state was restored. A Calendar preview row opened the matching holiday detail. The Calendar Favorite opened a saved event’s exact Google Meet URL in a new tab on the QA Mac. The guest-free test event was deleted.

## Batch 2: compatibility and migration

- **Chrome extensions / MV2 / MV3 / Firefox / Safari extensions:** local MV2 fixtures loaded a popup, completed a storage API round trip, and checked a nonpersistent background script’s storage and popup replies immediately and after 25 seconds with Ark’s keep-alive running. Verify representative extensions and their actual required APIs; track missing APIs and format limitations individually. These rows overlap; one extension cannot prove all compatibility.
- **Arc import:** an isolated Mac import-panel check read the local Arc sidebar, invoked Import, checked Space, folder, pin and open-tab totals, and rendered the expected visible folder rows. Imported browsing data stayed in memory. The current Arc split-layout check covers import, quit and relaunch. The installed sidebar and 24 local backups also passed split parsing, layout conversion and session-codec round trips against their source records; the comparison records coverage.
- **Export Spaces / Shared Collections:** an isolated Mac Save/Open panel round trip restored Spaces, a pin folder, pinned link and grouped tab; Chrome bookmark import also has fixture evidence. The Mac Space menu supports publishing a read-only snapshot through the collection service. Local checks covered publisher-only management, restart, revocation and reissue. Public HTTPS QA passed on Neon in Singapore. A fresh nonpersistent WebKit session displayed the published collection, then received HTTP 404 at the same URL after native revocation.
- **Sync:** the QA Space propagated to the second Mac and its rename to `QA-RETURN-7429` arrived on the build Mac.

## External or informational rows

- **DRM streaming:** on signed QA 1.1.18 (4), EZDRM acquired a FairPlay license. Both EZDRM and Bitmovin showed zero elapsed after Play. Confirm sustained protected playback on the physical display.
- **Passkeys:** WebAuthn.io registration was rejected before the credential prompt on signed QA 1.1.18 (4). Its signature lacks the managed macOS browser passkey entitlement. Retest registration and sign-in after provisioning it.
- **Address bar, Mobile app, Imported by, Imports from, Built-in AI, Bloat, Maintained:** these use descriptive or non-Yes values; assess their stated behavior and applicability, not as missing checkboxes. Bloat needs a representative before/after workload before claiming an optimization.

## Consolidated verification

After each batch, build once through Nx, run existing relevant BrowserKit checks where shared code changed, and use the existing isolated Mac tour to verify changed behavior and capture previews. Record results and unresolved cases in the comparison. Keep current upstream markers in the [sync log](ark-sync-log.md). Commit grouped milestones locally only; never push. Mobile and Duo runtime verification follows the Mac-focused pass, with only one simulator running at a time.

## Full-tab Cast

- [ ] Add a sender for the selected tab’s video and audio. Starting Cast, switching tabs and stopping Cast must keep capture scoped to the chosen tab. Ark currently offers AirPlay for page media. The physical receiver check is deferred at the user’s request.
