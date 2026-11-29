# Ark upstream intake — November 28, 2026

## November 29 · Ark 1.0.3

Local Search tag `v1.0.22` (`b1a13cb8`), incoming head `ac1ecd3`. Nine commits follow the previous intake at `ff2a51f`. Ark 1.0.3 built successfully with Nx for macOS Debug and generic iOS Simulator Debug. No tests or runtime checks were run for this checkpoint.

| Search | Ark disposition |
| --- | --- |
| `193c923` | Upstream fixes a WebKit permission-state override. Ark delegates camera and microphone requests to its existing consent path and does not install that override. Meet compatibility remains unverified. |
| `849e988` | Mac floating player updates video layout after its window settles. |
| `1685c05` | Mac extension side panels suppress automatic WebKit focus when available. Removed a duplicate initial navigation. |
| `64cb682` | Mac and iOS offer cache-only clearing for regular profiles and the shared URL cache. |
| `ba554f4` | Mac link previews open on the pointer’s screen and remember their frame. Opt-in ⇧⌘Space opens a nonactivating address field and routes submitted URLs and searches using Ark’s existing external-link preferences. Ark 1.0.5 adds local inline URL completion and a configurable global shortcut. With an ordinary Ark window in front, Ark releases the shortcut unless preview-window routing is enabled. |
| `c76a987`, `ac1ecd3` | Mac returns to the playing fullscreen window when reselecting its tab or landing on its placeholder via keyboard or Space navigation. |
| `cc88ef4`, `64f34d1` | Upstream visibility and back-navigation test probes only. |

Earlier items ported in this batch include a per-site keep-awake choice and opt-in Return-to-top-place (`51e206d`) on Mac and iOS. CloudKit/folder bridging still needs an Ark transport and provisioned iCloud container. Search’s downloadable developer tools depend on its native Mac plugin API and signed feed. No comparison-table rating advances from a build alone.

At intake, Search's local `origin/main` was `cdb0e99`, 62 commits ahead of the pinned checkout
`c92ea7c`. These are local refs; no network fetch or
upstream checkout was performed. All 62 commits now have an initial disposition;
this is not full integration or validation. Several commits need deeper feature
review, implementation or runtime checks, and the pinned sync baseline has not
advanced.

On November 29, Search's local `origin/main` was observed at `ff2a51f`, three
commits beyond `cdb0e99`: `73aca2f`, `313bd29` and `ff2a51f`. These additional
commits have now had an initial source review, described below. No fetch was performed.

| New Search reference | Disposition and remaining work |
| --- | --- |
| `73aca2f` | Restores Search-specific saved choices for switches retired by `fafc947` and exposes those choices in its Advanced settings. Ark has its own preference keys and defaults, including existing new-tab, pinned-link and loading-line choices; Search's migration must not be applied to Ark's preferences. The individual feature comparison from `fafc947` remains open. |
| `313bd29` | Allows Search's existing CloudKit and folder engines to run together, with a Mac bridging them. Ark currently has a shared-folder transport, including folders on iCloud Drive, but no equivalent CloudKit sync engine. Removing Search's mutual-exclusion checks cannot provide this capability in Ark. A CloudKit transport and safe bridge would need their own implementation and convergence checks; multi-client folder sync also remains unverified. |
| `ff2a51f` | Makes Command-L edit Search's visible address field in place. Ark's address-pill click and Open Location shortcut both open its existing command bar; it does not have Search's inline field. A visible in-place field and the Arc interaction comparison remain open for the later UI/UX pass. |

These are source-review dispositions, not claims of integration or runtime parity.

