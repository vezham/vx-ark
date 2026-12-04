# Ark for Mac · Arc sidebar parity

Use installed Arc as the reference for browser interactions. Ark keeps its Rex-derived sidebar glass, Space colors and four tab placements. The separate cross-platform [feature audit](ark-feature-audit.md) has its own scope.

## Roadmap to the Mac beta

The six Phase 1 sidebar areas below have a recorded Arc comparison. New sidebar polish goes to the backlog unless it fixes a broken core interaction. Ark 1.0.402 passed the macOS build. In an isolated window, Down highlighted the nested Field notes pin and Return opened it and dismissed folder search. [Mac keyboard preview](../../preview/ark/mac/features/folder-search-keyboard.png)

| Milestone | Exit evidence |
| --- | --- |
| 1. Close the keyboard regression (verified) | In the running Mac app, Down highlights a nested pin and Return opens that same pin. Commit the fix together with its check. |
| 2. Verify the Arc migration and daily browsing path (verified in 1.1.0) | From a disposable profile, import an Arc fixture, open a Space, switch profiles, use Favorites, folders, splits and Peek, archive and restore a tab, quit, and recover the expected session. Record failures once and fix them as a batch. |
| 3. Resolve the Mac feature gaps | Use the [comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx) as the inventory. Group partial rows into browsing and organization, creation and sharing, and compatibility and data. For each applicable row record a verified result, a concrete missing behavior, or a dependency. |
| 4. Verify the beta artifact | Build a versioned DMG, launch the packaged app with a clean profile and an existing profile, and repeat the core smoke checks. Record the artifact version, commit and any signing or distribution blockers. |

Beta readiness and full parity have separate finish lines. Beta readiness requires the agreed release workflows and packaged-app checks to pass, with any deferred capabilities identified. Full parity requires evidence for every applicable Arc capability. Counts, product metadata, mobile-only rows and the absence of an unsupported Arc feature each need their own interpretation. Signed-in Gmail and Calendar checks remain deferred by request. No release-scope exceptions have been approved by this roadmap.

### Milestone 2 verification · Ark 1.1.0 build 4

The macOS Debug app imported a synthetic Arc JSON sidebar into a disposable library using the file parser and the same import operation as the Mac import panel. The check opened the imported Space, switched away from and back to its website profile, opened its Favorite and nested pin, loaded a local document in Peek, dismissed it, archived and restored a Today tab, then quit with a two-pane split open.

A second process opened the same library. The check compared Space, profile, Favorite, folder and tab IDs, folder hierarchy, tab URLs and order, archive contents, visible Today rows, split membership, pane order and focused tab against the pre-quit state. It also read the focused document title from WebKit after relaunch.

To repeat with the Debug migration checker:

1. Copy the built app for a disposable installation, give it a fresh bundle identifier beginning with `app.vezham.ark.qa.migration.`, and ad hoc sign the copy. Keep that same copy for both launches. A temporary home isolates the library files, but macOS also keys import history and window preferences by bundle identifier.
2. Serve loopback pages at `/favorite`, `/reference`, `/peek`, `/first` and `/second`. Give each document its final path component as its title. Set `ARK_MIGRATION_BASE` to the loopback origin and `CFFIXED_USER_HOME` to a fresh temporary directory.
3. Run the copied executable with `ARK_MIGRATION_CHECK=arc-import`. It writes the fixture and an expected-state manifest, exercises the workflow and quits normally. After exit, launch it with `ARK_MIGRATION_CHECK=arc-relaunch` using the same environment. Check both process statuses and both `[migration-check] PASS` lines. Use the normal macOS preferences service for both launches.

## Phase 1

The six sidebar areas below have been compared on Mac. Version 1.0.336 completed the local fixture pass for mail and calendar previews. Live provider markup and behavior still need a signed-in test Space.

| Area | Verification | Mac checks |
| --- | --- | --- |
| Pins and splits | Compared in Arc and Ark | Arc groups split sites in the sidebar and duplicates a split together. Ark restored independent split layouts after relaunch, kept copies in their folders and preserved ordinary form drafts. See the duplicate and split checks below. |
| Favorites | Compared in Arc and Ark | Arc displayed three tiles per row at the observed sidebar width, with 47-point-high tiles and 8-point gaps. Ark uses those dimensions in an adaptive grid. Both offer rename, icon, mute, split, duplicate, move to another profile and remove. Ark’s Mac checks also cover reorder and saved split Favorites. |
| Folders | Compared in Arc and Ark | Arc’s folder menu offers nested folders, icons, rename, duplicate, moving and conversion to a Space. Ark has matching actions. In Ark, dragging a nested folder onto the Space heading promoted it to the root. Converting a folder to a Space preserved its icon, profile and nested pins. |
| Context menus | Compared in Arc and Ark | Checked the empty sidebar, pinned site, Today tab and folder menus. Arc’s empty sidebar offers Space icon, name, theme, profile, new folders, sharing and Space management. Ark exposes these from its Space heading and empty sidebar. Its pin and Today menus distinguish removing a pin from archiving a tab. |
| Site controls | Compared on HTTPS in both apps | Arc’s Site Control Center showed Share, Boost, region and full-page capture, installed extensions, Developer Mode, automatic PiP and the site certificate. Ark has corresponding actions. The certificate opened for the current HTTPS host in both apps. |
| New Space | Compared in both apps | Both forms focus the name and disable Create until it has a value. In Ark, cancel a named draft, then choose a profile and theme and create a Space. Confirm the new Space opens. |

The 1.0.311 Mac build passed. The QA app opened the certificate for the loaded HTTPS host, retained its blocked camera and microphone choice across relaunch, and restored Ask from the More menu. A blank Space offered extension management without showing the previous site’s certificate.

For Mac UI checks, reuse the workspace Debug app at `dist/ark/Build/Products/Debug/Ark.app` with its configured bundle ID `app.vezham.ark.dev`. Keep that path and ID stable across milestones. Launch that same executable with a temporary QA home via `CFFIXED_USER_HOME` for state-changing checks. Its library lives under `Library/Application Support/app.vezham.ark.dev/Browser/` in that home. Record user-facing milestones in [What’s New](../../apps-docs/docs/content/docs/ark/whats-new.md).

### Mac sidebar comparison · 1.0.326

Installed Arc placed Close, Expand and Split beside a Peek. In the isolated Ark app, ⌘O and the split button kept the preview’s WebKit page and typed draft. Escape, the Close button and a click outside each dismissed it. Command-clicking a pin’s return arrow restored its saved address and kept the live draft in Today. An ordinary click restored the pin without adding a Today tab. [Mac Peek preview](../../preview/ark/mac/features/peek-actions.png)

In the isolated Mac sidebar, Return and clicking outside saved an inline folder rename. Escape cancelled it. Searching a folded folder ignored a sibling and opened a nested pin by URL with Return. The rendered Live Folder drop handler moved a sibling above and below it at 15% and 85% of row height using synthetic drop positions. Reloading the saved Space restored the name, order and nested pin. [Mac folder preview](../../preview/ark/mac/features/folder-search-nested.png)

The sidebar and Settings now export the same named profile label when sharing a Space. The export and import check created a fresh profile for a named Space, kept Default for an unnamed profile and retained the destination profile when importing into a folder. Private tabs and saved WebKit interaction state were absent from the archive. The native share sheet was outside this check.

