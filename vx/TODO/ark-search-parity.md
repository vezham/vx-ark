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
| Page capture output (pages.capture, pages.capture.copyOnly) | Mac capture commands and mobile page menu; Save copied page captures to Downloads in Settings | Ark keeps its clipboard-only default. Opting in also writes the PNG to Downloads and lists the file. Private captures skip automatic saving. A shared-writer check verified the default, private exclusion, distinct files for simultaneous saves, exact PNG bytes and destination errors. In-app opt-in and download-list verification remain open. |
| Default page zoom (pageZoom) | Both Settings pages, Mac View menu and mobile Page Zoom menu | The pinned Search Preferences.zooms and Browser preference observer define the 50–300% range, host overrides and updates to live tabs. An isolated two-process Mac check covered persistence, the existing siteZoom format, reset, invalid defaults, private changes staying out of storage and WebKit viewport resizing. Check the live settings UI and restored pages on device. |
| Reader appearance (reader.follows) | Reader Appearance in Mac ReaderControls and the mobile Reader toolbar uses the local reader.appearance preference | Search SettingsIndex and Reader.swift’s ReaderLook describe an in-article choice. An isolated Mac WebKit check exercised light, dark and inherited dark appearance and retained the scroll offset across all three. In-app selection, relaunch and mobile touch verification remain open. |
| Translate Page and automatic language choices | Mac commands and iOS Page menu; PageTranslationSheet and BrowserCore/PageTranslation | Check installed and downloadable language pairs, changing documents and cross-origin frames on devices. |
| Gecko bookmarks, history and open tabs | Mac browser import reads places.sqlite and sessionstore for the selected profile | Verify imports from live profiles and compare remaining session and file formats. |
| Search JSON folder hierarchy validation | Mac SearchSpacesBackup.arkBackup caches validated ancestors | An optimized Mac harness converted a synthetic chain of 1,800 folders in a median 11.3 ms, previously 228.0 ms (nine conversions per version, alternating binaries). Both rejected a cycle. Time excludes file reading and UI. |
| Today tab groups (note.groups) | Search Spaces JSON import on Mac; Tab Group menu on both clients; local snapshot, portable Space JSON and HTML export | Group identity and members passed a direct-data round trip. Search removes groups when their last tab leaves, and its exporter includes only groups referenced by exported tabs (Browser.removeEmptyGroup and SpacesExport.gather at the pinned revision). Ark’s editor passed direct checks for group naming, colour, stale edits and legacy JSON. [Mac editor preview](../../preview/ark/mac/features/today-group-editor.png). Mac has a per-window fold control. An isolated check covered the background representative, active member, split representative, equal names with distinct IDs, expansion and preserved tab order. Mobile has Collapse Group and Expand Group in the tab context menu for the gallery and sidebar. A direct model check covered selection, equal group names, both active split panes and expansion. Fold state is per session. Touch-menu and pointer interactions, reorder with a folded group, and restoration across launches remain open. |
| Space gradients (note.spaceGradient) | Mac Space theme editor and iOS Settings → Spaces → Edit Gradient; Search JSON import on Mac | Direct-data checks covered two client storage paths (snapshot and sync projection), the all-Spaces backup and missing or invalid gradient fallback. Live edits and cross-device transfer need runtime checks. |
| All-Spaces bookmarks HTML export | Mac File menu and iOS Settings → Spaces use SpaceLinkArchive.bookmarksHTML | A Mac direct-file round trip exercised the shared implementation. Chrome for Testing 156.0.8078.4 imported the same file through its bookmark manager and returned both expected URLs, the decoded title and both folder paths. The mobile Files picker remains unverified. |
| Bookmarks HTML import | Import Space Links or Bookmarks in Mac commands and iOS Settings; SpaceLinkArchive | Search BookmarksFile.parse flattens the top bookmarks bar. Ark counts its three supported named folder levels independently of that wrapper. A 3,000-link file through SpaceLinkArchive(contentsOf:) preserved the deepest supported parent, the final URL and mixed numeric, nested and uppercase hex escapes. Median file read, parse and validation time decreased from 180 ms to 146 ms across seven alternating runs per build on the same Mac. Both pickers now read and parse the selected file off the main actor. A 5 ms main-actor timer fired 25 times during the same file import. The mobile Files picker and third-party export fixtures still need runtime checks. |
| Background link loading and recent-tab switcher options | Mac General Settings, Library.openInNewTab and Browser.controlTab | Search Browser.switcherRow keeps the current pin when other pins are excluded. An isolated two-window Mac check verified that rule, background-link priority after a round trip between Spaces, and the forward Control-Tab command leaving the other window’s selection intact. Search represents split partners together. Ark verified one Recent Tabs entry for a four-pane split, reopening with the remembered pane focused, an eligible fallback when pins are excluded, and separate available tabs when another window owns a pinned pane. Like Search TabSwitcher.step and commit, Ark activates the highlighted tab when Control is released. An isolated AppKit event check routed Tab into the Mac command handler and verified forward and reverse cycling, Escape, modifier release, and the intermediate tab’s unchanged activity timestamp. The same build passed the two-window and four-pane checks. The built Debug app received Control-Tab and modifier release through its browser window. It highlighted the previous tab and selected it on release. Search Little.step cycles small windows in opening order. Three Ark Link Preview windows verified Next/Previous Tab routing, wraparound and closing the middle window with the main tab unchanged. Search TabSwitcher.step starts with main tabs or small windows depending on the originating window. The Ark Debug app verified Control-Tab from Link Preview to the current main tab, Control-Shift-Tab back, and Escape preserving the preview. A separate check verified that named and private previews stay out of a standard-profile list and closing the highlighted preview leaves the main selection intact. |
| Prefer HTTPS (privacy.httpsFirst) | Both privacy settings and the main-frame navigation delegates in TabSession and WebKitPage | WebKit handles HTTP fallback. Local names and IP addresses are exempt. |
| Clear history, cookies and cache (clear.history, clear.cookies, clear.cache) | Mac Settings → Privacy → Library.clearHistory/clearWebsiteData/clearCache; iOS Settings → BrowserState+Library | Both platforms expose separate operations. |
| Advertising click IDs (privacy.clickIDs) | Mac TabController and iOS TabSession → LinkCleaner.cleanNavigation | Both strip ad click identifiers in private tabs even with full cleaning off. Signed queries remain intact. |
| Motion and power (motion.light, motion.instant) | Mac General settings → Motion and Library.unloadIdlePages | System Reduce Motion remains effective. Confirm power and thermal transitions on hardware. |
| Search downloads, as described in the upstream README | Mac DownloadsPanel and iOS DownloadsView filter by name or source host | Confirm Finder and Quick Look operations on filtered lists. |
| Keep selected sites awake | Tab menus on both platforms → BrowserSettings.keepsAwake, Library.unloadIdlePages, WebViewPool and archive filters | Private choices are scoped to each tab. The pinned Search preference is always enabled and its settings entry is informational. |
| Download folder and controls | Mac General settings → WebKitEngine.rememberDownloadsDirectory; per-file directory choice in WKDownload delegate; sidebar visibility and ScreenshotMonitor | The Mac chooser exposes the suggested name in an editable field. A WKDownload fixture used simulated accept and cancel responses. It verified the renamed file’s bytes, original-file preservation on collision, the finished filename and cancelled status. Interactive confirmation of the real picker remains open. Search also offers explicit replacement and extension-requested subfolders; Ark numbers collisions and uses the filename only. Mobile destination controls remain open. |
| Downloads presentation (downloads.open) | Mac General settings, sidebar button, keyboard shortcut, menu and completion notification | An isolated window using the built Ark library verified command routing, default side-panel behavior, a visible AppKit popover opening and dismissing, and reuse of a native tab with the shared download list. [Downloads tab preview](../../preview/ark/mac/features/downloads-tab.png). Four WebKit downloads verified the saved bytes, all three completion presentations, and the Show action with Notes already open. A saved page capture appeared above the downloads. The physical keyboard shortcut still needs a check. |
| Alternate search engine (search.shift) | Mac General settings and CommandField in the command bar | At the pinned revision, Browser.submitToShiftEngine consumes the shortcut even for an invalid template. An isolated Mac command-bar window received AppKit Shift-Return events with an inline suffix selected. An invalid custom URL kept the field open and showed a settings hint. After correcting the template, the new tab URL contained only the typed prefix. |
| News and beta signup | Ark settings on both platforms, configured by `signupUrl` in `apps/ark/vx.deploy.yaml` | The reserved `.invalid` placeholder displays Coming soon. Supply a published Ark signup page to activate it. |