| Reference | Initial finding | Status |
| --- | --- | --- |
| Search `16fd7dc468e6f48612e379ff8fec9ddcc0b74576` | Treats `.lan`, `.home`, `.home.arpa`, `.localdomain` and `.internal` as local names for typed URLs and HTTPS-first behavior. Ark's shared URL normalizer recognizes those suffixes with domain boundaries; explicit schemes retain the existing handling. | Partially adapted. The existing BrowserKit Swift suite passes with added cases for these suffixes, ports, queries, a non-local boundary and explicit HTTPS. WebKit's separate `upgradeKnownHostsToHTTPS` behavior and actual local-network loading still require verification. |
| Search `3d932971a3d50383c2430d054e6fcdd006366c41` | Prevents a WebKit data-store removal crash when no WebKit object has initialized its run loop. | Reviewed: Ark's production removal goes through `WebKitEngine`, whose initializer creates default and nonpersistent data stores before removal can be called. No equivalent uninitialized production path was found. Source review only; no fresh-process crash reproduction was run. |
| Search `05d846f` | Moves five tab subscriptions from the window to the tab to avoid accumulating listeners after closing or moving tabs. | Reviewed: the examined Ark Mac state and BrowserCore sources do not use Search's Combine sink/bag pattern, and `WebKitPage.close()` clears its WebKit observations. No matching direct port identified. This source review does not prove Ark's full tab lifecycle is leak-free; churn and moved-tab memory behavior remain unmeasured. |
| Search `b9ae2fe` | Avoids installing a read-only `navigator.vendor` on extension workers, which can stop strict module workers that assign it. | Adapted in Ark's extension compatibility script: the vendor override now applies only to pages. A JavaScript mock verified strict worker assignment, page vendor and the Chrome user-agent marker; actual WebKit worker and extension startup still need verification. Committed in Ark `59a6f879`. |
| Search `3daf985` | Retains globals before MetaMask's sandbox removes them, and protects the worker's WebKit `browser` object. | Partially adapted: Ark's IndexedDB CryptoKey guard captures its constructors before extension code starts; a JavaScript mock verified it after those globals were removed. Ark now also captures its original `chrome` reference, URL, Blob, DOMException and base64 functions used later by compatibility callbacks. Syntax checked only for these later changes. Capturing the reference does not protect WebKit's own event delivery if an extension removes `browser`: Search's prototype workaround changes global semantics and needs live WebKit compatibility checks before adoption. MetaMask and actual WebKit behavior remain unverified. Committed in Ark `59a6f879`. |
| Search `5419ed7` | Repairs a WebKit rendering issue for iframes that load hidden and are shown at a non-default page zoom. | Adapted as an isolated per-frame script that requests a restyle after a hidden frame becomes visible. A JavaScript DOM mock checked stylesheet restoration; an isolated Mac WebKit fixture measured the expected width in a cross-origin frame at 120% and 80% after reveal. A disabled-workaround control, surrounding-page resize, real sites and overhead remain unverified. Report: `/private/tmp/ark-frame-zoom-20261128/report.txt`. |
| Search `c25a01d` | Keeps prior site-search suggestions separate for shortcuts on different ports. | Reviewed: Ark resolves shortcut keywords to URLs but the examined command-bar and shared shortcut paths do not implement Search's shortcut-specific past-search suggestion cache. No equivalent cache fix was ported. General history suggestions and separation across ports remain unverified. |
| Search `eca0f3e` | Marks the decrypted, WAL-merged Dia sidebar snapshot as a standalone SQLite database so it can be opened without a separate WAL. | Adapted in Ark after authenticated WAL merge and header validation. Committed in Ark `59a6f879`; not yet tested with a WAL-mode encrypted fixture or real Dia data. |
| Search `956e5cc` | Splits oversized bookmark records for its CloudKit sync transport and reports failed records. | Reviewed: Ark's shared browser sync currently uses a folder transport, which can reside on iCloud Drive; no equivalent CloudKit record or Search bookmark format was found. Do not copy Search's record scheme into Ark's transport. Large Ark sync files and errors remain unverified. |
| Search `e5ea74d` | Prevents a stale WebKit fullscreen placeholder after closing or switching away from a fullscreen page. | Reviewed: Search's fix is tied to its `StageView` ownership and placeholder lifecycle. Ark uses a different SwiftUI/AppKit `PageHost` and clears its WebKit page on close; no equivalent placeholder cleanup was found in the examined path. Do not copy the Search stage implementation directly. Ark's fullscreen tab-close and switch behavior remain unverified and may need an Ark-specific fix. |
| Search `366f0bf` | Lets an extension's new-tab page keep focus when it focuses its own search field. | Adapted for Mac with a request-scoped watch that yields only an empty automatic command bar on the same extension tab; editing or a later explicit command cancels the watch. Isolated unpacked-extension fixtures verified a focused input receives the page focus, a page without focus retains the bar, and text entered before delayed page focus remains in the bar. Explicit reopen, shadow-root and real extensions remain unverified. Reports: `/private/tmp/ark-newtab-focus-check-20261128/report.txt` and `/private/tmp/ark-newtab-typed-check-20261128/report.txt`. |
| Search `9d1f1cb` | Avoids offering a duplicate Safari-app extension when a store copy is installed, and warns before adding the reverse duplicate. | Reviewed: Ark already skips a Safari copy at load when its normalized name matches a loaded unpacked extension and has a Safari-match indicator in the Library. Search's matching and install-warning behavior differ; duplicate detection in both installation orders and similarly named extensions remains unverified. No direct port. |
| Search `4162a84` | Gives the browser's configured reload shortcut precedence when a page consumes the same key. | Adapted in Ark's local key monitor for the active WebKit page, respecting the configured shortcut and leaving native controls alone. Committed in Ark `59a6f879` and unverified in a running app; check page interception, customization, splits, and disabled/unassigned shortcuts. |
| Search `68d32c1` | Removes an idle regular blank when the private shortcut reopens Search's last closed window. | Reviewed: Ark unregisters closed windows and, with no active browser, queues a private-tab request for a new window; its initializer handles that request before regular selection restoration. Search's closed-window cleanup does not directly apply. Verify the actual shortcut, restored tabs and any typed draft in a running Ark before marking the behavior complete. |
| Search `ca4bb35` | Moves sleeping-tab JPEGs from memory to temporary files, keeping private pictures in memory. | Reviewed: Ark Mac's examined unload path retains WebKit interaction and scroll state rather than Search's sleeping JPEG object; this specific storage change has no direct Mac port. Ark iOS separately retains thumbnail images in memory and saves non-private thumbnails to disk, so its memory behavior remains a potential independent optimization. Measure sleeping-tab memory and wake behavior before changing either platform; preserve private browsing. |
| Search `970d1f7` | Changes the default of Search's own 120 Hz page mode to off after observed stuttering. | Reviewed: no corresponding page-frame-rate setting or `FrameRate` implementation was found in the examined Ark Mac and shared engine sources. Do not impose Search's default on WebKit without an equivalent implementation or Ark performance measurements. |
| Search `f272e75` | Adds a Settings action to request macOS passkey access for Search's own passkey implementation. | Reviewed: Ark's WebKit engine advertises passkeys only when the app reports the browser entitlement; the examined Ark sources have no Search-style passkey manager or Settings access action. Search's action alone is not a complete port. Entitlement, WebKit passkey behavior and whether an Ark-specific authorization flow is needed remain unverified. |
| Search `c3e63a1` | Makes word and line deletion remove typed text as well as a selected inline address completion. | Adapted in Ark's Mac command-field delegate, scoped to an exact active completion selection. An isolated AppKit field/coordinator fixture verified word and line deletion with `git` completed to `github.com`, plus ordinary selection fallback. Unicode, physical keyboard dispatch and suggestion races remain unverified. Report: `/private/tmp/ark-inline-delete-20261128/report.txt`. |
| Search `5673f7a` | Routes Paste to the focused Settings field editor when Search's keyboard handler intercepts the shortcut. | Reviewed: Ark's app key monitor returns before handling events in Settings and sheets, so Search's interception fix is not directly applicable. Paste in Ark Settings and other native fields remains unverified at runtime. |
| Search `a4b9d52` | Reduces navigation work by isolating its recent-history menu observation and coalescing window title updates. | Reviewed: this addresses Search's `ObservableObject` invalidation and window-title view; Ark uses different state and command-menu paths. No matching direct port identified. Profile Ark navigation and menu updates under a large tab/history workload before asserting an improvement or changing scheduling. |
| Search `056958d` | Lists every background sounding tab across spaces in its sidebar player. | Adapted for Mac with a sidebar list of sounding tabs, pause/resume and mute controls, separated between private and regular Spaces. A local fixture checked HTML-audio pause, resume, rapid transitions, selection handoff and new-document playback; a Web Audio context stopped and resumed in the same fixture. It invoked actions directly with test-only autoplay. Physical controls, real sites, multiple frames, other navigation paths, audible output and private-side behavior remain unverified. Previews: `preview/ark/mac/features/background-audio-list.png` and `preview/ark/mac/features/background-audio-paused.png`. |
| Search `77a6863` | Keeps media keys with the last paused tab while Search is active, then releases them when it leaves the foreground. | Reviewed: Search's fix depends on its existing quiet-tab muting and media-key keeper. No equivalent keeper was found in the examined Ark Mac state. Media key ownership across pause, tab changes and backgrounding is unverified; copying Search's muting without its lifecycle could alter audio unexpectedly. |
| Search `b609208` | Makes a grouped tab's close button close it in one click while retaining separate pinned-tab behavior. | Reviewed: Ark's row button calls `browser.close(tab)` and the shared Library close path removes an unpinned tab from Today while unloading a pin. Search's group-specific action is not a direct port. Verify grouped, pinned and split tabs through the UI before claiming parity. |
| Search `dbfce6a` | Recomputes its resize-edge hover after a drag ends outside the edge. | Reviewed: Ark's Mac columns use an AppKit `NSSplitView` divider and live-resize path rather than Search's SwiftUI edge cursor and hover pill. No equivalent Search view to patch was found. Check Ark's divider hover after release in a running app. |
| Search `4c7cd29` | Adds a sound/mute indicator and control on pinned squares. | Adapted for Mac: live audio state is mirrored onto tabs and a speaker control appears on tab rows and matching-profile favourite tiles. Isolated local WebKit fixtures verified mute-bit toggling with other bits unchanged and mute restoration after page unload. The control uses private WebKit selectors and is disabled when unavailable. Actual sound output, calls, sleeping-tab UI, shadow DOM/Web Audio, multiple matching favourites and physical pointer interactions remain unverified. Reports: `/private/tmp/ark-tab-audio-check-20261128/report.txt`, `/private/tmp/ark-audio-sleep-20261128/report.txt`. |
| Search `1d0cca0` | Lets page controls receive pointer events in the hidden-sidebar reveal band. | Ark's hidden sidebar uses a 28-point transparent, hit-testable SwiftUI hover strip over the page. An experimental pass-through observer was removed after synthetic pointer checks were inconclusive: direct dispatch crashed the fixture, while system-posted events reached neither its button nor the edge reveal, though the page was the hit target. Verify actual hover, click, drag and reveal before adopting an Ark-specific fix. Reports: `/private/tmp/ark-sidebar-edge-trace-20261128/report.txt`, `/private/tmp/ark-sidebar-edge-cgevent-20261128/report.txt`. |
| Search `b5017ca` | Corrects WebKit subview rounding when Search's animated Peek scales into place. | Reviewed: Ark's Glance hosts an engine page in a different SwiftUI overlay, with no corresponding Search `PageView` override found. Check text sharpness at different backing scales and during opening before applying a WebKit subview geometry workaround. |
| Search `5a689f1` | Enlarges and clarifies its tab-drag split target zones. | Reviewed: this change is tied to Search's tab-drag target and preview code. An equivalent tab-to-page drop path was not found in the examined Ark views; determine whether it is a missing feature and compare the interaction with Arc before adapting the zones. |
| Search `0984dbf` | Gives standalone image documents a dark background. | Reviewed: no equivalent image-only backdrop script was identified in the examined Ark paths. This is a presentation difference; test image and SVG documents and agree with Ark's eventual visual treatment before adopting Search's unconditional dark styling. |
| Search `95a16ef` | Reports CloudKit account conditions, retries unreachable accounts with backoff, and names the synced profile. | Reviewed: Ark uses a user-selected shared folder, exposes sync failures and a Sync Now action, and schedules sync after local saves. Search's CloudKit account states and profile contract do not map to this transport. No timed retry after a folder sync failure was found in the examined path; verify recovery, concurrent saves and folder permissions, then add transport-appropriate retry if needed. |
| Search `fdc3d95` | Debounces settings search results and caches its settings search index. | Reviewed: no equivalent settings-finder/index was found in Ark's examined Settings view. Search's optimization cannot be applied directly; a settings search itself remains to be assessed, and input latency should be measured if implemented. |
| Search `0c234ba`, `71b28a7`, `432e4a9` | Fix timing and cleanup in Search's existing tests. | Reviewed the changed paths: test-only changes to Search's own fixtures. No production code to port. Their lessons inform later Ark verification, but Ark's PDF export, fullscreen, wake and pin tests have not been verified by this review. |
| Search `e1e383f`, `2cb0497` | Add Search-specific performance probes and configurable helper timing for an Apple Passwords test. | Reviewed changed paths and helper diff. The probes depend on Search's harness, and the timing injection serves its own helper; neither directly verifies or fixes Ark. Ark still needs its own measured performance evidence and password integration assessment. |
| Search `b1a13cb`, `1a509ce` | Prepare Search 1.0.22 and merge the release branch. | Reviewed the first-parent changes: Search release notes, version metadata, What's New and a Search DevTools package version bump. The merge repeats release changes; do not copy Search branding or version. The package version bump alone does not establish DevTools implementation parity. |
| Search `f007c2a` | Corrects Search's CloudKit space-order contract and its test. | Reviewed the contract diff: Ark uses its own shared-folder sync format rather than Search's CloudKit records. The documented first-space rule is not a direct port. Ark's own cross-device deletion and fallback still require verification. |
| Search `2a2c0eb` | Pins several selected unpinned tabs from the Tab menu. | Adapted for Mac: Command/Shift selection of Today rows feeds the Tab menu, shortcut and row context menu. The bulk action requires ordinary web tabs and excludes split panes; an isolated state fixture verified selection, pin order, Shift range, clearing and private exclusion. Physical input, menu dispatch, split behavior and cross-window selection remain unverified. Report: `/private/tmp/ark-bulk-pin-check2-20261128/report.txt`. |
| Search `c11687b`, `d68a213` | Distinguish wheel notches, smoothed wheels, trackpads and tablet pen gestures for switching Spaces. | Reviewed: no matching Search-style sidebar wheel/pen handler was found in the examined Ark Mac sources. Ark's Space gesture support and hardware behavior remain to be measured; porting the accumulator alone would not provide the event routing. |
| Search `3728cde` | Makes the sidebar context-menu title match the action when the sidebar is temporarily revealed. | Reviewed: Ark's command bar already derives Show/Hide Sidebar from `isSidebarDocked`; the examined Search context menu is not shared with Ark. Check Ark's sidebar context menu and temporary reveal at runtime. |
| Search `b9bd9c2` | Adds a hover preview of folded pin-folder contents. | Adapted for Mac using Ark's folder model: hovering an ordinary collapsed folder shows its direct pins by recency. An isolated Mac fixture opened the popover with a system-posted hover and kept it open when the pointer entered. A synthetic click did not select its intended row; event delivery and coordinates were not established. Selection, dismissal, dragging and comparison with Arc remain unverified. Preview: `preview/ark/mac/features/collapsed-folder-preview.png`. |
| Search `5ddcd55` | Extends Search's Apple Passwords code-field heuristics to more languages and carefully constrained unlabeled fields. | Reviewed: no corresponding Search-style Passwords form relay or code classification was found in the examined Ark sources. Copying the regex alone would not add the integration. Assess entitlement, credential provider and host-scoped handling before implementing; sign-in behavior and false positives remain unverified. |
| Search `46f2941` | Defaults Search's custom mouse-wheel smoothing off after upstream CPU and GPU observations. | Reviewed: no matching Search `WheelGlide` implementation or setting was found in the examined Ark Mac sources. Search's measurements do not establish Ark performance; measure Ark's own scrolling before making a change. |