## Phase 2 · Little Ark Space handoff

In installed Arc, a loaded Little Arc window showed the destination Space, offered ⌘O, and opened a searchable list of Spaces. An unmatched search showed **No results**.

In Ark 1.0.312 on Mac, ⌘O moved a local form into its default Space with the typed draft intact. Choosing another Space in the same profile also kept the draft. Searching for a Space in a different profile and pressing Return loaded the same URL with an empty form. A private Little Ark window offered only Private and returned its page to a private browser window. The Mac build passed. [Little Ark preview](../../preview/ark/mac/features/link-preview-window.png)

### Private windows and incoming links

Installed Arc’s New Incognito Window opened a separate window with a temporary sidebar. Closing it returned to the regular window. In Ark 1.0.313, with existing-tab reuse enabled, macOS delivered a URL already open in a private preview to the regular Space. The regular page had an empty form. For a URL already open in a regular preview, the same external action brought the preview and its draft forward. Switching the destination to a different named profile opened a fresh page there.

Next Tab and Previous Tab moved between two regular previews while a private preview stayed open. Next Tab in the only private preview kept its draft on screen. All checks used the isolated Mac QA library and loopback pages.

## Phase 3 · Archive side panel

Arc’s Archive offers search, date groups, and filters by closure reason and location. Ark 1.0.314 implements manual and automatic reasons, Space and Little Ark locations, and title or URL search in the Mac side panel. A visual check in installed Arc confirmed that Media is a separate Library section. The Archive location controls list Little Arc and the available Spaces.

In an isolated Mac library, ⌘W added a Today tab, Reopen Closed Tab removed it from Archive, and a regular Little Ark window added its page when closed. A private preview left no matching entry. After restart, the automatic sweep archived an eligible background tab, and filtering by both Research and Auto-Closed isolated that entry. Clicking its row restored the live page. Restoring a manually closed tab through Archive also consumed its undo entry. A record from the older format remained under Earlier Archive with its original title. [Mac preview](../../preview/ark/mac/features/auto-archive.png)

## Favorite tiles in Split View

