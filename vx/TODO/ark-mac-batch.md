# Ark Mac completion batches

## Paused goal · Arc sidebar parity on Mac

- [ ] Resume after the user prioritizes the new UI/UX issues. The last verified milestone was Ark 1.0.402 at `3a11b3da`. Down and Return opened a nested pin from folder search.
- Start at milestone 2 in the [sidebar roadmap](../goals/ark-mac-sidebar.md). Check Arc import through session restoration, then review the remaining beta gaps and the packaged DMG. Keep Rex’s sidebar glass, Space colors and four tab placements when comparing interactions with Arc.

This is the execution queue for the Mac pass. The [comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx) remains the source of feature ratings and evidence. A build or upstream review alone does not establish parity. Group compatible changes and run the existing Mac build and focused runtime tour after each substantial batch; do not add new test files or push commits.

## Batch 1: browsing and organization

- **Live folders:** verify signed-in GitHub refresh. The Mac owner menu has an interaction check. Shared-code fixtures checked profile-switch cleanup, stale in-flight responses, and deletion during refresh; RSS lifecycle has local fixture evidence.
- **Peek:** a local WebKit navigation followed a link in Glance and promoted the loaded view to a tab. Back and Forward through the History menu use Glance history. Normal and cache-bypassing reload passed a local page fixture without changing the source tab; Stop canceled a committed preview load while a local resource was pending. A local fixture checked that the per-site cache setting targets the preview host and private preview settings are cleared on close. Verify screen-sharing permission. Local prompt cancellation and promotion have fixture evidence.
- **Boosts:** an isolated WebKit fixture checked reordered and replaced nodes, duplicate matches and text changes; ambiguous guarded matches were shown until unique again. A public IANA page accepted and removed a heading hide and link accent in an isolated Mac WebKit window. Complete real-site mutation and picker interaction checks, including accessibility.
- **Easels:** isolated fixtures exercised image annotation drawing, clear/undo, persistence and export placement; a separate fixture exercised doodle undo/clear and reopened their store. PNG, EXIF-rotated JPEG and TIFF file imports passed a disk restore. The Add to Easel menu and native Open dialog also imported a TIFF into the selected board. A damaged file was rejected. Card-title arrow keys, the four accessibility move actions, focused note editing and a synthesized AppKit header drag passed on a running board. Verify physical pointer, full-app relaunch and VoiceOver narration. Broader image editing and sync remain gaps.
- **Web-app previews:** an isolated Mac fixture moved the pointer from a favorite into its recent-page popover, waited past the dismissal delay and opened the page in a new tab while retaining the source. A separate two-profile fixture confirmed the old preview closes on profile change and re-hovering shows only the new profile’s history. Service-specific actions remain missing.

## Batch 2: compatibility and migration

- **Chrome extensions / MV2 / MV3 / Firefox / Safari extensions:** local MV2 fixtures loaded a popup, completed a storage API round trip, and checked a nonpersistent background script’s storage and popup replies immediately and after 25 seconds with Ark’s keep-alive running. Verify representative extensions and their actual required APIs; track missing APIs and format limitations individually. These rows overlap; one extension cannot prove all compatibility.
- **Arc import:** an isolated Mac import-panel check read the local Arc sidebar, invoked Import, checked Space, folder, pin and open-tab totals, and rendered the expected visible folder rows. Imported browsing data stayed in memory. Verify other Arc layouts and edge cases as they arise.
- **Export Spaces / Shared Collections:** an isolated Mac Save/Open panel round trip restored Spaces, a pin folder, pinned link and grouped tab; Chrome bookmark import also has fixture evidence. Hosted links and access controls remain missing.
- **Sync:** verify real cross-device propagation and profile transitions; local folder-coordinator fixtures do not prove device convergence.

## External or informational rows

- **DRM streaming:** verify on a supported signed build and service; record any entitlement or service restriction with evidence.
- **Passkeys:** verify the platform credential entitlement and a real WebAuthn flow; record any external restriction.
- **Address bar, Mobile app, Imported by, Imports from, Built-in AI, Bloat, Maintained:** these use descriptive or non-Yes values; assess their stated behavior and applicability, not as missing checkboxes. Bloat needs a representative before/after workload before claiming an optimization.

## Consolidated verification

After each batch, build once through Nx, run existing relevant BrowserKit checks where shared code changed, and use the existing isolated Mac tour to verify changed behavior and capture previews. Record results and unresolved cases in the comparison. Keep current upstream markers in the [sync log](ark-sync-log.md). Commit grouped milestones locally only; never push. Mobile and Duo runtime verification follows the Mac-focused pass, with only one simulator running at a time.