| Search `412627b`, `38a9e70`, `2e3d64f`, `7feb686`, `cdb0e99` | Iterate on Search's post-update card, release highlights and opt-out. | Reviewed changed paths and the final preference/eligibility diff: these depend on Search's release content, onboarding and update-note state. Ark has its own updater settings; its release-notes and opt-out behavior remain to be assessed independently. Do not copy Search branding or the email signup. |
| Search `fafc947` | Reorganizes Settings, makes several switches built-in, and removes some Search features. | Reviewed upstream changelog and changed files: this is more than a layout change. Do not delete Ark features or force Search defaults. Compare the listed behaviors with Ark's own implementations and preferences individually during the feature audit; no parity claim follows from this classification. |
| Search `1ffaa67`, `c972505` | Reword Search settings-index labels and animate its settings section selection. | Reviewed changed paths: these target Search's own settings index and view. Ark uses different Settings sections; wording and animation belong in the later Arc-referenced UI review. No direct port. |

| Search `877edea` | Carries a bookmarks-bar icons-only setting into Search's sidebar. | Reviewed upstream changelog and changed components: it depends on Search's bookmarks bar and its layout preference. Ark's favorites and pin folders use different views; assess the requested layout during the Arc sidebar review. |
| Search `444a16e`, `34ea770`, `7f8a5fb`, `afcefb4` | Adjust pin tile sizing and hover, sleeping grouped-row hover and Space footer clipping. | Reviewed upstream change descriptions and footer implementation. These target Search's sidebar views and their settings. Ark uses its own sidebar and footer; compare size, hover and Space name clipping with Arc at runtime before changing them. No visual parity is claimed. |
| Search `96828be` | Clarifies the location of Search's always-visible address setting and search terms. | Reviewed changed paths: Search settings-index text only. Ark's address placement and settings are separate; check the Address bar comparison row during UI verification. |
| Search `060d406` | Adds an optional page-top address toolbar and extension actions. | Reviewed upstream changelog and changed components: Ark places its address and extension actions in the sidebar and has a different page host. A selectable page-top toolbar is an open feature assessment, not a direct copy of Search's SwiftUI layout; compare with Arc. |
| Search `221e0ba` | Restores a preference for Search's page loading line and defaults it off. | Adapted for Mac with an Appearance switch controlling Ark's shared page, split, Glance and preview-window loading line. Ark keeps its existing on-by-default behavior. An isolated SwiftUI rendering fixture verified off and on changes on a loading line; actual Settings interaction and all window types remain unverified. Report: `/private/tmp/ark-loading-line-check-20261128/report.txt`. |

