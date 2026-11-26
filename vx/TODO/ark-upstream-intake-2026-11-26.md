# Ark upstream intake — November 26, 2026

This locally available intake is the source-review ledger for the pinned Search and Browsa refs. Product-diff review has been completed for the entries listed here; applicable adaptations and their verification are recorded in the sync log. Ref review does not itself establish runtime parity or advance a release baseline. No network fetch or upstream checkout change was made.

## Browsa: 46fe04b → a39e03e (8 commits)

| Commit | Subject | Status |
| --- | --- | --- |
| `f7fb5ae5bb302fdcd9f46f686bd859422e0f4af1` | Keep the Agent Stage window off screen (#140) [skip ci] | Reviewed and adapted move/screen notifications, transparent background, and empty-stage hiding while preserving Ark's delayed display-settle check. Physical display changes remain unverified. |
| `b337f69d5ef4aae6b11e3c196ee8c6f02a7c7b61` | Mac: export Spaces as a bookmarks file (#139) [skip ci] | Reviewed product diff. Ark already exports all regular Spaces to bookmarks, retaining folder structure and separating profile favorites; isolated export checks are recorded in the sync log. |
| `afc2c39fc2e1a083050056fe9477b20d593d1a61` | Mac: keep videos in their Space (optional); clearer local certificate setting (#136) [skip ci] | Adapted: Ark can leave an automatic PiP candidate in its original Space while retaining tab/app-switch behavior. The setting defaults on; real-video interaction remains unverified. |
| `a4c95ae518b28f40902256a498e06fdf568be627` | Downloads: drag files out, open when one finishes, screenshots land there (#137) [skip ci] | Reviewed product diff. Ark has a finished-download drag provider and separate capture commands; its download panel does not automatically open on completion or collect screenshots. Finder/upload drag verification and these UX differences remain open. |
| `332fd52c30080743222b2dd1bae2f86f20a200e5` | Mac: ⌃Tab switches to recently used tabs (#138) [skip ci] | Adapted: Ark cycles a stable most-recent order while Control is held, with sidebar-order cycling retained as a setting. The existing Debug audit passed; physical key dispatch remains unverified. |
| `6463465333a652b28b403c667ffbfb7615fa9b59` | Page-menu downloads work; export and screenshots leave out private tabs and non-web addresses (#141) [skip ci] | Reviewed product diff. Ark's export already excludes private tabs and non-web or credentialed URLs. The page-context-menu download callback is adapted but needs a real menu download check. Ark's capture flow copies images instead of creating screenshot download entries, so that privacy fix has no matching path. |
| `64ae49e981dc4a5da4aa28910f74f3b79b6e8e7f` | Mac 1.3.1: release notes (#142) [skip ci] | Reviewed file changes: release documentation only, no implementation to port. |
| `a39e03e985b3caa69eabfa5af2e1ef7195a7517e` | 1.3.1: What's New entries, feature list, llms.txt and the releases table [skip ci] | Reviewed file changes: upstream website and product documentation only, no implementation to port. |

## Search: b9fcbb4 → d5948c4 (60 commits)

| Commit | Subject | Status |
| --- | --- | --- |
| `181486f3bcb3541bd2abd174c0c2e6a9d8a1342f` | A #fragment jump on the same page keeps the click for its sign-in window (idea 1200) | Reviewed product diff. Search changes its own popup-gesture tracking; no equivalent gesture state was found in Ark's WebKit bridge. The sign-in flow remains unverified in Ark. |
| `e62decaa29ab6b4297bacba788156827b85387b1` | Tests: HiddenPanelTests hides with a Veil (Curtain.hide's signature changed in 464240bb) | Reviewed in the grouped performance/sidebar batch; Search test-only. |
| `a93a4379a090dfae756bb35b162b71664cea3b32` | A download never closes a tab whose page came in while in another space | Reviewed product diff: Search fixes its empty-download-tab closure and parked-tab commit bookkeeping. Ark's download bridge adopts the download without closing its source tab; there is no matching closure to patch. Cross-Space download runtime remains unverified. |
| `9b609d4c28d5bfa60ca57fed09e403b968df0818` | A typed address that redirects to another site finishes from its own name | Reviewed product diff: Search records the originally typed address after a cross-host redirect. Ark records the final destination and its `.typed` source also covers autocomplete, retries, and other paths. This is an applicable address-completion gap; distinguish explicit address entry from search and verify profile/private behavior before adopting. |
| `84a4bede6ac5e3d3e5d6ebc124920483fc2fc2f4` | ⌘Tab back to a page in full screen brings the full screen, not its placeholder | Adapted the return of an active WebKit element-fullscreen window on application reactivation; mouse activation is left alone and the window is rechecked. Mac build passed. Real fullscreen, Cmd-Tab and mouse activation remain unverified. |
| `363d3fb7f420532b94453f51180552d40b93e640` | Apple Passwords rows under a sign-in box name their entry (idea 1206) | Reviewed product diff. Search changes labels and parsing in its Apple Passwords helper; no matching helper or account suggestion list was found in Ark. Apple Passwords integration remains a separate unimplemented capability, not a label fix that can be ported independently. |
| `d0c292d2f7c2f553de5a3893a2da952880fc69da` | Developer Mode, site by site: whole address and a bar of tools for local sites | Ark exposes Web Inspector and reload-from-origin, and now has a session-only per-host option to use reload-from-origin for ordinary reloads. The Mac build and isolated toggle/reload and private-tab isolation/cleanup checks passed; full cache semantics and menu interaction remain unverified. Search's persistent site mode and toolbar remain unadopted. |
| `b2ce7eb3c729de864005e3bf544c1c6bda6e5934` | Screenshots in Downloads: new screenshots listed as they land, ready to drag | Reviewed product diff. Search optionally watches the macOS screenshot destination; Ark does not yet watch external screenshots. Ark now adds explicitly saved non-private page captures to its existing downloads list; the Mac build passed but the save, private exclusion and drag paths need runtime verification. |
| `8efb16da44b3b8a3966523f6a9f3f43cfd0d5675` | Previews of pinned tabs on hover: picture, title and unread count (idea 1205) | Partially adapted for Mac: loaded non-private pins can show a snapshot and title-derived count; unloaded pins show title, host and Sleeping without creating a controller. Mac build and isolated count parsing passed; physical hover, real mailbox, sleeping-tab and privacy runtime verification remain open. |
| `7bc04c085b1e95af9a55c5cfa78613cc3000867c` | Export Spaces: every space, its pins, folders and open tabs, to a file | Ark exports all regular Spaces to bookmarks or Ark JSON and imports Search's multi-Space JSON. An isolated fixture restored a named profile, shared favorite, folder, pin and open tab. Search gradients, open-tab groups, file-panel import, and broader malformed-file cases remain unverified or unsupported. |
| `d458f0f2247b2a70050b930b3475c1d0470f3c83` | Spaces from Ardia, Yab and Dia: each space with its pins and folders | Ark detects Ardia and Yab Chromium profiles and imports their basic Spaces, pins and open tabs; isolated fixtures passed. Shared tiles, profile/appearance details, Dia's encrypted sidebar and real-browser history/import UI remain unimplemented or unverified. |
| `8c05ff2d3c39e8a7b09cac32757ccdb2d504a70d` | Tests: Set Up Like Arc writes swipe back closes off before it starts | Reviewed in the grouped performance/sidebar batch; Search test-only. |
| `f473713352217ef75035580816a7e37ec78ece76` | Probes: settings_layout's row budget goes from 150 to 175 | Reviewed in the grouped performance/sidebar batch; Search probe-only. |
| `9a52321d2619857057668804f2ed2b1710ea2cff` | A picture inside a link keeps Open Link in New Tab (idea 1208) | Reviewed product diff. Search fixes its custom image-menu replacement; Ark has a separate WebKit context-menu implementation, so no direct port. Linked-image menu actions require runtime verification. |
| `934f2a61a0d04262db3b6bc6370657bb20dc497e` | A double-click on a wandered pin's square takes it home from any square (idea 1216) | Reviewed product diff. Ark offers Back to Pinned Page from its tab menu, but the double-click interaction is not established. Keep the functional home action and defer gesture matching to the UI/UX pass. |
| `f938f614c9e6b0de0b74c44380fd7eefeeb06160` | Downloads: Replace in the save panel replaces the file instead of failing (#1598) | Reviewed product diff. Ark's download bridge chooses a unique destination automatically and does not present this save-panel Replace path. |
| `c0d375ebb3322d1deb71c62f19f92cc36cad4661` | The global address field honours Return takes the top suggestion (#1608) | Reviewed product diff. Search adjusts its separate global launcher and preference; Ark's command field has its own suggestion selection and no matching global launcher path. No direct port. |
| `3586f0825a29f4827c7fb7c8ac1d4d9df44276b7` | Traffic lights: the zoom button stays in line under a window manager (#1595) | Reviewed: Ark already re-places after AppKit layout; no port. |
| `a7c83274ec9e0cd900645800df311a7affe2033e` | Hidden sidebar: a 28-point edge brings it out instead of 10 (#1583) | Adapted: Ark's hidden-sidebar edge target is now 28 pt. |
| `04a05e67a99b8c0f700817f5b6bc1295e14b8e90` | webRequest listeners get Chrome's statusLine, for Neat Download Manager (#1574) | Adapted listener wrapping and identity preservation. A JavaScript probe and a local WebKit extension's HTTP completion and listener removal checks passed. Third-party extension behavior and whether conversion was needed in the native run remain unverified. |
| `f7638feb827669b10a3c21610196b594204c899c` | Settings: arrows to reorder profiles (#1571) | Reviewed product diff. Ark stores named profiles in an ordered list used for cycling but has no profile reorder control. Defer the control to the UI/UX pass. |
| `657dc6a5cec326bc70a8c1d5cd41599bf91d3696` | Screen sharing pill: a ✕ hides a website's share line (#1592) | Reviewed product diff. Search adds dismissible website recording indicator lines while retaining extension recording indicators. Ark uses different recording controls; compare its actual indicator before considering a UI change. |
| `e46378cc6634ca649a32861932a942888068b1e4` | Settings › Tabs › Double click to rename, off by default (#1601) | Reviewed product diff. Ark provides Rename through the tab menu; the optional click gesture is deferred to the UI/UX pass. |
| `c6e7a9848229150ce8792514ad53ce695263e8db` | Paste and Go in the address fields' right-click menu (#1615) | Adapted for Ark's Mac command field: one clipboard HTTP(S) address can open directly from its native editor menu. Mac build and isolated native menu/action and unsafe-scheme checks passed; physical right-click and page navigation remain unverified. |
| `8f405c9fb4a0e81d45e7f7c7280b262caf5a177e` | Bench: perf_many_tabs.py, PerfLog and perfwatch/perftimed/perfselect for many-tab timings (SEARCH_PERF=1 test runs only) | Reviewed: Search-only benchmark harness, not ported. |
| `72daee5a192db136e4fc371ac26e5d61c4f9d0a2` | Bench: perf_profile.py (Time Profiler on a hidden probe's many-tab scenario) and its summary | Reviewed: Search-only benchmark harness, not ported. |
| `8733c02ee158a17db43f52acc9865ff79a11400f` | Column: a row's groups and the tab in front worked out once per change, not per group or per call | Reviewed: custom Search column cache; Ark renderer differs. |
| `a421a7495490aeecf39c65a9eec60817d1e10b14` | Bench: perfkeyspace, a space switch from ⌃N / ⌘N / Next Space timed from the key press (idea 1024) | Reviewed: Search-only benchmark harness, not ported. |
| `04971c7b6db88cc259db054ff6aebc90a406f49e` | PERF-NOTES: many-tab measurements and leads (branch only, not for main) | Reviewed: Search-specific measurements, not Ark evidence. |
| `0f48afbf94d6f39226b94cab126f4a3204f127fc` | Column: only the rows in sight are made, placed by what their heights add up to (ideas 1051, 1024) | Reviewed: custom Search column virtualization; Ark renderer differs. |
| `4b5073fc1ce89b0e9cff9a42399997714c93bf4e` | Column: no row reads where it is drawn until it is carried (idea 1051) | Reviewed: custom Search column renderer; Ark renderer differs. |
| `f30484455af547a7e17a34c0a590744e4ee906a6` | Bench: perfkeyspace presses any key; perf_many_tabs times Next/Previous Space on ⌥⌘K/⌥⌘J (idea 1024) | Reviewed: Search-only benchmark harness, not ported. |
| `dcc48c2458ddaeb837309d410ead056f5386ae23` | PERF-NOTES: phase 2 (windowed column, drag tracking, Next Space by key) | Reviewed: Search-specific measurements, not Ark evidence. |
| `21b172a1763b75d77d9db6108a54ad977330f237` | Column: the window of rows drawn keeps its own band, moved a sixth of a room at a time (idea 1051) | Reviewed: custom Search column virtualization; Ark renderer differs. |
| `fabe5e31ea15dd73d24a7d3eba5671551f454b0f` | Column: a space come in draws its tab in front's rows, not the band the last space's scroll left (idea 1051) | Reviewed: custom Search column virtualization; Ark renderer differs. |
| `db37eef68ecaa8a1b536193e2602fc8e89f12f28` | Column: the scroll's mark drawn with the column, not in its window; space_switch finds the landing by the space's name | Reviewed: custom Search column renderer; Ark renderer differs. |
| `097efc3e449a1babfa3285377ba60bf08fab2762` | CHANGELOG: the column's many-tab work under Unreleased (it had slid into 1.0.21's list on the rebase); PERF-NOTES phase 3 | Reviewed: Search-specific release/performance notes. |
| `c27da19e460ead4fd27a0ac4b1abc3a711994dff` | Tests: mem_many_tabs.py, Search's own footprint at 50/200/400 tabs after restore and idle | Reviewed: Search-only memory test, not ported. |
| `7114625874107a16425a56e34f8b66d5630513a8` | Tab: a restored tab's WKWebViewConfiguration made with its page, not at launch | Reviewed product diff. Ark restores tab models without a controller; `Library.controller(for:)` creates the page on demand and the WebKit configuration is selected then. No equivalent eager per-restored-tab configuration found; memory impact remains unmeasured. |
| `ea8e9998bdc0899c0715807226bad660b2b374b4` | Window: no snapshot for macOS's state restoration (16 MB at 1280 points, ~60 at 5K) | Reviewed product diff. Ark has custom session restoration but also handles macOS window restoration; no matching call found. Measure Ark's window memory and restoration behavior before changing it. Search's numbers are not Ark measurements. |
| `799d5ecd4e99ccba91ce2f29c7b44cf1695b1255` | Store.testing read with getenv: no dictionary of the whole environment per call | Reviewed product diff. This optimizes Search's frequently called test-world predicate; no equivalent hot predicate was identified in Ark. Ark allocation behavior is unmeasured. |
| `4b0dc4d440dd86419b34f03c4ee66ad76ab98716` | PERF-NOTES: memory with many tabs, where it goes and what was cut; CHANGELOG line | Reviewed: Search-specific measurements, not Ark evidence. |
| `b1ebaccda40db288e43d8cd1c856a9e423882406` | Tests: mem_at_rest.py, memory and processes 30 s after a fresh hidden launch, and the first page after it | Reviewed: Search-only memory test, not ported. |
| `7a515054feb61a05854256281a9d33bb021dd598` | New tab: its page made at the first key typed, not a second after launch (no GPU process at rest) | Reviewed product diff. Ark inserts a blank tab without making a controller; it creates one when the page is requested or a URL is loaded. Startup process and first-navigation performance remain unmeasured; no warming change made. |
| `f11bfe26e3fc8150bd4edd7b168a8fd2e14bb7a9` | Tests: mem_at_rest.py --page times the first page on the page's own clock | Reviewed: Search-only memory test, not ported. |
| `336d37565d1cbcd47c6935a6e4617b5ef2c111b7` | No WebKit network process at rest: the stores' cookie policy told when something first needs it | Reviewed product diff. Search defers its private cookie-policy and proxy configuration until networking is needed. No matching startup policy call was found in Ark's WebKit engine; Ark's idle network process and launch performance still need measurement. |
| `74502ec73d244076bcae25600a41f964365c36f5` | CHANGELOG and PERF-NOTES: Search at rest, one process and 41 MB | Reviewed: Search-specific measurements, not Ark evidence. |
| `43e5940b47e4139ce0ad5c489855094fed9b5223` | SidebarPressTests clicks through the app, as a real click comes | Reviewed: Search test-only maintenance. |
| `54d1b206405bf4887cc6a2dbd83ace8d08b2313b` | address_at_rest.py turns Try HTTPS first off for its plain-http checks | Reviewed: Search test-only configuration. |
| `58bb46624a294c61bff061c8fd1365274d1b5d9e` | The bench's screen watch ends when the bench stops | Reviewed: Search-only benchmark cleanup. |
| `e8c4d04099ca538a325a3f7c998e9e3d81327a15` | SharePoint's Open in Desktop App reaches Excel and Word (idea 1215) | Reviewed product diff. Ark rejects script-driven external-app requests from subframes, even after interaction; Search permits a recent same-frame gesture. Signed-in SharePoint reproduction and a scoped gesture mechanism are still needed. |
| `fb5040023a4ac5672067a7c1d19d15be7e9878f3` | Float the video on its own from any site's player (idea 1248) | Partially adapted: Ark probes videos across sites and frames, excludes known finite clips under ten seconds automatically, and offers exact-host suppression while retaining manual PiP. The Mac build and preference coding checks passed; preview-element filtering, menu interaction and representative player runtime checks remain open. |
| `cf27201e4d33faf44feb2607f5e5623ada285048` | A page handed off from the iPhone keeps the window's tabs (idea 1247) | Adapted the AppKit webpage-activity handler. Mac build and isolated direct-handler tab-preservation check passed; actual OS-delivered cross-device Handoff remains unverified. |
| `6d531e94e6998253de6aaf673d4478cc63eda718` | Capture: Copy captures only, off by default (idea 1250) | Reviewed product diff. Ark's current capture commands copy to the clipboard and do not automatically save a PNG; the corresponding Search option is unnecessary for that path. |
| `c136c347bc06332d33bebabdeec320aff8833533` | Split View: a page keeps its caret and selection when the keys go to the other page (idea 1176) | Reviewed product diff. Search uses a dynamically loaded private WebKit function and private page selector. Ark has no equivalent; reproduce caret loss and assess compatibility before adopting. |
| `06041055d1be85766ea36d97dcc8a8f6cf68401e` | Swipe: a root with overscroll-behavior none both ways still swipes back (idea 1249) | Reviewed product diff. Search adjusts its custom swipe script; Ark uses WebKit's native back/forward gestures. No matching script to port; site behavior remains unverified. |
| `201d9a5343ac9550510d8948318d9929ed1ac2af` | Hidden tabs across the top come down as quickly as the hidden sidebar (idea 1253) | Reviewed: Search top-tab presentation, deferred to Arc-led UI/UX work. |
| `8f09d8b0b84bf662d7a400aa967d938ea4101111` | Reduce animations: hiding the sidebar leaves no blank band, and covers every motion (idea 1254) | Reviewed: presentation detail deferred to Arc-led UI/UX work. |
| `8edee85aba289acadeab75402841cab246bc66cd` | Sidebar: one line between the bookmarks and the tabs with a pinned square (idea 1255) | Reviewed: presentation detail deferred to Arc-led UI/UX work. |
| `d5948c456a47d4686066e7cd93fca6703cdb77f7` | Developer Tools Full: Settings fits inside the docked panel (idea 1257) | Reviewed: Search-specific developer-tools presentation. |

## Later Search commits: d5948c4 → bcfc8da (2 commits)

These additional local commits were discovered after the initial inventory. Product diffs have been reviewed; neither behavior has been adopted or verified in Ark.

| Commit | Subject | Status |
| --- | --- | --- |
| `94ddbd3` | An extension's new tab page: the address field takes the keys (#1627) | Reviewed product diff. Ark's Cmd-T opens its command bar, and no extension new-tab override implementation was found. The focus fix depends on supporting that override; extension behavior remains unverified. |
| `bcfc8da` | Full screen: WebKit's full-screen window takes the page's title (idea 1245) | Adapted and Mac build passed. Ark tracks the original window and names a distinct WebKit fullscreen window from the page title or host. A real fullscreen video and screen-sharing picker still need runtime verification. |

## Later Search commits: bcfc8da → 66c4358 (5 commits)

Locally available after the earlier intake; each received product-diff review and is retained with its disposition below.

| Commit | Subject | Status |
| --- | --- | --- |
| `aeb6c43` | Sidebar edge cursor and smooth resizing (#1643) | Reviewed product diff. Search's resize architecture differs; defer its cursor/layout polish to the UI/UX pass and measure Ark before adopting its optimization. |
| `38a4567` | Split View page controls and setting (#1641) | Adapted per-pane move/remove/close into Ark's existing menu; Mac build passed. Reorder/removal audit and real menu interactions await the consolidated Mac pass. The hover capsule is deferred UI/UX work. |
| `0909fdf` | Persistent element movement and resizing (#1639) | Reviewed the product diff: Search extends its picker and persisted per-host selector records with bounded drag/resize geometry and guarded CSS rules. Ark can hide related elements and apply custom CSS but has no corresponding move/resize picker or structured geometry; implementation, selector safety and privacy validation remain open. |
| `fb2d1b3` | Closing the last tab beside pins opens a new tab (#1577) | Adapted the configurable behavior with Search's default enabled. Mac build and isolated enabled/disabled checks passed; multiple windows, split view, settings interaction and private tabs remain unverified. |
| `66c4358` | Optional download animation (#1616) | Reviewed product diff. The optional flight animation and completion indicator are presentation changes in Search's separate downloads UI; defer them to the UI/UX pass. Download functionality and existing Ark animations are unchanged. |


### Search fetched batch — November 27, 2026

The local fetched `origin/main` advanced from `66c4358` to `c92ea7c`. The Search checkout remains at `66c4358`; no pull or baseline advancement was performed. This is an intake inventory, not a claim that the changes have been adopted or verified.

| Commit | Change | Status |
| --- | --- | --- |
| `a9cc8cc0baebe453b77c59fd9163b532afd037f6` | Extensions: a script defining a property on localStorage no longer crashes the page, Fabric's reload loop (idea 1199) | Pending detailed comparison. |
| `ebfd6165207a128f819cd86164bd754b235c58a6` | Site shortcuts: an address typed without https:// is taken as https, and the example is whole (#1654) | Pending detailed comparison. |
| `cf0e47b0251e6254b522c8210c3fb8d66fe424f8` | Settings keeps the words in Find a setting across a tab switch (#1655) | Pending detailed comparison. |
| `cab2d2bfd74e5d3399a114fc74d89631d33daa17` | Google Meet's own mini window, with camera, microphone and blur | Pending detailed comparison. |
| `0c0bcb09804d95f783f06de37bcb66b8b58c24d9` | Tabs out of sight load a few at a time (#1529, idea 1057) | Pending detailed comparison. |
| `3ce84bcf598f4d92e4a0c4720430f4be40b45591` | A page closes only a tab a page opened (Sign in with Apple, idea 1251) | Adapted for Mac: user-opened tabs ignore page-close requests; page-opened popups can close. Mac build and isolated WebKit callback/popup check passed; real sign-in remains open. |
| `8dfbc0fe24502d7d1827b5b6290ae6a0c1b52d65` | A site that couldn't be found for a moment loads by itself (idea 1284) | Pending detailed comparison. |
| `35b4b9e6f9fa32f8323f6bd25765fe3ed37a03c6` | Column: a sideways wheel goes the way a swipe does (#1646) | Pending detailed comparison. |
| `c38782adca2214f81ba34a7280f61ca42b1eaa70` | Spaces: the last space's rows no longer flash back as the New space card comes (#1622) | Pending detailed comparison. |
| `d092eb7b17f3ba7653bd28ef9f352d40e6822745` | Spaces: with one space, a long stroke past it brings the New space card (#1620) | Pending detailed comparison. |
| `9ed7c162068845cdf493c71de1ed7200c3ad1f59` | Address field: two fingers move along a long address being edited, not on to the next space (#1642) | Pending detailed comparison. |
| `56e4a8c81f33b100dcb86d7092e52768e5e8ec29` | Past searches: a site whose search words sit in the path keeps a search with a slash in it, such as AC/DC on Spotify (#1637) | Pending detailed comparison. |
| `7782f2064fccfdf3fb50f4e4427fc480d9370fe8` | YouTube: letting go of the hold for 2x plays normal speed a hair off 1, so it does not stall (#1638) | Pending detailed comparison. |
| `25e597e03dc77aee8c4da5d821d59b08968cf562` | Keep the active tab when putting away background pins (#1624) | Pending detailed comparison. |
| `a3bcf2a3c7a05e41801de3b829e7c707930c7dca` | Settings: Find a setting takes the keys as Settings opens (#1618) | Pending detailed comparison. |
| `ae0226ea55e6dd42acd018ed0fa56dba8dbfca1e` | The Saved line comes into focus and goes out of it (#1617) | Pending detailed comparison. |
| `d94d936a6af0831e1113d2544d47bf08a940a25b` | Split View from a pin: the page you were on goes into the pair instead of loading again (#1645) | Pending detailed comparison. |
| `d3e085c3828de4260776c76fac6ab1e6bb7f0231` | Keep the bookmarks bar on new tabs with the sidebar folded, when it is asked for on new tabs only (#1626) | Pending detailed comparison. |
| `0a5a44c4b45025b6bf02f09c7b0a88ad16a9ac40` | ⌘W on a new tab no longer goes back to a pin put down (#1656) | Pending detailed comparison. |
| `eeaa0c5a39d29cbf2025ef17f2e97a3ad99c156f` | Tabs: ⌘W on an empty tab over an open pin goes back to the pin (#1577) | Pending detailed comparison. |
| `443d973c5cd92d5dc622777f2ea1a33dd8619e8e` | FullScreenTitleTests: wait for the window server to take the name | Pending detailed comparison. |
| `7a2e4d8360cff61c60cde8cc0a612eaacaffe55a` | Site tiles on a new tab, editable there (idea 1285) | Pending detailed comparison. |
| `98550e0464117d305d63f82c0a701aa0f0f9d2ac` | The loading line shows with the tabs in sight too, for everyone (#1650, idea 1281) | Pending detailed comparison. |
| `fed9c96489d71c5341867f67af12ec4f8736b954` | Back, forward and reload: dimmed, not gone, on the lights' line (#1633, idea 1276) | Pending detailed comparison. |
| `05d6e6239119f2b6820571a2945ad38b81d17dc2` | New tab site tiles become small chips (idea 1285) | Pending detailed comparison. |
| `18fa58b42a85dc8bf5fd210f8fb6bff29b7d3834` | Settings: the site tiles' line fits the index's 90 characters (idea 1285) | Pending detailed comparison. |
| `731dc9570859c250b6de5edc098d8bb3ba868af3` | Hidden sidebar: comes out at the screen's edge with Search in front (#1663) | Pending detailed comparison. |
| `dff81afb4a65dcb7bda6ad7106bd5775d07b4546` | New Tab chips: a lighter, whiter fill (rest 3.5%, Add 2%, hover 7%) | Pending detailed comparison. |
| `5ce3ba4afc531a08c5de6c4f73543200b6f9ed88` | Hidden sidebar: a drag in the page that reaches the edge doesn't bring it out (idea 1308) | Adapted: the hidden sidebar edge ignores hover entry while the primary mouse button is down. Mac build passed; live drag and release behavior remains unverified. |
| `7c1028f4bc9e8a54a8128dcb7ef52436c3814563` | Icons only: the close cross waits a dwell in the tile's corner; every tile's tooltip says its host (idea 1312) | Pending detailed comparison. |
| `3c45683c8109649d1fb5e8ef4e79e14be3a54e28` | Darken pages: the colours no longer twin their own sheets, frames keep their scheme (idea 1313) | Pending detailed comparison. |
| `649d7dff7274abec8e11c857bddc68b32745991e` | Extensions: drop what an app says on a port that has gone (idea 797) | Pending detailed comparison. |
| `98288d848e2391b796e66638b0c14359ae7576aa` | OneDrive's Open in desktop reaches Word and Excel (idea 1315) | Pending detailed comparison. |
| `67ce0e819ce286632ee4c394cf1dd0ebf954ebed` | A download the Downloads folder refuses asks where to save it, once, and keeps the folder (idea 1324) | Pending detailed comparison. |
| `16d1206662e162702c30570eb4d2819e6c4087ff` | On glass, ⌘S hides the column with its glass until it has gone (idea 1317) | Pending detailed comparison. |
| `82b72990359081bc72509c8a91419617d3ede8f2` | New tab: the sites under the field have a backing over a theme (idea 881) | Pending detailed comparison. |
| `c92ea7c8bbfe92a68c566af20a1c482627caba42` | Chrome themes are refused with where Search's colours are; What's New offers Icons only where it applies (idea 1326) | Partially adapted: store installs, updates and folder previews reject Chrome themes with an explanation. Mac build and manifest check passed; live store and error presentation remain open. Search-specific announcement changes not copied. |
