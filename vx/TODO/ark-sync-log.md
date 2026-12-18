# Ark upstream sync log

## Browsa

Last full review marker: `a39e03e`. Latest incremental review: `7679770e` (all three commits after `3d0bb684`).

- Plain HTTP links (`924810e`): enabled WebKit's web-content ATS exception on Mac and iOS. Both navigation delegates already use Ark's HTTPS-first preference and local-host rules.
- Save to Photos (`368e5d9`): added the iOS add-only Photos usage description for WebKit's image menu.
- Same-day releases (`7679770e`): Ark's What's New sheet, internal page and docs already use the same newest-first Markdown source. Ark has no date-based website generator to port.

- Ported edge-hover sidebar dismissal (`ec6ee4c`), Downloads file drags (`b8b6240`) and the YouTube Mix navigation fix (`900779a`).
- Adapted the Capture editor (`198204f`) to Ark’s existing area, visible-page and full-page capture paths. Little Ark (`4241dd1`) gained window-local navigation shortcuts and bounded cascading. Shared tabs (`a23c20a`) retain Ark’s per-window mirroring and support moving an ordinary Today tab to another existing window when mirroring is off.
- Hosted account sync and its production service configuration are deferred. This selective port does not advance the full review marker.

## Search

Current upstream marker: `ac1ecd3`.

## Search-Android

**Imported baseline** · [`4e075b4346be60b5d07c88f69389770bac1e8d19`](https://github.com/driceroland/Search-Android/commit/4e075b4346be60b5d07c88f69389770bac1e8d19) · 2026-12-05 UTC

Track [driceroland/Search-Android](https://github.com/driceroland/Search-Android) separately from Search for Apple. The Android marker records the source revision incorporated into [Ark Android](../../apps/ark-android/README.md). Device verification and feature parity are tracked separately.

### 2026-12-18 UTC · Initial import

- Imported the Kotlin and Compose app, System WebView integration, tab and pin management, adaptive sidebar, bookmarks, downloads, Search folder sync, four bundled page scripts and JVM tests. The [Office Commun MIT notice](../../apps/ark-android/app/src/main/assets/Search-Android-LICENSE.txt) ships in the APK.
- Changed the application ID and Kotlin package from `com.searchbrowser.android` to `app.vezham.ark`. Renamed the application, theme and WebView classes. Replaced product copy, shortcuts and settings credits. Omitted Search launcher artwork.
- Kept Gradle 8.10.2 and replaced the upstream wrapper with the matching official wrapper and a pinned distribution checksum. Nx runs the Gradle tasks from `apps/ark-android`.
- Ark requires explicit media permission decisions and isolated private WebViews. Locked private pages stay hidden when device authentication is unavailable. Location and private downloads are disabled. WebView dispatches phone, message, email and map links to other apps only after a user gesture. Preserve these changes when reviewing upstream browser and WebView changes.
- Folder sync stays opt-in and uses Search JSON. Ark adds write checks, failure reporting and debug diagnostics. Ark's Apple sync files and per-Space organization are outside this import.

**Verification** · Nx built the debug APK for `app.vezham.ark` version `0.1.0`. All 16 JVM tests passed, including four folder sync tests and three media permission tests. The APK signature verified. Its license and four page scripts matched the pinned source byte for byte.

Android lint reported zero errors and 13 warnings after moving the display cutout theme setting to API 28 and later. Eight warnings concern dependency versions. The others cover the target SDK, back navigation, picture-in-picture transitions, launcher artwork and the programmatic WebView constructor. [Device checks on the mini](../../apps/ark-android/README.md#testing-on-the-mini) are pending.

### Next review

Compare the [changes since the import](https://github.com/driceroland/Search-Android/compare/4e075b4346be60b5d07c88f69389770bac1e8d19...HEAD) before porting. Record the reviewed range, commits applied or skipped and why, local adaptations, license changes, and verification results. Keep the last full review marker in place for selective ports.