For `366f0bf`, the watch is tied to the new tab and a unique request; a command
field edit or later explicit command invalidates it. The local WebKit fixtures
cover basic focused, unfocused and already-typed behavior; explicit reopen,
shadow DOM and production extension timing still need verification.

The hostname extraction also stops at a query or fragment. The normalizer suite
checks ports, queries and a suffix boundary; fragment cases and actual navigation
still need verification.

Ark sets WebKit's `upgradeKnownHostsToHTTPS` globally in `WebKitEngine`, whereas
Search's `HTTPSFirst.local` exemption applies to Search's own policy path. The
examined Ark sources have no corresponding per-host HTTPS-first decision to patch.
Do not disable the global WebKit upgrade based on inference: verify a local HTTP
server and a previously HTTPS-known local hostname in the actual app, then choose
an engine-level solution if WebKit upgrades them.

The Dia importer already also normalizes these SQLite header bytes in its
in-memory deserialization copy. The upstream adaptation moves the standalone
snapshot invariant earlier into `decrypt`; neither source inspection nor the
existing non-WAL fixture establishes that a real encrypted WAL import works.

For `c3e63a1`, the Mac command field reports edits to `CommandBarModel`, which
cancels the previous suggestion task and passes an insertion flag to the next
request. The new handler checks the exact inline-tail range before invoking the
two AppKit deletion actions. Source inspection does not establish notification
ordering or prove that a completion cannot reappear between those actions; those
remain part of the focused runtime check.