## Completion checklist

- [ ] Reconcile the pinned settings index against reachable Ark controls. The upstream file has 194 entries with a group, including informational rows and developer tools. This count is an inventory aid, not a parity percentage.
- [ ] Cross-check the README, menu commands, tab and site menus, import formats and extension compatibility against their implementations. These include behaviors without a Settings entry.
- [ ] Cover browsing, sidebar and tab lifecycle, Spaces and profiles, downloads, bookmarks, reading, media, accessibility, privacy, platform password and passkey integrations, updates and continuity.
- [ ] Record which desktop-only integrations apply on macOS and which shared behaviors have an iOS entry point.
- [ ] Resolve every applicable implementation gap and record explicit external dependencies before declaring completion.

## Settings inventory for reconciliation

The pinned settings index declares 194 grouped entries. The table includes informational entries because several point to actions available only in menus. The developer section is listed so that inspector exclusions remain visible. An identifier records inventory, not implementation.

| Upstream group | Identifiers |
| --- | --- |
| Your browser | `general.default`, `mail.webmail`, `mail.default`, `general.import`, `general.exportSpaces`, `quit.confirm` |
| Sync and other devices | `icloud`, `icloud.erase`, `handoff`, `sync` |
| Downloads | `downloads.folder`, `downloads.ask`, `downloads.extras`, `downloads.button`, `downloads.screenshots`, `downloads.open` |
| Home background | `home.theme` |
| Light and dark | `look`, `pages.dusk` |
| Window | `tabs.layout`, `sidebar.hides`, `window.column`, `sidebar.slides`, `sidebar.foldIcons`, `fold.loadingLine`, `layout.cards`, `layout.cardsFullScreen`, `window.top`, `toolbar.left`, `tabs.compact`, `address.shown`, `address.width`, `address.place`, `scrollbars.fade`, `window.glass`, `window.glass.style`, `window.glass.clear`, `window.glass.grain` |
| Tabs | `tabs.liquid`, `sidebar.roomy`, `sidebar.doorsUp`, `buttons.shown`, `helm.shown`, `foot.shown`, `sidebar.foldButton`, `sidebar.narrowIcons`, `sidebar.player`, `glyph`, `tabs.highContrast`, `tabs.pinCounts`, `bookmarks.bar`, `bookmarks.side`, `bookmarks.extras`, `bookmarks.iconsOnly`, `bookmarks.newTabOnly` |
| Motion | `motion.light`, `motion.extras`, `motion.downloads`, `motion.instant` |
| New tabs | `tabs.newPlace`, `tabs.frontBeside`, `home.grid`, `home.tiles`, `tabs.lazy`, `tabs.popupWindows` |
| Closing and switching | `tabs.newAfterLast`, `tabs.keepWindow`, `tabs.closeGoesBack`, `tabs.swipeBackCloses`, `tabs.undoReopens`, `tabs.switcher`, `tabs.switcherBehindFirst`, `tabs.switcherLeavesOutPins` |
| Memory | `tabs.sleep`, `tabs.sleep.dim`, `tabs.close.after` |
| In the tab bar | `tabs.marks`, `tabs.shortcuts`, `tabs.address`, `tabs.click`, `tabs.clickKeepsName`, `tabs.clickRenames` |
| Windows | `tabs.mirror` |
| Searching | `search.engine`, `search.shift`, `search.suggest`, `field.top`, `search.keywords` |
| Links | `links.little`, `links.little.tabs` |
| Reading mode | `reader.follows` |
| Video | `float.style`, `float.own`, `float.minimize`, `meet.pip`, `media.click`, `video.keys`, `fullscreen.extras`, `fullscreen.escapeTwice`, `fullscreen.keepsWindow` |
| Pages | `translate.target`, `pageZoom`, `pages.capture`, `pages.extras`, `pages.capture.copyOnly`, `hiding.shapes`, `sites.styles`, `pages.120`, `autocorrect`, `inlinePredictions` |
| Coming from Arc? | `arc.setup`, `arc.import` |
| Spaces and profiles | `spaces`, `spaces.extras`, `spaces.commandNumbers`, `spaces.buttons`, `profiles`, `profiles.oneWindow`, `spaces.links`, `links.ask` |
| Pins | `pins.keep`, `pins.list`, `pins.preview`, `pins.folders`, `pins.clicks`, `pins.folderPeek`, `pins.commandNewTab`, `pins.linksNewTab` |
| Opening and starting | `newtab.floating`, `field.extras`, `field.window`, `newtab.recent`, `newtab.arc`, `commandbar`, `news.note`, `start.fresh` |
| Your passwords | `passwords.open`, `passwords.save`, `passwords.fill`, `passwords.fill.prove`, `passkeys` |
| Apple Passwords | `passwords.apple` |
| Filling in forms | `contacts.fill` |
| Blocking | `shield`, `sites.keep`, `privacy.clickIDs`, `privacy.gpc`, `privacy.httpsFirst` |
| Site permissions | `notifications.ask`, `privacy.forget` |
| Clear | `clear.history`, `clear.cookies`, `clear.cache` |
| Mouse and trackpad | `links.peek`, `peek.split`, `links.peek.stays`, `links.optionSplit`, `split.controls`, `mouse.habits`, `keys.backspaceBack`, `autoscroll`, `wheel.smooth`, `swipe.history` |
| From any app | `launcher.on`, `launcher.key`, `launcher.little` |
| Updates | `updates.version`, `updates.auto`, `updates.notice`, `about.feedback`, `about.notes` |
| News by email | `news.updates`, `news.iphone` |
| Installed | `extensions.sites`, `extensions.safariApps` |
| Informational entries | `note.split`, `note.groups`, `note.panel`, `note.translate`, `note.awake`, `note.sitesearch`, `note.spaceGradient`, `note.sharedpins`, `note.pinback`, `note.switcher`, `note.links`, `note.flick` |
| Inspectors and developer section | `inspector.colors`, `inspector.chrome`, `inspector.dark`, `devtools`, `developer.local`, `bench`, `agents` |