Ark 1.0.315 passed the Mac build. With the sidebar on the right, the Favorite context menu in an empty Space opened a local web page beside a blank pane and focused the command bar. A normal click returned to the Favorite. Option-click added a second and third live Favorite, then detached the middle one while both remaining pages and all three tiles stayed visible. Dragging that tile from the right sidebar onto the page restored the third pane. [Mac preview](../../preview/ark/mac/features/favorite-split.png) · [Arc’s Option-click reference](https://resources.arc.net/hc/en-us/articles/20498463803799-Arc-for-macOS-2021-Release-Notes)

## Saved split Favorites

Ark 1.0.316 saved a three-page split from its pane menu as one tile, alongside three existing single-site Favorites. The Mac QA app renamed it, quit, and reopened it in a different Space in the same profile. It restored Alpha, Gamma and Beta in order, the 55% and 50% dividers, and focus on Beta. Opening the same group from its tile and by name from the command bar kept a typed form draft. Dragging the tile into Today and saving it again from the split row kept all three pages live. A new Favorite created from that row uses the page titles as its initial name. [Mac preview](../../preview/ark/mac/features/saved-split-favorite.png) · [Arc’s saved split reference](https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes)

A compiled model check round-tripped the grouped Favorite through the sync projection. A split containing a local-file second pane was excluded. Cross-device sync and mobile interactions remain unverified.

### Multi-site sidebar actions

In installed Arc, Command-clicking two sites exposed **Copy Links**, **Open in Split View** and bulk Archive commands. Ark 1.0.317 passed its Mac build. Shift-clicking from a pin to a Today tab selected four sites. The context menu and ⇧⌘C each reported four copied links. Pasting into a local page produced Alpha, Beta, Gamma and Delta in sidebar order with the expected query values and no tracking fields. The split action opened all four live pages, retained the pasted draft and left three unselected tabs in the sidebar. Selecting seven sites disabled the split action. [Mac preview](../../preview/ark/mac/features/sidebar-selection.png)

### Bulk Archive on Mac

Ark 1.0.318 used nine Today tabs to verify all four Archive commands against a discontiguous selection. With Cedar and Grove selected, Above archived Amber and Birch, Below archived Holly and Iris, and Other archived Dune, Elm and Fern. Archive Tabs then archived the remaining pair. All nine appeared as restorable rows. In an independent private window, Close Tabs removed the first and third sites and left the middle site live. The regular Archive returned no matches for their shared private-page prefix after the window closed. A double-click initially restored the next row as well. After the fix, double-clicking Elm restored only Elm and kept Dune in Archive. The final Mac build passed. [Mac preview](../../preview/ark/mac/features/sidebar-bulk-archive.png)

### Private Split View on Mac

Arc’s Incognito window opened two selected sites as live panes. Ark 1.0.319 matched that interaction. Its private window kept a typed draft across a split and a divider resize to 55%. Another private window showed only its own tab. Quitting with a split open and relaunching reopened the regular Space. The saved regular split groups matched their baseline, and the private fixture addresses and draft were absent from Ark’s saved browser state.

The original private link-menu check produced a blank pane and a separate destination tab. After the fix, **Open Link in Split View** rendered the destination inside the split in both private and regular windows. **Split Down** added a third private page while retaining the first page’s draft. The regular Archive had no matches for the private workspace addresses after closure. The final Mac build passed. [Mac preview](../../preview/ark/mac/features/private-split.png)

### Duplicate sidebar sites on Mac

In Arc, duplicating two selected sites placed a copy beside each original. A duplicated pin remained pinned, and a duplicated split kept both sites together. In Ark 1.0.320, one Duplicate action copied a nested pin and a Today tab. The saved pins had distinct IDs and retained their folder, custom title, icon, row style and home URL. Back in the copied Chapter tab opened Atlas while the original stayed on Chapter. Both copies of the Atlas/Birch split rendered their pages. Resizing the copy to 55% left the original at 50%. The Mac build passed. [Mac preview](../../preview/ark/mac/features/sidebar-duplicate.png)

In 1.0.320, Arc restored unsubmitted text in the copied page. Ark opened the copy with an empty text area. This also occurred when duplicating a split. The 1.0.323 check below revisits both cases.

### Open a page link in Little Ark or a full window

In installed Arc, the regular page menu opened a local link in Little Arc with the source Space in its toolbar. Arc disabled the compact-window action in Incognito. On Ark 1.0.321, the compact window and the full window loaded the selected Notebook page and read a local-storage marker from the source Space’s named website profile. A private source offered a full private window, disabled Little Ark, and showed a fresh store without the regular marker in both private windows.

The initial ⌘W check closed the source tab while Little Ark stayed open. After the fix, both ⌘W and File → Close Tab closed the compact window and returned to the live source draft. Closing the separate full window also preserved that draft. The background-tab command kept the source selected, and the split command displayed both pages with the draft intact. The final Mac build passed. [Mac preview](../../preview/ark/mac/features/link-menu-little-ark.png)

### Peek from pins and Favorites on Mac

Installed Arc opened a cross-host link from a pinned page in Peek. Its Links settings had Shift-click Peek enabled, and its [release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes) describe that default. The same automated Shift-click opened a full window in installed Arc, so the Ark default follows the published gesture.

On Ark 1.0.322, an ordinary cross-host click from a Favorite showed Notebook over Source. Escape returned to its draft. A plain same-host link stayed in the Favorite. Shift-click opened an overlay on a same-host link in regular and private browsing. With the gesture set to Off, Shift-click opened a separate regular or private window. Closing the private destination returned to the original private draft. Changing the gesture to Option-click took effect on that live page.

During the check, ⌘W in Settings closed the private source in the background. After the fix, ⌘W closed Settings and returned to the same private window with its draft intact. The final Mac build passed. [Mac preview](../../preview/ark/mac/features/peek-favorite.png)

### Unsubmitted text in duplicated tabs

In 1.0.323, duplicating a loaded page in a named profile retained its project name and unsent note. After editing the note in the copy, switching back showed the original text. An autocomplete-off field retained its value only in the original. Duplicating a two-pane split restored a different draft to each pane. A separate private-window duplicate retained the ordinary text and omitted the autocomplete-off field. The private fixture URL and draft markers were absent from the regular saved state after quitting.

The added transfer applies to visible, editable plain text fields and text areas in the main document at the same URL and in the same website data store. Browser-managed credentials, rich-text editors and embedded frames are outside this check. The Mac build passed. [Mac preview](../../preview/ark/mac/features/sidebar-duplicate-drafts.png)

### Filter GitHub Live Folders by repository

Arc documents project filtering in the folder’s context menu. The current installed Arc Space had no GitHub Live Folder to inspect. [Arc’s macOS release notes](https://resources.arc.net/hc/en-us/articles/20498293324823-Arc-for-macOS-2024-2026-Release-Notes)

In Ark 1.0.324, a paused folder with three cached PRs kept both its sibling repository and a same-named repository under another owner visible when one repository was hidden. Hiding and re-enabling the parent organization preserved the repository choice. After quitting and relaunching, the same two rows were visible. Re-enabling the repository immediately restored its cached PR. An isolated snapshot check covered local sync merge, export, cross-profile folder transfer and profile changes. The Mac build passed. Creating a folder automatically after a PR is opened and refreshing against a signed-in GitHub account remain open. [Mac preview](../../preview/ark/mac/features/github-repository-filter.png)

### Start a GitHub Live Folder after creating a pull request

In 1.0.325 a local HTTP fixture submitted a real HTML form through Ark’s WebKit engine. WebKit reported the POST and its redirected GET as two form submissions. The check mapped the loopback origin to GitHub for Ark’s creation detector. A 303 followed by a 200 on the numbered PR seeded one sidebar entry. A direct visit, a 403 result and a duplicate submission added no entries. The recorded Space restored with the same entry. Separate checks covered fork-to-base submissions, a paused imported folder, private browsing, changing profiles away and back, and deleting the original folder.

The preview shows the resulting fixture Space in the Mac app. GitHub’s signed-in creation UI, including any JavaScript-only submission path, and account feed refresh still need a live check. [Mac preview](../../preview/ark/mac/features/github-created-pull.png)

## Phase 4 · Web app previews

In installed Arc, General → Previews Settings… displayed a single sheet with independent choices for folders, mail, calendars and recent pages. Linear, Notion and Figma shared one recent-pages checkbox. The documented interaction for recent pages is the same on a pin and a Favorite, and selecting a result opens a new tab. [Arc’s Linear integration](https://arc.net/integrations/linear) · [Arc’s Confluence integration](https://arc.net/integrations/confluence)

In Ark 1.0.327 on Mac, hovering over each of the four supported providers showed recent pages from the active profile. A Confluence pin showed three wiki pages and excluded Jira, another tenant and another profile. The popover stayed open when the pointer moved into it. Selecting **Weekly design review** opened the expected URL in a new Today tab in the same profile. An ordinary Today tab and a private pin showed no recent pages.

Both pins and Favorites showed results on the left, top and bottom. A right-sidebar Favorite also passed. The test pointer left the right-hand pin before its hover delay elapsed, so that interaction still needs confirmation. The three settings switches updated their respective preferences, Done closed the sheet, and generic Favorites retained their own history when workspace previews were disabled. The Mac build passed. Mail and calendar previews remain open. [Recent pages](../../preview/ark/mac/features/recent-pages-preview.png) · [Preview settings](../../preview/ark/mac/features/preview-settings.png)

### Copying and reopening a Peek

Arc documents reopening a dismissed Peek with ⌘Z or ⇧⌘T and copying its address as Markdown. [Arc’s macOS release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes)

In Ark 1.0.328, **Harbor Notebook** opened in a Peek over **Maritime Library**. The command bar copied the preview’s URL and Markdown title. After dismissal, it copied the source page. Both native Edit menu actions also worked over a blank tab. With two sidebar tabs selected, **Copy Links** returned the two selected addresses. The checks used a separate pasteboard. [Reopened Mac Peek](../../preview/ark/mac/features/reopen-peek.png)

Immediate ⌘Z restored the dismissed Peek. With a native text editor or a WebKit form focused, it undid typing. A Peek opened from an empty Space reopened there without creating a tab. Changing the source profile or closing the source tab invalidated its reopen entry. A private Peek reopened only in its originating window and was absent from regular Archive and extension session history.

Closing two loaded tabs together after dismissing the Peek restored those tabs as one step. The next ⇧⌘T reopened **Harbor Notebook** on its original tab without adding another tab. Both File and History offered **Reopen Closed Peek** when opened. All 53 checks in the isolated Mac run passed.

### Paste a URL into a sidebar folder

Arc documents pasting a copied URL into a folder from its context menu. Ark 1.0.329 adds **Paste URL as New Tab** to regular Mac sidebar folders. A disposable pasteboard check against the built BrowserCore module preserved the full address, placed a pin in a nested folder, expanded that folder and kept the original tab selected. A removed destination, file URL, ordinary text and multiple lines were rejected. The Mac build passed. In a separate Mac window hosting the built Ark folder list, invoking the native context-menu item on a root folder and a collapsed child placed one pin in each intended folder and preserved the selected tab. The child expanded, the full URL survived and each successful action called save once. Pasting ordinary text from the root menu created no pin and triggered no save. [Arc’s July 13 release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes)

### Open a copied address as a new tab

Ark 1.0.330 exposes **Paste URL as New Tab** through Edit and the command bar. The Ark keyboard preset binds ⌥⌘V. An isolated Mac window opened a copied loopback URL in a new tab in the same Space, including its query string. Ordinary text left the selected tab and tab count intact. The check also confirmed the command was listed. With the isolated browser window active, the native Edit menu enabled the command. Invoking its menu item, posting an ⌥⌘V key event and dispatching the command-bar action each opened exactly one new tab. The loopback server received the distinct URL for each action.

### Right-sidebar previews

In 1.0.331 the vertical sidebar supplies its page-facing edge to recent-page, pin-thumbnail and folder popovers. The horizontal tab strip continues to supply its own edge. A right-sidebar pin displayed **Copper lighthouse** in its Confluence recent pages. A separate app-local check measured a folder preview to the left of a right sidebar and to the right of a left sidebar. A follow-up check presented the actual Confluence preview with a fixture-controlled pin hover. It aligned the rendered **Copper lighthouse** result under the stationary pointer, ended the pin hover and delivered window-local mouse events for 800 ms. The popover stayed open and clicking the result added exactly one Today tab in the same Space. The check exercised the handoff and selection without moving the system cursor. A continuous physical cursor path across the gap was not measured.

### Empty workspace previews

In 1.0.332, a supported workspace pin or Favorite shows an empty state when the active profile has no matching visits. An isolated Mac run rendered the Confluence title and the empty-state message for a right-sidebar pin with no history for its tenant. [Arc’s June 2 preview change](https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes) · [Mac preview](../../preview/ark/mac/features/empty-workspace-preview.png)

### Favorite unread badges

In 1.0.333 an open Favorite in the current Space can show the unread count from its live page title. A call badge takes precedence. An isolated Mac render with a synthetic Gmail title containing 132 displayed **99+**. The zero-count, sleeping-tab and different-host renders were identical and omitted the badge. A signed-in Gmail account and message previews remain unverified. [Arc’s March 17 Favorite badging notes](https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes) · [Favorite tile](../../preview/ark/mac/features/favorite-unread-badge.png)

### Open a named folder

Ark 1.0.334 lets the Mac command bar open a searchable view of a regular folder’s pins. An isolated window returned separate commands for two **Field Notes** folders under different parents. Dispatching the Home result opened that folder, focused its search field, and selected a nested pin when Return was pressed. Running the same command after folder deletion did nothing. [Arc’s June 30 folder command](https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes)

### Fold pinned tabs

Ark 1.0.335 remembers the Pinned Tabs disclosure for each Space on this device. The Mac check covered folding with a pin selected, keyboard navigation past hidden pins, restoring the section and loading older Space records. [Mac preview](../../preview/ark/mac/features/folded-pins.png)

### Open mail and calendar tabs

In 1.0.336 an isolated Ark window presented unread Gmail rows from a pin and Google Calendar events from a Favorite. Turning the preview preference off dismissed each popover. Ten local WebKit checks covered rendering, activation in the original document, duplicate events, stale selections and origin checks. The Mac app also ran the existing pin unread, nested folder, private site customization, GitHub Live Folder and Paste and Go checks.

These previews depend on the rows rendered by the open provider page. Upcoming meeting alerts, a countdown and joining a call directly from the sidebar are separate from opening an event. Live signed-in provider behavior remains unverified. [Gmail preview](../../preview/ark/mac/features/gmail-tab-preview.png) · [Calendar preview](../../preview/ark/mac/features/calendar-tab-preview.png) · [Arc Live Calendars reference](https://resources.arc.net/hc/en-us/articles/20498293324823-Arc-for-macOS-2024-2026-Release-Notes)

### Account preview preferences

In 1.0.337 an isolated Mac window recognized an open Gmail fixture with account previews enabled. With that setting off and pin thumbnails enabled, a local hover displayed the normal pin popover. Redirecting the loaded page to the sign-in host also made the pin eligible for its standard preview. [Mac preview](../../preview/ark/mac/features/account-pin-fallback.png)

### Folder icons in previews

Installed Arc offered Change Icon, Rename, Duplicate and New Nested Folder on a collapsed folder. In Ark 1.0.338 the sidebar, drag label and folder-search heading use the same icon. An isolated Mac check duplicated a folder with a custom SF Symbol and a renamed child with a multi-scalar emoji. Both icons survived encoding and reloading the Space. Resetting the copied child’s icon left the original intact. [Folder search preview](../../preview/ark/mac/features/folder-custom-icon.png)

### Split layouts in duplicated folders

The sidebar folder Duplicate action in 1.0.339 maps each copied pin to a new tab ID and rebuilds complete Mac split layouts. An isolated run copied a nested three-pane layout with stacked and side-by-side dividers at 65% and 35%. Its focused site mapped to the corresponding copy. The saved Favorite still belonged to the original split. A second split spanning the folder and Today was excluded, and the original groups retained their layouts and open state. Opening the copy selected the three new panes. [Mac layout preview](../../preview/ark/mac/features/duplicated-folder-split.png)

### Moving a split folder between profiles

In 1.0.340 a nested two-pane split retained its stacking, 65% divider and focus when moved to another Space. Within one profile, moving a second folder linked to the same saved split left just one group associated with the Favorite in the destination. Moving the first folder to a named profile detached its source Favorite. Promoting its child to the Space root kept the pins together. The open split could then be saved independently in the named profile. [Mac preview](../../preview/ark/mac/features/moved-folder-split.png)

### Restore to the original Space

Ark 1.0.341 follows Arc’s documented original-Space restoration. In an isolated Mac window, restoring a Research tab from another Space switched to Research and focused the single restored copy. Replaying the stale action left the selection alone. After deleting Research, the same tab restored into the current Space. A Little Ark entry also restored there. [Mac preview](../../preview/ark/mac/features/archive-original-space.png) · [Arc’s restoration change](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes)

### Playing media and Clear Today · 1.0.342

An isolated Mac window detected a muted video playing in an iframe without marking it audible. WebKit paused that video when its tab went into the background. An audio track in the same frame continued playing in the background. Auto-archive removed an ordinary tab and kept the player. Clear Today also kept the player, then removed it after playback paused. [Arc media and archive release notes](https://resources.arc.net/hc/en-us/articles/20498417809815-Arc-for-macOS-2022-Release-Notes) · [Mac preview](../../preview/ark/mac/features/archive-playing-media.png)

### Undo a batch containing multiple splits · 1.0.343

The isolated Mac check created a side-by-side split and a stacked split with different divider positions. With one pane marked as paused for background playback, Clear Today kept its entire split. After clearing both splits, Reopen Closed Tab restored the original layouts and tab order, with the foreground tab still selected. Close Other Tabs also restored both layouts on undo. Closing and reopening an individual split row focused its original pane. [Mac preview](../../preview/ark/mac/features/reopen-cleared-splits.png)

### Join from a Calendar preview · 1.0.344

An isolated WebKit fixture showed **Join** beside the Calendar event with a visible Google Meet link. An event without a link had only its title. The action rechecked the event and call address before opening. Changing the call address invalidated the earlier selection, and a lookalike host produced no Join action. Live signed-in Google Calendar and a real call remain unverified. [Mac preview](../../preview/ark/mac/features/calendar-join.png)

### Move a pinned split row · 1.0.345

Moving the row directly from a folder to a sibling Space retained its Favorite. Moving it back to a Space that already used that Favorite kept only one link there. Moving the row across profiles kept both pins, the stacked layout and its focused pane. The source profile kept its Favorite. In the destination, saving the split after resizing used the current layout and kept both panes visible. Repeating the save returned the same Favorite. A stale action after separating the panes could not recreate the group. [Mac preview](../../preview/ark/mac/features/moved-pinned-split.png)

### Horizontal split-tab actions · 1.0.346

In both horizontal tab placements, clicking the rendered close button archived the two Today panes. Reopen Closed Tab restored the original side-by-side layout each time. In fresh Mac test windows, opening each native context menu showed Share Split View, Separate All Tabs, Add Tab, Add Existing Tab, Convert to Vertical Split View, Tab Options, Duplicate Split View, Add Split to Favourites, the focused site’s submenu and Close Split View. The menu inventory check covered availability. Individual actions share the sidebar implementations. [Top tab bar](../../preview/ark/mac/features/top-split-tab.png) · [Bottom tab bar](../../preview/ark/mac/features/bottom-split-tab.png)

### Saved split Favorite menu · 1.0.347

The rendered Favorite tile supplied Duplicate Saved Split, Copy Links and Share Split View. In an isolated Mac window, duplicating a saved three-pane layout before and after opening its Favorite produced separate Today tabs with the same 38% and 67% dividers. The tile reopened its original panes. Copying the three links preserved pane order and the functional query parameter, and removed the tracking parameter only when link cleaning was enabled. External share delivery was outside this check. [Mac preview](../../preview/ark/mac/features/duplicate-saved-split.png)

### Move a single pin between Spaces · 1.0.348

In an isolated Mac build, moving a folder pin to another Space placed it at the root of Pinned and removed it from the source. The saved address, current address and custom title survived both the ordinary move action and the sidebar row move back. Installed Arc kept the disposable Example Domain pin above New Tab in the destination Space. The loaded URL matched the original test address. After unpinning, its context menu offered Archive Tab, and closing it removed the test row.

### Favorite pages across Spaces and profiles · 1.0.349

An isolated Mac run verified that moving a Favorite within one profile kept its live page. Moving a second page for the same Favorite left the destination tile attached to its original page and showed the arriving page in Today. After assigning the Space a named profile, the former Favorite page appeared in Today and used the named WebKit data store. Moving another Favorite page across profiles also exposed it in Today. A regular pin moved across profiles kept its home address and received a new page backed by the destination store.

Moving a nested folder between two Spaces in the same profile retained its pin’s live WebKit page and a fixture cookie. Moving the whole folder again to a named profile preserved the parent-child relationship, pin membership and saved address. The pin received a fresh page in the named profile’s data store, where the source cookie was absent.

### Export a split Favorite to bookmarks HTML · 1.0.350

An isolated Mac window exported a split Favorite containing two web addresses and one local file, alongside a single-site Favorite. Importing the HTML restored the web addresses in pane order inside a folder with the split’s custom name (including an ampersand). The single-site Favorite remained beside that folder, and the local file path was absent from the HTML. HTML represents the collection as bookmarks and carries no divider geometry.

### Restore split Favorites from JSON · 1.0.351

The all-Spaces backup round trip reconstructed a stacked split at 64%, its custom name and icon, and a single-site Favorite sharing its first address. Importing twice kept one copy of each tile in the default profile. Opening the restored split loaded its second pane as the selected tab. A legacy URL-only entry imported, and a split containing a local-file pane was excluded from the export.

### Reorder a Favorite during sidebar changes · 1.0.352

The Mac drag handler moved a saved split tile past a neighboring Favorite and retained a rename made after pickup. Switching to another Space between pickup and release cancelled the reorder. Removing the tile during a drag kept it removed after release and after replaying the stale reorder. The isolated check drove the drag callbacks with local coordinates.

### Cancel stale tab drops · 1.0.353

In the isolated Mac drag handler, a Today tab targeted an empty Favorite slot. Closing the tab before release left Favorites empty. Moving it to another Space during the drag left it in the destination and created no Favorite. Changing the source Space’s profile also cancelled the drop. A fresh gesture on a live tab then created the expected tile in the new profile.

### Refresh a duplicated GitHub Live Folder · 1.0.354

A BrowserKit fixture activated a paused duplicate by its folder ID. Only the duplicate received the new pull request, and both active folder IDs then appeared in the sidebar polling list. Removing the duplicate before a manual refresh returned discarded the result. This check used a local feed response. Signed-in GitHub refresh remains open.

### New pull requests in active GitHub folders · 1.0.355

A synthetic GitHub form submission in the isolated Mac app added its successful result once to each of two active folders. A paused folder at the top of the sidebar and a copy activated after submission received nothing. Deleting a target before a subsequent result left it deleted and the remaining target received the pull request. The fixture did not contact GitHub.

### Open a large nested folder · 1.0.356

With deferred background loading enabled, the Mac Open All action added 120 pins from a collapsed subfolder followed by 80 direct pins. All 200 Today tabs belonged to the invoking window, had no live page controller and retained sidebar order. The current tab stayed selected. Selecting one of the new tabs then created its page controller while the next tab remained unloaded.

### Folder copy and share order · 1.0.357

Installed Arc exposes Copy All Links and Copy All Links as Markdown on a collapsed folder. In Ark, both clipboard actions read the same ordered links as Share Folder. A BrowserKit check interleaved parent, sibling and nested pins in storage, collapsed the child, and navigated its pin away from home. The archive listed the nested saved address first, the parent pin second, and excluded the sibling. Importing the encoded archive retained both addresses and the two folders. A separate run invoked both commands on the rendered folder heading’s native menu and read the system clipboard after each. Plain text contained the nested pin’s saved URL followed by the parent pin. Markdown preserved the same order, escaped a bracketed title and encoded parentheses in the link destination. The fixture restored the previous clipboard contents. Share-sheet delivery remains unverified.

### Sharing a named collection · 1.0.358

Ark suggests a JSON filename based on the folder or Space name. A local macOS item provider supplied the folder as a JSON file to a receiver, which reopened it with its original folder name and pinned address. Filename checks covered separators, an empty label and a long Unicode name. Delivery through an external share extension remains unverified.

### Saved addresses in shared folders · 1.0.359

A nested pin navigated away from its saved address before export. Its folder file contained the saved URL and custom pin name and omitted the visited URL and page title. A separate empty folder survived export and import by name. The existing whole-Space round trip retained both the current and saved URLs.

### Arc sidebar file migration · 1.0.360

Installed Arc’s Advanced settings exported a Markdown document with 11 Space headings and 310 URL entries. Comparing its Favorites sections with the source sidebar showed that those sections also contained ordinary links. Ark preserves the Markdown headings and their web links as folders and pins. The JSON route uses the existing structured Arc importer to recover tab roles and profile assignments. BrowserKit parsed the actual temporary export and matched the counts of Spaces and eligible web links. A synthetic check covered nested folders, duplicate Space names and a local URL. The personal export stayed outside the repository and was removed after the check.

The isolated Mac app opened both formats from **File → Import Arc Sidebar File…**. The Markdown file created two Spaces with three pins. Collapsing Design hid its Notes folder and nested pin while the sibling Favorites folder stayed visible. The JSON file created a Space with three pins, one Today tab and one Favorite in its assigned profile, confirmed in the saved library. Selecting the same JSON file a second time added zero Spaces and zero Favorites. Version 1.0.361 clarifies the result message for singular counts and repeat imports.

### Arc folder icons · 1.0.362

Two folders in the installed Arc sidebar used named icons stored under the list’s custom information. An isolated Ark Mac file-picker import of that structure saved a hammer for Construction, a code symbol for Code, and the complete 🧑🏽‍💻 emoji for a nested folder. An unknown icon kept the default folder appearance. Both platform builds passed. The interactive check covered macOS.

### Move selected sidebar tabs to a Space · 1.0.363

The Mac tab menu previously sent only its clicked tab to the destination. The existing-Space and new-Space actions now use the selected sidebar rows. In an isolated Mac run, two selected pins forming a split and two nonadjacent Today tabs moved together. The destination kept the split and ordering in each section. Both unselected tabs stayed in the source. Cancelling the new-Space draft discarded the pending selection and moved nothing. This run exercised the browser actions directly.

### Create a pin folder from a mixed selection · 1.0.364

The Mac sidebar now accepts regular web tabs from Today alongside existing pins in the New Folder action. An isolated Mac run created a folder with one existing pin and two nonadjacent Today tabs, leaving the unselected tab in Today. Undo restored the original pin folder, Today order, group, window ownership and archive timer. A blank folder name made no changes. A Today-only selection also worked, and changing the remaining Today list invalidated the old undo action. The check used the browser actions directly.

In the 1.0.364 Mac app, selecting a pin and a Today tab exposed **New Folder with 2 Tabs…** in the tab’s context menu. Clicking Create in the name dialog placed both in Field Notes. Pressing ⌘Z removed the folder and returned the Today tab below New Tab. Cancel in the name dialog also preserved both original sections. **Move to → New Space…** opened the creation form and moved both rows into the named Space. **Move to** with an existing destination and a confirmed two-row selection moved both there as well. The saved QA library contained each tab once in its expected section and neither in its source Space.

### Share and unpin a selection · 1.0.365

With two pins selected, installed Arc offered Share 2 Items and Remove Pins. Ark’s matching context menu shared the selection as a portable Ark collection. A BrowserKit round trip restored the selected pin at its saved address and the selected Today tab at its current address. The file omitted the visited page and local folder and group information. Private and local-file selections were ineligible. In the isolated Mac app, two pins selected across different folders exposed both commands. Invoking Remove Pins moved both to Today in their sidebar order, confirmed in the saved library. Choosing Share 2 Items on a mixed selection opened the macOS share picker with a collection titled 2 Tabs. Delivery to an external destination remains unverified.

### Change icons for a sidebar selection · 1.0.366

Installed Arc offered **Change Icon…** with two pins selected. In Ark’s isolated Mac window, selecting one pin and one Today tab and choosing 🚀 from that menu changed both sidebar labels. **Use Website Icon** restored the original icon on both rows. The picker also offers reset when some selected tabs have custom icons and others use their website icons.

### Mute a sidebar selection · 1.0.367

In installed Arc, a loopback audio page showed a disabled Mute command before playback. Starting a tone enabled Mute, and muting changed the command to Unmute. With one muted and one playing tab selected, right-clicking either offered Mute. In the isolated Ark build the same quiet page disabled Mute. Choosing Mute from the already-muted row of a mixed selection gave both tabs a muted speaker. Choosing Unmute restored the playing speaker on both live WebKit pages. The Mac build passed.

### Context menus for a selection · 1.0.368

Installed Arc offered selection actions for two pins and for two Today tabs. Neither menu included Rename or site settings. In Ark, right-clicking either member of a mixed selection showed the same two-item menu. Right-clicking a single pin restored Rename and Site Information.

In the isolated Mac build, a collapsed two-site split selected with an ordinary Today tab offered **Pin 3 Tabs as Rows**. All three became pins. **Move 3 Pins to Folder** moved all three into the nested References folder. The saved library confirmed the assignments and preserved the unselected pins. Undo restored the split row and the separate pin. **Tabs → Unpin 3 Tabs** returned all three to Today in order, with the two-pane split still visible.

### Immediate command bar input · 1.0.369

With a page input focused, installed Arc kept the complete address typed immediately after ⌘T in its command bar. Ark 1.0.368 could drop the first character and deliver later characters to the page. In the isolated patched Mac app, immediate typing after ⌘T, ⌘L and ⌘K stayed in the native editor. Escape preserved the page field’s original value on each attempt. Submitting a typed loopback address opened the local page, and editing its URL with ⌘L and Return navigated to the requested query.

### Favorites in private windows · 1.0.370

Installed Arc’s incognito site menu offered Copy Link, Duplicate and split actions and omitted Favorites. In isolated Ark 1.0.369, choosing Add to Favourites in a private window wrote the test URL into the default profile’s saved Favorites. In 1.0.370 the private tab context menu and command search omitted that action, and the Tabs menu disabled it. After using the shortcut and closing the window, the private test URL was absent from every profile’s Favorites. Adding a different URL in a regular window persisted it exactly once. The Mac build passed.

### Open a sidebar split in a new window · 1.0.371

Installed Arc showed one sidebar row for two local pages, with Separate All Tabs on the row and Separate from Split View under Tab Options for each page. Ark’s Open Split in New Window applies to the grouped row. With Mac tab mirroring enabled, two live pages moved into a new regular window with both edited form drafts, the focused page, and a 55% divider intact. After quit, the saved library contained one instance of each mirrored page per regular window. A stacked private split also moved into a new private window with both drafts. Closing it returned to the regular split, and the private addresses were absent from the saved library. Both runs used the vertical sidebar. The horizontal strip uses the same split menu.

### Split focus from horizontal tab bars · 1.0.372

With Station selected in the right pane, opening the top tab’s context menu in 1.0.371 switched focus to Harbor in the left pane before a menu item ran. The page click handler now uses the coordinate system AppKit expects for hit testing. On the fixed build, the grouped tab, pane header and destination window all kept Station selected. Clicking directly in either page still focused that pane. The bottom bar also moved a stacked pair with Station selected. Both destinations retained the 55% divider and both live form values. [Top tab bar](../../preview/ark/mac/features/top-split-window.png) · [Bottom tab bar](../../preview/ark/mac/features/bottom-split-window.png)

During setup, immediate automated typing into a newly loaded form occasionally missed its first character before the window move. Retyping the field and repeating the move preserved the complete value. The cause of the initial input loss is unverified.

A follow-up on the same Ark build traced keyboard events in a local page. After clicking the form and pressing ⌘A, the new split and six subsequent navigations all received the first printable key in the input with Command released. All seven fields contained the complete replacement text. In installed Arc, the same six-trial sequence also delivered the first printable key to the input each time, but the final field values varied. These runs did not reproduce the original first-character loss in Ark.

### Search sidebar icons and edit horizontal tabs · 1.0.373

Installed Arc’s New Space icon popover opened with Emoji selected, offered an Icon tab and focused the search field. In Ark, searching for **rocket** and pressing Return selected 🚀 on the draft. Switching to Icon and searching **briefcase** selected the existing briefcase symbol. An unmatched search kept the named draft open on Return. Reset restored the default, and creating a Space with a pasted 👩🏽‍💻 preserved the full emoji in the saved library. [Mac preview](../../preview/ark/mac/features/space-icon-search.png)

In the isolated Mac build, a background pin’s top-bar menu offered Change Icon and Rename. The pin gained 🚀 and a new title while the active split kept its focus. Escape discarded a second rename. After relaunch with the bottom bar, the pin retained both changes. Use Website Icon and Rename restored its previous appearance and title. The Mac build passed.

### Multi-tab selection in the horizontal bar · 1.0.374

In installed Arc, Command-clicking Harbor while Coast was active selected both nonadjacent rows. The menu offered Copy Links, Share 2 Items and Open in Split View. In Ark’s top bar, Command-clicking a pin beside an active two-pane split selected three sites. Copy Links produced the pin’s address followed by the two pane addresses. Shift-clicking across an intervening pin increased the menu count to four.

With Ark’s bottom bar, toggling the active split out of the range left only two pins highlighted. Their menu offered Share 2 Items and copied only their addresses. In a private window, Open in Split View displayed Coast and Harbor together while Station remained a separate tab. The test addresses were absent from the regular library after quitting. The Mac build passed. [Mac preview](../../preview/ark/mac/features/horizontal-tab-selection.png)

### Drag to reorder horizontal tabs · 1.0.375

In Ark’s top bar, dragging a two-pane split past Station kept both sites together and preserved a form draft. Dragging the split and Station as a selection moved them together in order. Two reordered pins retained their original folders. Dropping over the web page left the tab order intact.

In the bottom bar, dragging the split before Station and immediately pressing ⌘Z restored the previous order. A second move and Undo preserved the exact value of a focused form field. A pin dragged into Today stayed pinned. Quitting and relaunching Ark restored the saved row order, both panes and the selected pane. The Mac build passed. [Mac preview](../../preview/ark/mac/features/horizontal-tab-reorder.png)

Installed Arc’s private sidebar did not visibly reorder during the automated drag. Arc documents immediate ⌘Z after moving a sidebar tab. [Arc release notes](https://resources.arc.net/hc/en-us/articles/20498463803799-Arc-for-macOS-2021-Release-Notes)

### New Space emoji categories · 1.0.376

Installed Arc opened an eight-column emoji grid with eight category shortcuts under the search field. In Ark’s isolated Mac build, Flags showed country flags. Searching from that category for “woman technologist: medium skin tone” and pressing Return selected 👩🏽‍💻. Searching for “flag: India” then selected 🇮🇳. Cancelling dismissed the draft. The Mac build passed.

### Sidebar drag to split · 1.0.377

With Ark’s left sidebar in a private window, dragging Harbor onto the right end of Station opened Station on the left and Harbor on the right. After separating the pair, dropping Harbor onto the left end placed Harbor first. Station’s edited form value and focus survived both drops. The Mac build passed. [Mac preview](../../preview/ark/mac/features/sidebar-drag-to-split.png)

Arc documents choosing the pane order by dropping on either side of a target sidebar tab. In installed Arc’s private window, the automated drag selected Harbor but did not reproduce the split. The Ark checks used two individual Today tabs. [Arc release notes](https://resources.arc.net/hc/en-us/articles/20498293324823-Arc-for-macOS-2024-2026-Release-Notes)

### Option-click a grouped split · 1.0.378

Arc documents Option-click on a grouped sidebar tab to separate its sites. In installed Arc the private window offered Open in Split View for the selected sites, though the automated reference interaction did not verify separation. [Arc release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes)

In Ark’s top tab bar, Option-clicking the background Harbor and Keyboard Probe split restored two individual tabs. Station remained selected with its form field focused and its draft intact. Option-clicking two individual sites then formed an active three-pane split. One Option-click on the grouped row restored all three individual tabs, removed both dividers and preserved Station’s draft. The Mac build passed.

### Browsing history and Archive menu · 1.0.379

Installed Arc opened a History tab at `arc://history/` from Archive → View History. Ark’s Archive menu now opens `ark://history` in a reusable tab and opens archived tabs in the side panel. Each history row represents the most recent visit to a URL in the current profile.

In the isolated Mac build, a URL search found one local page and clicking it opened the exact address, including the query string. Updating another page’s title after loading made it searchable by the new title. Searching for its URL in a Space with the default profile returned no matches. Switching back to the original profile restored the match. Clear Archive showed a confirmation, and Cancel kept the archived Coast tab available to restore. In a private window, View History, View Archive and Clear Archive were disabled. The Mac build passed. [Mac preview](../../preview/ark/mac/features/browsing-history.png)

### History row actions · 1.0.380

Installed Arc offers a checkbox on each History row and an Actions menu with More from this site and Delete from history. Ark now supports exact-host filtering and confirmed deletion of one or more selected URLs in the current profile. Cancel kept the selected QA visit visible. Confirming removed it from the active search.

An immediate quit exposed a two-second delay that could bring removed visits back. After the fix, quitting directly after confirming a two-row deletion left exactly those two QA URLs absent on disk. A fresh BrowserKit store loaded from disk preserved the deleted page’s bookmark and the unrelated visit. A separate host-filter check excluded a newer URL that contained the hostname only in its path. The Mac build passed. [Mac preview](../../preview/ark/mac/features/history-row-actions.png)

### New Space and sidebar visibility · 1.0.381

Installed Arc focused the Space name, disabled Create for an empty draft and returned to its original Space on Cancel. In Ark’s top-tab layout, Escape previously left the floating sidebar covering the page after New Space had opened it.

In the rebuilt Mac app, Escape returned to Personal with the top tab bar visible. Creating Field review selected the new Space and closed the temporary sidebar. Opening the sidebar explicitly, choosing Add → New Space and clicking Cancel kept the sidebar open on Field review. The Mac build passed.

### Space draft across sidebar changes · 1.0.382

In installed Arc, hiding and locking the sidebar during New Space retained the typed name. In Ark’s top layout, closing and reopening the floating sidebar previously reset the name and disabled Create.

With the fix, the bottom-layout QA app retained Coastal mapping, the New Profile choice and its Field team name across closing and reopening the sidebar. Create opened Coastal mapping. A subsequent draft began empty with Create disabled and inherited Field team from the newly created Space. The Mac build passed.

### Empty and nested folder menus · 1.0.383

An empty folder in installed Arc offered Share Folder, New Nested Folder, icon, rename, duplicate, move and delete actions. Its menu omitted search, open-all and link-copy commands. Expanding the folder revealed no child rows.

In Ark’s isolated Mac library, Empty shelf retained Share Folder and New Nested Folder and omitted Search Folder, both copy commands and Open All. Reference shelf had one pin in a collapsed child and offered all four commands. Opening Search Folder and typing part of the saved URL found the nested pin while the parent stayed collapsed. The Mac build passed. [Mac preview](../../preview/ark/mac/features/folder-menu-search.png)

### Pinned page after a full Mac restart · verified on 1.0.383

In an isolated Ark app, Field notebook was pinned inside Reference shelf → Surveys. Opening Survey details navigated the selected pin away from its saved address. After typing an observation and quitting with ⌘Q, the saved pin retained its ID, folder ID and selection. Its URL pointed home and the interaction state for Survey details was cleared. A fresh launch rendered Field notebook at its saved address inside Surveys. [Mac preview](../../preview/ark/mac/features/pin-after-quit.png)

### Numbered shortcut hints · 1.0.384

With three local sites in each of two Spaces, ⌘2 selected the second tab, ⌃2 selected the second Space, and ⌘9 selected its last tab. After swapping modifiers in Settings, ⌘2 switched Spaces and ⌃1 selected the first tab. An app restart kept the chosen mapping. The rebuilt sidebar and Shortcuts settings showed the swapped modifiers and updated when the default was restored. After restoring it, ⌃2 then ⌘9 reached the last site in the second Space. The Mac build passed.

Version 1.0.385 — In the left sidebar, ⌘1–3 selected Station, Harbor and Coast in visible order. Collapsing the child folder moved Harbor to ⌘1 and Coast to ⌘2. Collapsing the parent moved Coast to ⌘1. Verified in the workspace Debug app with an isolated library.

In the bottom tab bar of the same build, ⌘1–3 selected Coast, Harbor and Station in strip order with the sidebar folders collapsed. Option-clicking Harbor paired it with Coast. ⌘2 then selected Station, and ⌘1 restored the two-pane split.

Version 1.0.386 — With ten local pins in the Mac bottom tab bar, ⌘9 selected Item 10 by default. Enabling the ninth-tab option in Settings → Shortcuts updated the shortcut summary immediately. After Settings closed, ⌘9 selected Item 9 and loaded its URL.

Version 1.0.387 — Installed Arc exposes “Include Favorites in ordering” under Shortcuts → Go to Sidebar Item 1. In Ark Dev with two local profile Favorites and a pin, ⌘1, ⌘2 and ⌘3 opened Harbor, Station and Coast. Repeating ⌘1 returned to Harbor. Turning the option off restored Coast to ⌘1.

Version 1.0.388 — Installed Arc exposed five distinctly named Favorites to accessibility. Before the change, Ark exposed its two same-host test Favorites as 127.0.0.1. The rebuilt Mac app exposed Harbor and Station by saved title, Port map by custom name, and 127.0.0.1 for a blank title. Clicking each named tile moved the selected accessibility trait to that tile.

### Convert a folder to a Space · verified on 1.0.388

From the context menu of a collapsed Reference shelf folder, Turn into Space opened a new Space named Reference shelf with its compass icon. Harbor became a root pin. The collapsed Surveys child folder retained Station, which appeared when the folder expanded. Switching to the original Space showed only its unrelated Coast pin. The saved library confirmed both Spaces shared the original profile and the converted parent folder was gone.

### Remove a populated folder · verified on 1.0.388

Installed Arc labels the folder action Delete. Ark’s Remove Folder on Surveys promoted its child folder Survey indexes and its Station pin to the Space root. The unrelated Harbor pin remained. The saved library confirmed both pins, the child folder and an empty Archive. In installed Arc, creating a disposable parent and a nested child, then choosing Delete on the parent, removed both rows. The adjacent New Tab row remained visible. This establishes a difference in child-folder handling. The populated-pin check below resolves this difference.

### Delete a populated folder · 1.0.389

In installed Arc, New Folder with 2 Items grouped two local test pins. Collapsing the folder hid both pins. Delete prompted for confirmation and explained that the tabs would be archived. Confirming removed the folder, and View Archive contained both local entries.

In Ark Dev, Cancel retained the collapsed Reference shelf folder. Confirming Delete Folder removed it and its Surveys child. The unrelated Coast pin stayed selected. Archive offered Restore Station notes and Restore Harbor notes. The saved library contained both archived tabs and only the unrelated pin. The Mac build passed.

After quitting and reopening the same build, Archive still offered both sites. Restoring Station and Harbor navigated to their original URLs, including the query string. The saved library contained both original tab IDs in Today in their original Space and profile. Archive was empty, the deleted folders stayed gone, and Coast remained pinned.

### Archive row addresses · 1.0.390

Installed Arc displayed the port and path of the archived loopback page. In Ark Dev, two rows titled Survey notes showed distinct harbor.html and station.html addresses, also exposed as accessibility values. Restoring station.html navigated to its original URL including the query and left harbor.html in Archive. The Mac build passed.

### Inline Archive filters · 1.0.391

Installed Arc kept filter controls and matching results visible together. Choosing a second Space replaced the first selection. In Ark Dev, Auto-Closed narrowed four entries to two. Selecting each of two Spaces showed only that Space’s automatic closure. Done preserved the result. Reopening the controls and deselecting the Space and reason restored two and then four entries. The Mac build passed.

### Open Favorites from the command bar · 1.0.392

Installed Arc showed a named Favorite in command-bar results with Switch to Tab. In Ark Dev, searching for almanac returned Harbor almanac and Station almanac on the same host. Choosing Harbor selected its Favorite tile and opened its saved address. With Harbor open, searching for Coastal pair returned one saved split result. Choosing it opened Harbor and Station in two WebKit panes with a 50% divider and focused Station. The Mac build passed. The sidebar also marked Station’s individual Favorite selected alongside the split tile.

### Saved split selection · 1.0.393

Before the fix, Ark marked both Station and Coastal pair selected while the split was open. After rebuilding and relaunching the same isolated library, only Coastal pair was selected. Clicking Station showed its standalone page and selected only Station. Reopening Coastal pair restored both pages with Station focused. Focusing Harbor updated the address and pane header while the sidebar continued to select only Coastal pair. The Mac build passed.

### Share from the Space heading · 1.0.394

[Arc’s Mac release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes) describe Share on hover over the Space title. Ark now shows a direct Share control on heading hover or keyboard focus. Activating the accessible control in the isolated Mac build opened the native share popover titled Favorite ordering with Copy and Edit Extensions. Cancelling dismissed the popover and returned to the original Space. The Mac build passed. With the Space options menu open, keyboard navigation selected Share Space. Return opened the native picker for Favorite ordering, and Escape dismissed it. Direct Tab focus on the heading’s Share button and pointer-only hover remain unverified.

### Pinned destination and Space heading checks · 1.0.395

One combined Mac build passed. With Station loaded and Harbor saved as the pin’s home, the return arrow exposed Harbor in both its accessibility value and help. Activating the arrow loaded Harbor, including its query string.

The Space heading now tracks continuous pointer movement and declares a keyboard activation focus stop. With macOS Keyboard Navigation enabled, Tab advanced from Extensions to Share Space in the sidebar. Space opened the native picker and focused Copy. Escape dismissed it. The original system Keyboard Navigation preference was restored. With keyboard focus off Share, moving the pointer into the Share area revealed its icon and label. Moving it away hid both again. The before, hover and after captures used the same build with no clicks during the sequence. [Mac hover preview](../../preview/ark/mac/features/space-share-hover.png)

### Recent-tab cycle · installed Arc baseline

In an isolated Arc window with six local addresses visited in ascending order, pressing and releasing Control-Tab switched from page 6 to page 5. Repeating returned to page 6. Reverse Control-Tab from there selected page 2, the fifth-most-recent site. Ark 1.0.395 renders five switcher rows at a time but computes the cycle over all eligible tabs. Its separate Recent Tabs picker has an eight-item limit.

Ark 1.0.396 matched the installed Arc sequence. With six tabs in an isolated Mac profile, the native key-event check found five candidates and selected pages 5, 6 and 2 in order. The same run verified selection on Control release, Escape cancellation in Little Ark, and focus and selection when switching between the two windows. The macOS Nx build passed.

Ark 1.0.397 adds Control-W while the recent-tab switcher is open, following the [Arc macOS release notes](https://resources.arc.net/hc/en-us/articles/20498377604887-Arc-for-macOS-2023-Release-Notes). The Mac build passed. In an isolated foreground run, all nine keyboard checks passed, including closing the highlighted Today tab while keeping the original page selected and four candidates available. A direct executable launch had inconsistent focus and reverse-cycle results. The Control-W reference for this change was the documented behavior.

### Differentiate Without Color in the tab switcher

An isolated AppKit window rendered the 1.0.400 switcher view with two synthetic tab rows. With the SwiftUI accessibility preference off, the selection had a background highlight alone. With it on, a single checkmark appeared beside Atlas and moved to Field Notes when the selected index changed. The fixture supplied the preference per view. System Settings and keyboard delivery were outside this check. [Mac preview](../../preview/ark/mac/features/control-tab-without-color.png)