For `4162a84`, a click in a split's page host calls `focusSplitPane`, and
`currentTab` determines both the page matched by the key monitor and the target
of `reload()`. The monitor checks the existing controller rather than creating
one and uses the configured shortcut store. Source review does not prove focus
ordering for keyboard navigation, reader mode, or all split interactions; the
live checks remain open.

The private-extension isolation gap is not confined to Ark's excluded external
message wrapper: `WebKitEngine` attaches the same extension controller to its
standard and ephemeral configurations, while each loaded context carries its
own `hasAccessToPrivateData` flag. The existing direct-WebKit fixture showed a
message reaching a context with that flag off. A fix must cover WebKit's direct
route as well as the wrapper, preserve opt-in for allowed extensions, and handle
grant changes for already-open private pages. Replacing the private controller
or removing all private extension access without those checks would not prove
the intended per-extension behavior.

For `4c7cd29`, Ark follows Search in using WebKit's private
`_mediaMutedState` and `_setPageMuted:` selectors while preserving the other
capture bits. The public SDK headers examined here offer pausing or suspending
playback, not equivalent output muting. Selector availability and distribution
compatibility need ongoing assessment; unsupported engines expose the indicator
without pretending the mute action succeeded.

For `5419ed7`, an isolated Ark fixture now measures a fixed-width hidden
cross-origin frame after reveal above and below 100% zoom, as Search's fixture
does. The expected geometry passed with the workaround enabled. Comparing with
the workaround disabled and checking that the surrounding page is not resized
remain open.

Review the remaining commits in `c92ea7c..cdb0e99` against Ark, record their
dispositions and validation, and update the feature matrix where appropriate.

## Incoming commit inventory

This records initial dispositions; follow-up work and validation remain open as
described above. An initial review is not proof of feature parity.

| Commit | Subject | Status |
| --- | --- | --- |
| `95a16ef4e4a369ed7c70c9d2fc5cc5ec58d91b5c` | Sync with iCloud says why it isn't syncing, retries, and names the profile that syncs (idea 1330) | Reviewed; recovery verification pending; see above |
| `4c7cd298e78f6327d68f93f43747a396f42e9cf5` | Pinned squares wear a speaker when their page plays sound (idea 1328) | Adapted; local fixture passed, further checks open; see above |
| `a4b9d52407f13a7b89dbba573fc2f5a1a40a976c` | Links, forms and pushState cost the window less (idea 1327) | Reviewed; profiling pending; see above |
| `056958d08d6318ce4409ddfb7cf0922a13093bd8` | What's playing lists every tab playing out of sight, not only the newest (idea 1332) | Adapted for Mac; simulated-state check passed, real audio checks open; see above |
| `3d932971a3d50383c2430d054e6fcdd006366c41` | Deleting a profile no longer crashes when WebKit hasn't started yet | Reviewed; see above |
| `0c234baf4d2814c394f6728476609dc9bfda6572` | Tests: PDF export waits for the tab's own load; flaky tests wait for what they check | Reviewed; test-only upstream; see above |
| `877edea0d631aa3b5b81ae1092134895fcd63f42` | Icons only on the bookmarks bar follows the bar into the sidebar (idea 1326) | Reviewed; UI assessment pending; see above |
| `71b28a77362d0aa4e007bddd357438d0fbb04c38` | Tests: full-screen stage and wake latency wait in main-queue turns, not run-loop time | Reviewed; test-only upstream; see above |
| `432e4a9364df3b58e1757968ff85b1b42df13b5a` | Tests: PinSpeakerTests unpins its squares, so the next window doesn't open with them | Reviewed; test-only upstream; see above |
| `b9ae2fef4b2edb6553f1ded00934b8e8d0959030` | Extensions: a worker gets no read-only navigator.vendor, so ClickUp Brain starts (idea 1348) | Partially adapted; see above |
| `fdc3d9502f169211e451ac9faa26bfce26cc3f01` | Find a setting answers each key at once, results follow the pause (idea 1333) | Reviewed; feature assessment pending; see above |
| `c3e63a13145b5e6bfb4f575cef4094bac9957428` | ⌘⌫ deletes the line at once over an offered address ending (idea 1334) | Adapted; focused fixture passed, further checks open; see above |
| `1d0cca05d8a731a44e1944342d68cc8a0846abdc` | Hidden sidebar: a page's own buttons in the edge band get the hover and the click (idea 1308) | Reviewed; likely gap open; see above |
| `b1a13cb817e1951e5cf6c99ad1a78df1cec7e1c8` | Search 1.0.22 | Reviewed; release metadata; see above |
| `1a509ce197e0c2dd72babe121f96098dcc57d6c3` | Merge Search 1.0.22 into main | Reviewed; release merge; see above |
| `f007c2aac424cf1f99c8e500195fd9c25b18004a` | Sync: SYNC.md says the first space is the first in spaces, not always 0000…0001 (idea 1306) | Reviewed; Ark verification pending; see above |
| `77a68638e2f77c88d513a3d0d132941b5e158972` | Media keys: with Search in front, the tab paused last keeps them for good (idea 1350) | Reviewed; runtime verification pending; see above |
| `5ddcd55a0e849cee96330428be69a5822aa7a4b3` | Passwords app codes: code boxes in other languages, by their caption, and bare after a password (idea 1346) | Reviewed; integration assessment pending; see above |
| `444a16e92708c02459edc6bfec9fa4639f30f979` | Roomier tabs makes the pinned squares bigger too (idea 1383) | Reviewed; UI verification pending; see above |
| `96828befd68b60efeb868d2c6eff5fc7b8a64bd7` | Always show the address bar: say it sits at the top of the sidebar, find it as "url bar" (idea 1382) | Reviewed; UI verification pending; see above |
| `412627bfee9f18a030ac58da6ca26f3bb070502d` | A calm What's New: one sentence after an update, the details in Settings (idea 1381) | Reviewed; Ark release flow assessment pending; see above |
| `38a9e70b24f9bfa82694bba2b51c4bfaec7540b5` | What's New: Sync with iCloud and Handoff under Worth a look, until seen once (idea 1381) | Reviewed; Ark release flow assessment pending; see above |
| `970d1f7f334a75230d4092d7f194bed5b6da47af` | Scrolling: pages at 60 Hz unless 120 Hz is chosen, as in Safari (#1691) | Reviewed; measurement pending; see above |
| `e5ea74d2b767930a26cc5d9390b936f81b76c185` | A closed full-screen tab no longer stays behind every new tab (#1702) | Reviewed; see above |
| `34ea770b8fb169038439c55cb226e8a639e0686b` | Column: grouped sleeping tabs brighten on hover (#1683) | Reviewed; UI verification pending; see above |
| `c25a01df682b852b41cf4b6a2ebeb954939601e0` | Site search: past searches kept apart by port (#1677) | Reviewed; see above |
| `4162a846590c85c703f7b5125abb54f2ae9c5255` | ⌘R reloads even when the page wants it, as in Safari (#1676) | Adapted, unverified; see above |
| `7f8a5fb868eadf3ce9015cb8b889cd9452967535` | Spaces: the name above the column's foot is no longer cut off (#1669) | Reviewed; UI verification pending; see above |
| `fafc947b45961175ebaab500b5def062d6468acf` | Settings are half as long: switches built in, rare ones under Advanced | Reviewed; behavior-by-behavior audit pending; see above |
| `c11687b38d20c9d201fbfa6492dce6b9ca4b188a` | Spaces: a side wheel steps one space a notch, smoothed wheels too (idea 1384) | Reviewed; hardware verification pending; see above |
| `9d1f1cb9b60fa929ee1292a353ec3d8b69b20628` | From Safari apps: an extension already added from the store isn't offered again (idea 1385) | Reviewed; see above |
| `3728cde0cda83f3f89f0d4121d58cc17eb628976` | Sidebar's right-click menu: Show Sidebar when it is hidden, as View says (idea 1386) | Reviewed; runtime verification pending; see above |
| `46f2941ed11736531af114fa208dee51286e834e` | Smooth scrolling with a mouse wheel off unless turned on | Reviewed; profiling pending; see above |
| `d68a2136af1c30739ea7c1e713c239525161a341` | Spaces: a tablet pen's pan goes the way it carries the page, one space a drag (idea 1391) | Reviewed; hardware verification pending; see above |
| `5a689f14bb8721ccc1f2d4851d8ce5aeaf3a1399` | Split View: where a carried tab goes shows on any page, from two fifths in (idea 1392) | Reviewed; gap investigation pending; see above |
| `c972505ac478d98cf5af863f8a1ca4b41d18a93c` | Settings: one white slides between sections, as the tab column's does (#1680) | Reviewed; UI comparison pending; see above |
| `b9bd9c23a86ed2a6d2e8bd89698dcca8c910c946` | Peek into folded pin folders: rest on the heading to list its pages (#1668) | Adapted for Mac; runtime interaction checks pending; see above |
| `5419ed7305301e4923da742e751f1b0b0589b67a` | Page zoom: a frame that loads hidden is drawn at the zoom once shown (#1686) | Adapted; focused fixture passed, further checks open; see above |
| `3daf985d808e22834c81ab3b30335a929b27e51c` | Extensions: MetaMask no longer stays on its loading screen (#1698) | Partially adapted; see above |
| `f272e7547cc3a59d75b2a490625a1021479fec02` | Passkeys: Settings asks macOS for the access the field never asks for (#1695) | Reviewed; gap investigation pending; see above |
| `afcefb4997e3f7d390cb3754c4067d0ebe17a269` | Pinned squares: a hover that shows (#1671) | Reviewed; UI verification pending; see above |
| `2a2c0ebb4a90a8e1498c05184a4845364c6346cb` | Several picked tabs: Tab › Pin Tab as Row pins them all (#1692) | Adapted; state fixture passed, interaction checks open; see above |
| `eca0f3e426942f39b3766eca485fcb2bcd7b57c3` | Dia import: its sidebar copy marked a whole database, not WAL (#1715) | Adapted, unverified; see review above |
| `366f0bf6d925d3f1ac652dfe7e0ab793bddd2b64` | Extension new tab page with its own focused box: no address field over it (#1714) | Adapted; focused fixtures passed, further checks open; see above |
| `5673f7a11b0bb6586eae1ae0fa82d7fc0fdb2922` | Paste in Settings fields: ⌘V goes to the field editor that has the keyboard (#1721) | Reviewed; runtime verification pending; see above |
| `060d4064d995b6de61da5db92b9433fed2454e33` | The address bar can sit above the page, back, forward and reload before it and the extensions after it (#1716) | Reviewed; feature assessment pending; see above |
| `b5017ca7ea503e6154cdc7ccd360dd20db2a7637` | Peek: the page is as sharp as in a tab (#1723) | Reviewed; runtime verification pending; see above |
| `221e0ba7a780a6acf698b904f7ce555e50dabea2` | The loading line along the page's top is off by default again, with its switch back (#1650, idea 1281) | Adapted with Ark's existing default; isolated rendering check passed; see above |
| `16fd7dc468e6f48612e379ff8fec9ddcc0b74576` | Home-network names (.lan, .home, .home.arpa, .localdomain, .internal) open over http and skip Try HTTPS first, like .local | Partially adapted; see review above |
| `05d846f248a61308ca97173830eaab7171c7c7ce` | A tab you close leaves nothing behind in its window: its five listeners go with it (idea 1404) | Reviewed; see above |
| `ca4bb35e58a54a63067ab66683aea7ec008f4796` | A sleeping tab's picture is kept in a file, not in memory (idea 1403) | Reviewed; measurement pending; see above |
| `e1e383f3051dbe55fa7c9210570a8528f28d5e47` | Probes for idle energy, a grown profile and leaving a YouTube tab (hidden, muted at the source) | Reviewed; upstream probes; see above |
| `956e5ccb5ecf3cb84d6d38817710d88a799df290` | Send a big bookmarks list to iCloud in parts, and say which record can't go up (idea 1423) | Reviewed; see above |
| `dbfce6a0e3a38e6899871925a999c57c99f445a9` | The column's resize pill goes out when the edge is let go away from the pointer (idea 1408) | Reviewed; runtime verification pending; see above |
| `0984dbfc23d792aa71a216a359aa88abd4414af8` | A picture opened on its own sits on neutral dark grey, not white (idea 1409) | Reviewed; presentation decision pending; see above |
| `b6092082acafcc90968b4b4be9f82acb90823a45` | A tab in a group closes with one click on its cross, as a loose tab does (idea 1412) | Reviewed; runtime verification pending; see above |
| `1ffaa67f76f83ba4cfda1b678d057217c833269b` | Settings in plainer words: short titles and details, jargon out (idea 1411) | Reviewed; UI comparison pending; see above |
| `68d32c1d5b004dacae4369e6d7ee894fca0bdd6f` | ⇧⌘N with every window closed opens on the private tab alone (idea 1415) | Reviewed; runtime verification pending; see above |
| `2cb049729396e41625d0a33593df5573b215645a` | Apple Passwords row test no longer depends on how fast the machine spawns a process: the Connecting… delay and the stopped-at-launch window are settings a test can widen | Reviewed; upstream helper test support; see above |
| `2e3d64f8f70cbd26cbfb7bba73fec4663fe7c92f` | What's New shows what is new: six highlights with icon, title and one sentence, Continue and a quiet link to Settings; the iPhone beta is one quiet line | Reviewed; Ark release flow assessment pending; see above |
| `7feb6861ed239064a46a219b439a3d6bc40f11f3` | What's New card made simple: Search is up to date, one short line, the iPhone email box in plain view, Close and a quiet See what changed; the details stay in Settings | Reviewed; Ark release flow assessment pending; see above |
| `cdb0e99fdb898fdd1b3c8d526e55e67873e0b0be` | The note after an update can be turned off: Don't show this after updates on the card, Show a note after updates in Settings | Reviewed; Ark release flow assessment pending; see above |
