---
title: What's New
description: Ark beta candidate changes and features to try.
---

## 1.1.81 · My Ark and folder sync on Mac

Open About Ark directly below Software Update in My Ark. Settings search now takes you to the relevant controls for Spaces and split panes. Folder sync keeps remote tabs visible after relaunch and preserves a pin when you move it between profiles.

## 1.1.80 · Window controls and full-screen tabs on Mac

When you reveal the top or bottom tab bar, the window controls now line up with their docked position. In full screen, the top tab bar hides again when you move the pointer back onto the page.

## 1.1.79 · Fewer disk writes and better memory use on Mac

Ark skips unchanged session saves and groups rapid tab and Space switches into fewer writes. Switching tabs also avoids rebuilding hidden sidebar controls. When memory runs low, Ark unloads idle pages sooner while keeping active tabs, drafts and playing media open. Certificate checks run off the main thread, and collapsing the sidebar keeps the page inset consistent.

## 1.1.78 · More reliable tab switching on Mac

Fixed an issue that could make tabs stop responding to clicks or leave a blank page after switching tabs with the keyboard. The fix covers all four sidebar positions, including when you reveal the sidebar in fullscreen.

## 1.1.77 · Share a Space or folder as a link

Preview the pages in a Space or folder before sharing an encrypted copy. Anyone with the complete link can open it and import it as a new Space. Choose Update Link to share later changes or Revoke to stop future access. People keep copies they already saved.

## 1.1.76 · Faster Space switching after revealing a tab on Mac

After you use Reveal Current Tab, Ark stops looking for that tab when you switch Spaces. This keeps large Spaces responsive, especially with Bookmarks open.

## 1.1.75 · Faster navigation in large Spaces on Mac

Switching Spaces with Bookmarks open is faster when the tab bar is at the top or bottom. Ark now loads tab controls as you scroll and keeps drag targets in place, even in Spaces with thousands of pins.

## 1.1.74 · Faster Space switching with Bookmarks on Mac

Switching Spaces is faster with Bookmarks open and the tab bar at the top or bottom. You can drag a pin out of a folder and reorder it immediately. Switching Spaces during a drag cancels the move.

## 1.1.73 · Faster Spaces and smoother video on Mac

Switching Spaces and opening or closing pins is faster in large libraries. Reveal Current Tab and drag-and-drop work even when the sidebar has hundreds of rows.

Fixed a blank video after leaving fullscreen repeatedly on YouTube. Closing a pin while its video is in Picture in Picture now returns the video inline without reopening the floating player.

## 1.1.72 · Review Sign-Ins on Mac

Fixed a blank window when opening Review Sign-Ins from Settings or Move to Ark. Your profiles, sites and saved progress now appear when you reopen the window.

## 1.1.71 · Review your sign-ins on Mac

After importing, choose Help me sign in to my sites to open sites in the right profile. Check off each site as you go. Ark keeps your progress on this Mac. Sign-ins from your previous browser stay there.

Already imported? Go to Settings → General → Import Browser Data → Review Sign-Ins to start or resume without importing again.

## 1.1.70 · Apple Passwords and passkeys on Mac

In Settings → Passwords, add Apple’s iCloud Passwords extension to see matching accounts when you click a sign-in field. Review its permissions, then open Extensions → iCloud Passwords in the toolbar to verify with Apple. You may need to verify again after relaunching Ark.

You can also check passkey access and Touch ID availability. Turn on Prefer macOS AutoFill to pause Ark’s own fill and save prompts across all profiles. Your saved accounts stay in place.

## 1.1.69 · Keeping your Ark sign-ins when importing from Arc on Mac

The import screen and summary now explain what happens to website sign-ins. Your existing Ark sign-ins stay in place. For sites you used only in Arc, sign in again in Ark even if you imported saved passwords.

If a Space uses a different profile in Arc, Ark skips that Space and its associated archive items during re-import. To change the profile, choose Set Profile in Ark and import again.

## 1.1.68 · Repairing duplicate Arc imports on Mac

If Ark detects duplicate Arc profiles, you can review them in Settings → General. With browser sync off, Ark can back up the library and merge matching copies on the next launch. Your original profiles and website data stay in place.

Choose a saved account directly in a sign-in field. We removed “Fill Saved Password” from Page Tools and the page’s right-click menu. You can still manage saved accounts and authentication in Settings → Passwords.

## 1.1.67 · Importing from Arc on Mac

When you import again, Ark can recognise previously imported Spaces and archived tabs even if the local import record is missing. It also preserves Space emoji and maps more Arc icons.

If an extension is unavailable, you can still review and install the others. Ark now imports logins for sites with custom ports and only offers them on the same protocol, host and port.

## 1.1.66 · Split recovery and Private tabs on Mac

After archiving a Today split, press ⇧⌘T to bring back all its panes with the same layout and focus. The active pane’s outline now follows your Space colour.

In a new Private window, pressing Esc and then ⌘T no longer leaves an extra blank tab. Ark also asks before switching an existing Space to another profile.

## 1.1.65 · Split View on Mac

Press Esc while adding a pane to restore your previous layout. The active pane shows an outline and header controls, and ⌘L opens its address field over that pane. On narrow panes, controls move into the More menu to keep the domain readable.

## 1.1.64 · Nested folders on Mac

Expanded folders keep the same row spacing at every level. Drag a split between a folder and its parent to move both panes together.

## 1.1.63 · Split tabs and media on Mac

Drag a pin onto a Today tab to open a split in Today. The original pin stays in its folder. If you unload a split under a collapsed folder, the other tab you returned to stays visible.

Hover over the media stack in the sidebar or the waveform in the top or bottom tab bar to control playback. Only tabs playing in another Space show its name.

The Welcome film now follows light and dark mode and fits narrow windows. Pause, resume or replay it from the Welcome page.

## 1.1.62 · Software Update on Mac

Open Settings → General → Software Update, or click the update status in My Ark. Under Automatic Updates, choose how often Ark checks for updates and whether it downloads them in the background. On the same page, you can read What’s New, follow a download or cancel it during the transfer.

Ark’s icon now follows your Mac’s icon style in About, Settings and Welcome. The installer uses the same background in light and dark mode.

## 1.1.61 · Background updates on Mac

In Settings → My Ark, choose how often Ark checks for updates and whether it downloads them in the background. You can see the download progress and cancel at any time during the transfer.

When an update is ready, choose Relaunch Now, Relaunch When Idle or Install on Quit. Relaunch When Idle waits until all Ark windows are out of sight and calls, media playback and downloads have finished.

## 1.1.60 · Agent setup and sidebar media on Mac

In Settings → Advanced → Agents, choose Claude Code, Codex, Cursor or Other to see just the setup steps for that client. Ark remembers your choice.

The Space switcher no longer shows a horizontal scrollbar. Media controls sit closer to the switcher and show each site's icon. You'll see the Space name only when the playing tab is in another Space.

## 1.1.59 · Coding agents on Mac

In Settings → Advanced → Agents, copy setup details for Claude Code, Codex or Cursor and see which agents have contacted Ark this session. Ark keeps your token hidden and lets you retry if another app is using the port.

Approving the tab list lets an agent see which Space each tab belongs to. Reading a personal tab still requires separate approval. Stop now also cancels actions that are still preparing to run.

## 1.1.58 · Large Arc imports on Mac

Ark can import larger Arc sidebars and restore nested split views with up to six panes. If an earlier import kept only part of a split, import again to bring the panes together without duplicating tabs.

The migration summary now groups skipped items by reason and explains which Arc-only items and split layouts Ark couldn’t reproduce exactly.

## 1.1.57 · Import from Arc on Mac

Choose Full to bring over your Arc profiles, Spaces, themes, icons, favourites, pins, folders, split views, history and archived tabs. Choose Custom to pick the profiles, Spaces and data you want. The summary shows what Ark imported, updated or skipped. Repeat the import to pick up changes without duplicating items.

In Storage → Archive, filter by Little Ark or Unassigned to review tabs without a Space. Restore a shared Space separately to keep your current tabs intact. Ark now keeps up to 1,000 archived tabs.

## 1.1.56 · Notifications on Mac

Update messages, call controls and other notifications now stack in the bottom-right corner and move clear of the sidebar or tab bar when you reveal it. Click × to cancel an update check or dismiss “Ark is up to date”.

## 1.1.55 · Address entry on iPad

Opening the keyboard in portrait keeps the tab layout steady. You can open another tab and type a full address without losing focus.

## 1.1.54 · Settings on Mac

The Settings sidebar now has 13 pages in six groups. Find New Tab under Tabs, Links & Routing and Audio & Video under Browsing, and Agents under Advanced.

Press ⌘F to search Settings. Each result shows where the setting lives. Use Back and Forward to revisit pages and filtered results, or press Esc to return to where you started your search.

## 1.1.53 · New Tab and address entry

When you run the iPad app on Mac, opening New Tab or editing the current address no longer closes Ark unexpectedly.

On iPhone and iPad, autocomplete previews the rest of an address without changing what you type. Press Tab or the right arrow to accept it, or keep typing.

## 1.1.52 · Checking for updates on Mac

Choose Check for Updates from the Ark menu to see progress at the bottom of your window. If Ark is up to date, the message disappears on its own.

In Settings → My Ark, you can see when Ark last checked, cancel a check or try again if the connection fails.

## 1.1.51 · About Ark and Credits

Open About Ark from the Ark menu on Mac or from Settings on iPhone and iPad. You can copy your version information, read release notes and browse third-party licences offline.

On Mac, type `ark://credits` in the address bar to open Credits directly.

## 1.1.50 · Address entry and synced tab order

On iPhone and iPad, you can type a full address quickly without autocomplete replacing characters as you type.

When a new device joins sync, an empty Today list now preserves the order of tabs from your other device. You can still reorder or clear those tabs.

## 1.1.49 · One membership card across devices

Use the pencil in My Ark to choose the name on your card. With iCloud available, your saved name, design and earliest issued date follow you across Mac, iPhone and iPad. Your anniversary stamps follow that date, even when browser sync is off.

Each iCloud account has its own card. Sign out to use a separate local card, or sign back in to see your original card again.

## 1.1.48 · Your Ark membership card

Your card now stays the same across Spaces, profiles and private windows on each device. The front shows your five most recent anniversary stamps, with older ones fading into the background. Flip the card to see your stamp collection or save either side as a PNG.

Open Settings → My Ark on Mac, or find My Ark under About in Settings on iPhone and iPad.

## 1.1.47 · Tab menus and sharing on Mac

Right-click a tab, pin or favourite and choose Share to see your Mac’s sharing options. In Split View, you can share all the links in pane order or choose one page under Tab Options. File → Share opens the macOS share sheet for the focused page or Peek preview.

Find split controls under View and pin, favourite and folder actions under Tabs. Close Other Tabs now keeps the whole split together. You can also rename a Space, change its profile or edit its theme from the Spaces menu.

## 1.1.46 · Space icons, profiles and sharing on Mac

New Spaces show the default dot until you choose an icon. Space menus now line up emoji and symbols beside the Space names, so you can tell Spaces apart even when they share an icon.

Choose Set Profile → New Profile… to create a profile and assign it to the Space. You’ll find Share as File under Share Space and Share Folder. Share as Link is temporarily disabled.

## 1.1.45 · Confirming Space deletion on Mac

Ark now asks before moving a Space to Trash from Settings or the Space icon’s right-click menu. The confirmation stays open when you move the pointer away from a sidebar revealed on hover. Click Cancel or press Esc to keep the Space.

## 1.1.44 · Renaming Spaces on Mac

When you choose Rename Space, you can start typing right away. A sidebar revealed on hover now stays open while you edit, even if the pointer moves over the page. Press Return or click away to save, or press Esc to cancel.

## 1.1.43 · New Space theme preview on Mac

When you create a Space, the dot beside Choose a Theme now previews the gradient or solid colour you selected, just as it does in Settings.

## 1.1.42 · Closing New Space on Mac

With tabs at the top or bottom, click Hide Sidebar or Cancel, or press Esc or ⌘S to discard a New Space draft. The theme preview closes and you return to the same page. Your tab bar stays docked or set to reveal on hover.

## 1.1.41 · Window controls and sidebar reveal on Mac

The window controls now appear and hide with the sidebar or tab bar. They sit at the outer edge of either sidebar and at the left end of the top or bottom tab bar. The address header stays clear in Developer Mode and Split View.

If you open New Space from a sidebar revealed on hover, click Hide Sidebar or press ⌘S to cancel the draft and return to your page. Reveal on Hover stays on.

## 1.1.40 · Pinned tabs and New Space on Mac

The top and bottom tab bars now show only Today tabs. Find favourites and the current Space’s pins in Tools → Bookmarks. Split tabs stay together when you drag them.

Click the new stacked icon in the left or right sidebar to create a Space directly. Hiding the sidebar cancels the draft and returns you to your page. Locking the sidebar keeps your draft open.

## 1.1.39 · Bookmarks, Storage and downloads on Mac

Bookmarks are now pinned tabs. With tabs at the top or bottom, open Tools → Bookmarks for your profile’s favourites and the current Space’s pins. Drag split tabs together into folders or back to Today. Use the Space picker to find or create a Space.

Open Storage to search visited pages and closed tabs in Archive. Trash keeps deleted Spaces, folders, pins and favourites on this Mac for 30 days.

Hover over the ⌘ button in any layout to see recent downloads. Click Stop to pause a file, then Resume to continue where you left off. Supported downloads can resume after you reopen Ark, except in private browsing. If a site can’t resume, Retry starts over.

## 1.1.38 · Site Controls and Spaces on Mac

With tabs at the top or bottom, click the sliders to open Site Controls for the focused page. Click the address in the page header to edit it. When the header is hidden, the address appears beside the sliders.

Open the floating sidebar with the button beside the Space selector. The menu now shows names alongside emoji, and the app menu has a single Settings entry that respects your shortcut.

## 1.1.37 · Liquid Glass search on Mac

Press ⌘T, ⌘L or ⌘K to open a larger search field with native Liquid Glass. Your favourites and keyboard shortcuts work as before. Addresses and labels stay readable over light and dark pages.

## 1.1.36 · Tab dragging and more room for pages on Mac

With tabs at the top or bottom, drag one or more tabs to reorder them, drop a tab at the edge of a page to open Split View, or drag tabs out to a new window. Split panes stay together when you move them.

Regular pages and New Tab now hide the site header by default. Hover over a tab to see the domain or press ⌘L for the full address. Developer Mode and Split View keep their headers.

## 1.1.35 · Switching Spaces on Mac

With more than five Spaces, the switcher shows dots for inactive Spaces. Hover over a dot to see its icon, name and shortcut. Drag to reorder Spaces, or hold near either end to scroll through a longer list. Liquid Glass tooltips also show shortcuts across Ark’s browser controls.

## 1.1.34 · A new Ark icon

Ark’s new icon adapts to light, dark, clear and tinted appearances on Mac, iPhone and iPad.

## 1.1.33 · Sync and Archive

Choose whether Today tabs mirror across devices, appear as links from other devices, or stay on this device. Find history, archived tabs and recently closed tabs together in Archive. History & Archive sync is optional and starts off.

## 1.1.32 · Mac beta updates

The Mac beta can check for signed updates. You can choose whether Ark checks automatically in Settings.

## 1.1.31 · iOS 26 and iPadOS 26

You can now use Ark on devices running iOS 26 or iPadOS 26.

## 1.1.30 · Ark’s Mac icon

Ark’s new icon appears in Finder, the Dock, and My Ark.

## 1.1.29 · Mac passkey support

On supported websites, you can now create a passkey in macOS Passwords and use it to sign in from the signed Mac app.

## 1.1.28 · Split tabs in collapsed folders

Return to a split inside a collapsed folder to see its panes together in one sidebar row. The last individual tab you visited stays visible alongside the split, including in nested folders.

## 1.1.27 · Liquid Glass folder preview

The collapsed-folder preview uses macOS Liquid Glass and follows the browser window’s light or dark appearance across Space themes.

## 1.1.26 · Collapsed folders

Hover over a collapsed folder to see its tabs and when you last used them. Returning to a tab shows it beneath the folder while its siblings stay tucked away.

## 1.1.25 · Returning to tabs and using the sidebar

Switch back to a page with a focused text field and keep your place. In the floating sidebar, hover over a Today tab to see its close button. Double-click the empty space below your tabs to open New Tab, or use Clear above the New Tab row to close eligible background tabs.

## 1.1.24 · Swipe between Spaces

Drag sideways on the trackpad to preview the neighboring Space. Lift to switch, or slide back to stay in the current Space.

## 1.1.23 · Sidebar hover highlights

Space and folder headers now clear their highlight as soon as the pointer leaves, including when the sidebar is revealed from the window edge.

## 1.1.22 · Floating sidebar checks

Mac QA now checks each pane’s close button in two- and three-pane splits. It also unloads a folder pin and reopens the saved page from the same row. Both checks cover left and right sidebars.

## 1.1.21 · Close the active tab from the floating sidebar

The active tab’s close button appears as soon as you reveal the sidebar. You can click it without first hovering over the tab title.

## 1.1.20 · Sidebar hover reveal

Favorites and pinned tabs now slide in with the floating sidebar when you hover at either window edge.

## 1.1.19 · Floating sidebar

Hover at the window edge to reveal the sidebar. Click a Space icon or swipe between Spaces while it stays open. Drag its inner edge to resize it, double-click the edge to restore the default width, or choose Lock Sidebar to dock it at that width.

## 1.1.18 · Space colors on empty pages

Empty pages and empty split panes pick up a subtle tint from your Space color or gradient. Turn off Space tint for a neutral background.

## 1.1.17 · Reorder Spaces from the sidebar

Drag a Space icon along the bottom of the sidebar to change its position. Your current Space stays selected, and the new order is saved.

## 1.1.16 · Clearer drag targets

Folder drop targets have a thin outline, and Space-colored drag indicators use stronger contrast in light and dark appearances.

## 1.1.15 · Drag feedback follows your Space color

Tab and folder drag previews, insertion lines, and split targets use the current Space’s color. Turn off Space tinting to use the Mac accent color instead.

## 1.1.14 · Drag tabs between folders and Today

Drop a Today tab on a sidebar folder’s name to pin it there. Drag a pin back below New Tab to return it to Today.

## 1.1.13 · A shorter What’s New

My Ark shows the latest five releases. Choose **View all releases** or enter `ark://whats-new` in the address bar to read the complete history offline.

## 1.1.12 · Open-folder preview while dragging

Drag a tab or folder over a collapsed sidebar folder and its icon opens to show it can accept the drop. Move away and the icon closes. Drop inside and the item moves into the folder while it stays collapsed. This works on either side of the window.

## 1.1.11 · What’s New is up to date

You can now find the changes for every 1.1 release here and in Settings → My Ark → What’s New.

## 1.1.10 · Folder icons respond to drops

Drag over the center of a sidebar folder to see its icon grow. A collapsed folder’s icon fills while it can receive the drop, then returns to its outline when you move away or let go.

## 1.1.9 · See where a folder will land

A line between folders marks a reorder. A highlight across a folder row marks a drop inside it.

## 1.1.8 · Move folders out of other folders

Drag a nested folder into the sidebar gutter to move it out. Its subfolders move with it.

## 1.1.7 · Keep the sidebar tint while dragging

Tab and folder drag previews keep the sidebar’s translucent hover tint while you move them.

## 1.1.6 · Consistent folder and tab previews

Dragging a folder shows its icon and name in the same row style as a dragged tab.

## 1.1.5 · Arc split import verification

This patch verified split import against 25 saved Arc sidebar snapshots.

## 1.1.4 · Keep tabs in place when a split is full

If a folder split has reached its row or column limit, dropping a tab onto it leaves the tab in its original sidebar section.

## 1.1.3 · Add a tab to an existing split

Drop another tab onto a split pane. The preview shows which side the new pane will occupy.

## 1.1.2 · Split by dragging onto the page

Drag a sidebar tab toward the edge of a browser pane to preview and create a split.

## 1.1.1 · Easel drawing and export fixes

Single-click doodle dots and Easel note exports now work correctly.

## 1.1.0 · Sidebar moves, Arc import and Site Controls

Move selected tabs between Today and folders while preserving their order and keeping split tabs together. Imported Arc splits survive a quit and relaunch. If you use Dark Pages, Site Controls lets you keep an individual site’s original colors. Shared collections support revocable links.

## 1.0.402 · Choose a folder search result with the keyboard

Use Up or Down in Mac folder search to highlight a pin, then press Return to open it. Typing a new search starts at the first matching pin.

## 1.0.401 · Site icons in folder search

Mac folder previews and folder search show each pin’s sidebar icon, including custom emoji and symbols on pins in nested folders.

## 1.0.400 · Space themes in the Mac tab switcher

Holding Control-Tab shows the Space tint or gradient in the switcher when theme tinting is enabled. With Differentiate Without Color enabled in macOS, a checkmark identifies the highlighted tab.

## 1.0.399 · Join Zoom meetings from Calendar previews

Google Calendar previews in the Mac sidebar now offer **Join** for standard Zoom meeting invitations and invitations on an organization’s Zoom subdomain. Opening the invitation preserves its embedded passcode.

## 1.0.398 · Join Teams meetings from Calendar previews

An open Google Calendar event in the Mac sidebar preview can show **Join** for a Microsoft Teams meeting. Ark opens the meeting link shown in the event, including its passcode or invitation details.

## 1.0.397 · Close a tab from the switcher

While holding Control in the Mac tab switcher, press W to close the highlighted tab. Closing a pinned site keeps its pin.

## 1.0.396 · Cycle through five recent tabs

Hold Control and press Tab or Shift-Tab to move through up to five recent tabs. Release Control to switch, or press Escape to cancel.

## 1.0.395 · Pinned destinations and Space sharing

The return arrow on a pinned tab identifies its saved destination. The Space heading reveals Share on pointer hover and supports keyboard focus.

## 1.0.394 · Share from the Space heading

Hover over a Space name in the Mac sidebar and click Share to open the system share picker.

## 1.0.393 · Switch between a Favorite and a saved split

A saved split keeps its sidebar highlight when you focus either pane. Clicking an individual Favorite for the same site opens that Favorite independently.

## 1.0.392 · Open Favorites from search

Mac command-bar results show each Favorite’s custom name or saved page title. Selecting a Favorite returns to its site in the current Space or opens its saved split.

## 1.0.391 · Filter Archive in place

The Mac Archive panel keeps results visible while you filter by closure reason and Space. Click a selected filter again to clear it. Done returns to search with the filters applied.

## 1.0.390 · See page paths in Archive

Mac Archive rows show the host, port and page path beneath the title. This helps distinguish pages with the same title before restoring one.

## 1.0.389 · Delete a sidebar folder

On Mac, deleting a folder removes its nested folders. When it contains pinned tabs, Ark asks for confirmation and moves those tabs to Archive.

## 1.0.388 · Identify sidebar Favorites by name

VoiceOver uses each Favorite’s custom name or saved page title and identifies the selected Favorite. Pages from the same site can now be distinguished by their titles.

## 1.0.387 · Number Favorites first

In Mac Settings → Shortcuts, turn on **Include Favorites in numbered tab shortcuts** to count the current profile’s Favorites before its tabs. A shortcut opens the same site or saved split as clicking its Favorite.

## 1.0.386 · Choose what the 9 shortcut opens

In Mac Settings → Shortcuts, choose whether the 9 shortcut opens the ninth tab or the last tab. The default is the last tab. The choice also applies when Control is assigned to tab shortcuts.

## 1.0.385 · Number tabs in their displayed order

With grouped tab numbering enabled, vertical sidebars count pins in expanded folders before root pins and skip collapsed folder contents. Top and bottom tab bars count their displayed rows, including each split as one entry.

## 1.0.384 · Numbered shortcut hints

Space buttons and Shortcuts settings show the current Command and Control assignments. The shortcut summary also identifies 9 as the shortcut for the last tab.

## 1.0.383 · Folder menus reflect their contents

Empty folders keep their sharing and organization actions. Search, open-all and copy-links actions appear when the folder or its subfolders contain eligible tabs.

## 1.0.382 · Keep a Space draft while adjusting the sidebar

Hide and reopen the sidebar while creating a Space to continue with the same name and profile choice. A new profile’s draft name is retained too.

## 1.0.381 · Return from New Space

When New Space temporarily opens the sidebar, creating or cancelling the Space returns you to your previous tab layout.

## 1.0.380 · Manage browsing history

Use a History row’s menu to show more pages from that host or delete its visits. Select multiple rows to remove them together. Bookmarks stay saved.

## 1.0.379 · Find a visited page

Choose Archive → View History to search pages visited with the current profile and reopen one in the current Space. View Archive opens closed tabs. Clear Archive asks for confirmation.

## 1.0.378 · Option-click to separate split tabs

Option-click a grouped split in the sidebar or horizontal tab bar to separate all its pages. You can separate a background group while keeping the current site in view.

## 1.0.377 · Drag sidebar tabs into Split View

With the sidebar on the left or right, drag a tab onto the left or right end of another site row to place the two pages side by side. The highlighted half shows where the dragged page will appear. Drop above or below a row to reorder it.

## 1.0.376 · Browse sidebar emoji by category

Choose among eight emoji categories when setting a Space, folder or site icon. Search across categories by name, including country flags and skin-tone variants.

## 1.0.375 · Drag tabs along the top or bottom bar

Drag a tab before or after another tab in the same section. A split moves as one row, and dragging a selection keeps its tabs in order. Pins stay pinned, and tabs keep their folders. Press ⌘Z immediately after a move to restore the previous order.

## 1.0.374 · Select tabs across the Mac tab bar

In the top and bottom tab bars, Command-click individual pins and Today tabs or Shift-click a range. Right-click the selection to copy its links, change its icons or open its sites in Split View. A grouped split contributes all its panes. If you’ve set Command-click to open a pin in a new tab, that preference still applies.

## 1.0.373 · Find a sidebar icon by name

When creating a Space or changing a sidebar icon on Mac, search for an emoji such as **rocket** or switch to **Icon** to find a symbol. Press Return to use the first match. You can also paste an emoji directly. In the top and bottom tab bars, right-click a tab to rename it or change its icon.

## 1.0.372 · Keep the active pane when opening a tab menu

Right-clicking a split in the top tab bar keeps the same site focused while you use its menu or move the split to another window.

## 1.0.371 · Move a split to a new window

On Mac, right-click a grouped split in the sidebar and choose **Open Split in New Window**. Its pages move together with their layout and focused pane. A private split opens in a private window.

## 1.0.370 · Private browsing and Favorites

Private windows keep their tabs out of your profile’s Favorites. The sidebar and command bar offer the Favorites action in regular windows.

## 1.0.369 · Type immediately in the Mac command bar

After pressing ⌘T or ⌘L, you can start typing an address immediately, including when a website’s text field has focus.

## 1.0.368 · Sidebar menus for selected tabs

Right-click multiple Mac sidebar tabs to see actions for the selection. Two or more Today tabs can be pinned together, and selected pins can move to a folder together, including the panes of a collapsed split. Right-click a single tab to rename it or change its site settings.

## 1.0.367 · Mute selected tabs

On Mac, select multiple sidebar tabs and choose **Mute** to silence them together. The command applies to tabs playing audio. When all eligible tabs are muted, choose **Unmute** to restore their sound.

## 1.0.366 · Change icons for selected tabs

On Mac, select several sidebar tabs and choose **Change Icon…** to give them the same emoji or symbol. **Use Website Icon** restores each tab’s own icon.

## 1.0.365 · Share selected tabs or remove multiple pins

On Mac, select several sites and choose **Share Items** to export them together as an Ark collection. Pins share their saved addresses. **Remove Pins** returns all selected pins to Today in sidebar order.

## 1.0.364 · Create a folder from selected tabs

On Mac, select pins and ordinary Today tabs together, then choose **New Folder with … Tabs** from the sidebar menu. Today tabs become pins inside the new folder. Use ⌘Z to return them to Today.

## 1.0.363 · Move selected tabs between Spaces

Select multiple sidebar tabs on Mac, then choose **Move to** to send them to an existing or new Space. Pins and Today tabs keep their relative order within each section. Selecting every pane in a split moves its layout with it.

## 1.0.362 · Keep Arc folder icons

Importing Arc’s sidebar JSON keeps folder emoji and maps supported Arc icons to native symbols, including Code and Construction. Unrecognized icons use Ark’s default folder appearance.

## 1.0.361 · Arc import feedback

Importing an Arc sidebar file reports how many Spaces and Favorites were added. Reopening a file with nothing new gives a separate message.

## 1.0.360 · Bring an Arc sidebar file to Mac

Choose **Import Arc Sidebar File…** from the menu or command bar. Choose `StorableSidebar.json` to bring over Favorites, profile assignments, pins and open tabs. With `Arc Data Export.md`, Ark creates a Space for each top-level heading and saves web links as pins under their exported folders, including the heading named Favorites. Markdown omits individual tab roles and profile IDs.

## 1.0.359 · Share saved pins

When you share a folder, each pin opens at its saved address. Visiting another page inside the pin keeps that page’s address and title out of the shared file.

## 1.0.358 · Identify shared collections by name

Share Folder and Share Space suggest a JSON filename that includes the collection name, such as `Ark - Reading.json`.

## 1.0.357 · Copy nested folder links in sidebar order

Copy All Links, Copy All Links as Markdown, and Share Folder now list nested pins in the same order as Open All Tabs in Folder, including pins inside collapsed folders.

## 1.0.356 · Open large pin folders in the background

Open All Tabs in Folder shows how many tabs it opened. With deferred background loading enabled, Ark adds the whole folder to Today in one operation and loads each page when you select it.

## 1.0.355 · Show newly created pull requests in active folders

After you create a GitHub pull request in Ark for Mac, it appears in each GitHub Live Folder that was active in the Space when you submitted it. Each folder keeps its own filters.

## 1.0.354 · Refresh the selected GitHub Live Folder

When a Space contains multiple GitHub Live Folders, Refresh updates the folder you chose. Each active folder refreshes in the sidebar, and paused copies wait for you to activate them.

## 1.0.353 · Cancel stale sidebar tab drops

Closing a tab or moving it to another Space while dragging cancels its pending drop. Changing the Space’s profile also cancels an in-progress tab or Favorite drop.

## 1.0.352 · Keep Favorite edits during a drag

Reordering a Favorite preserves edits made while dragging. Switching Spaces or removing the destination folder during a drop cancels the move.

## 1.0.351 · Restore split Favorites from an Ark backup

An all-Spaces JSON backup now keeps a split Favorite’s panes, divider positions, focused pane, name and icon.

## 1.0.350 · Export every site in a split Favorite

Export bookmarks as HTML to take a saved split Favorite to another browser. Its web links appear together in a folder named after the Favorite, in pane order.

## 1.0.349 · Keep Favorite pages visible across profiles

When a Space changes profile, its open Favorite pages become ordinary tabs in Today. Moving a Favorite page to another Space also keeps it visible if the destination uses a different profile or already has that Favorite open.

## 1.0.348 · Keep pins when moving between Spaces

Move a pinned site to another Space to keep its saved address. Pins from a folder appear at the top level of the destination Space.

## 1.0.347 · Duplicate and share a saved split Favorite

Right-click a saved split tile and choose **Duplicate Saved Split** to open an independent copy in Today with the saved pane arrangement. **Copy Links** and **Share Split View** include every saved address in pane order and use your link-cleaning preference.

## 1.0.346 · Split actions in the top and bottom tab bars

Right-click a split tab to add a pane, change its orientation, duplicate it, or save the split as a Favorite. The tab’s close button closes the group. For a split of pinned sites, it unloads the pages and keeps the pins.

## 1.0.345 · Move a pinned split between Spaces

Use **Move to** on a pinned split to take its panes and divider positions to another Space. Within a profile, its Favorite follows unless the destination already has a split for that Favorite. Across profiles, the original Favorite stays in its profile, and you can save the moved split as a Favorite in the new profile.

## 1.0.344 · Join a Google Meet from the sidebar

Hover over an open Google Calendar pin or Favorite. When a visible event includes a Google Meet call link, choose **Join** to open the call in a new tab in the same Space. Selecting the event title still opens the event in Calendar.

## 1.0.343 · Reopen split tabs after clearing Today

Use **Reopen Closed Tab** after **Clear Today’s Tabs** or **Close Other Tabs** to bring back complete split layouts, including their divider positions. The tab you kept stays selected.

## 1.0.342 · Keep playing tabs when clearing Today

On Mac, **Clear Today’s Tabs** and auto-archive keep tabs with active media, including media playing in an embedded frame. A split stays together when one of its sites is playing. Once playback stops, the tab can be cleared normally.

## 1.0.341 · Restore an archived tab to its Space

Choose **Restore** in the Mac Archive to reopen a tab in its original Space. Ark switches there and names the destination in a toast. Little Ark entries and tabs whose original Space was deleted reopen in the current regular Space. [Mac preview](../../../../../preview/ark/mac/features/archive-original-space.png)

## 1.0.340 · Move split folders between Spaces

A split moved with its folder keeps its panes and divider positions. Within one profile, its Favorite follows the move unless the destination already has a split linked to that Favorite. When moving across profiles, you can save the moved split as a separate Favorite.

## 1.0.339 · Duplicate a folder with split sites

On Mac, choose **Duplicate** on a folder to copy its nested folders, pins and complete split layouts. Opening a copied split restores its pane arrangement, divider sizes and focused site. If a pane belongs outside the folder, the copied site stays a separate pin.

## 1.0.338 · Folder icons in previews

The icon you choose for a folder now appears beside its name when you drag it or search its pinned tabs. [Mac preview](../../../../../preview/ark/mac/features/folder-custom-icon.png)

## 1.0.337 · Standard previews for account pins

Gmail and Google Calendar pins use the standard pin preview when account previews are turned off, the tab is sleeping, or it has redirected to another host. The pinned tab thumbnails preference still controls this fallback. Favorites show their usual tooltip when an account preview is unavailable.

## 1.0.336 · Mail and calendar previews on Mac

Hover over a pinned or favorite Gmail or Google Calendar tab that is already open in the current Space. Choose an unread message or calendar event to open it in that tab. The preview lists up to five items from the loaded page. You can turn it off in sidebar preview settings. [Gmail preview](../../../../../preview/ark/mac/features/gmail-tab-preview.png) · [Calendar preview](../../../../../preview/ark/mac/features/calendar-tab-preview.png)

## 1.0.335 · Fold pinned tabs on Mac

Click **Pinned Tabs** in the sidebar to fold or expand the section for that Space. With tabs above or below the page, use the Space menu. Folding keeps your page open and skips hidden pins when you cycle or select tabs by number. [Mac preview](../../../../../preview/ark/mac/features/folded-pins.png)

## 1.0.334 · Open a folder from the Mac command bar

Press ⌘K and type **Open** followed by a folder name. Each result shows its path in the current Space. Choose a folder to search its pins, including pins in nested folders, then press Return to open the first match. [Mac folder search](../../../../../preview/ark/mac/features/open-folder-command.png)

## 1.0.333 · Unread counts on Mac Favorites

A Favorite can now show the unread count from its open tab’s title in the current Space. Gmail-style inbox counts also appear on square pins. Counts above 99 display as **99+**. [Favorite tile](../../../../../preview/ark/mac/features/favorite-unread-badge.png)

## 1.0.332 · Empty workspace previews on Mac

Hover over a Linear, Notion, Figma or Confluence pin or Favorite in a fresh profile. The preview now tells you when that profile has no recent pages for the site. [Mac preview](../../../../../preview/ark/mac/features/empty-workspace-preview.png)

## 1.0.331 · Sidebar preview placement on Mac

Pin, Favorite and folder previews now open toward the page when you dock the sidebar on either side of the browser.

## 1.0.330 · Open a copied address on Mac

Choose **Paste URL as New Tab** from Edit or the command bar to open a copied web address in the current Space. The Ark shortcut is ⌥⌘V.

## 1.0.329 · Paste a link into a Mac folder

Copy a web address, right-click a regular sidebar folder and choose **Paste URL as New Tab**. Ark adds the link as a pin and expands the folder. Your current page stays open.

## 1.0.328 · Copy and reopen a Mac Peek

While a Peek is open, press ⇧⌘C to copy its address or ⌥⇧⌘C to copy its title and address as a Markdown link. When multiple sidebar tabs are selected, **Copy Links** copies those tabs together.

Press ⇧⌘T after dismissing a Peek to open its address again in the same Space. If you closed a tab more recently, Ark restores that tab first. Pressing ⌘Z immediately after dismissal also reopens the Peek when browser controls have focus. [Reopened Peek](../../../../../preview/ark/mac/features/reopen-peek.png)

## 1.0.327 · Recent pages from Mac sidebar pins

Hover over a Linear, Notion, Figma or Confluence pin or Favorite to see up to five recently visited pages from its browser profile. Choose a page to open it in a new tab. For Confluence Cloud, the list stays within the pinned Atlassian workspace’s wiki.

In **Settings → General → Previews Settings…**, choose which hover previews appear for folders, pinned-tab thumbnails and recent pages. [Recent pages](../../../../../preview/ark/mac/features/recent-pages-preview.png) · [Preview settings](../../../../../preview/ark/mac/features/preview-settings.png)

## 1.0.326 · Mac sidebar and Peek

Use the three buttons beside a Mac Peek to close it, keep it as a tab, or open it next to the source in Split View. Press ⌘O or ⌘Return to keep the page as a tab. [Mac preview](../../../../../preview/ark/mac/features/peek-actions.png)

When a pin has navigated away from its saved address, Command-click its return arrow to go home. A standalone pin keeps its live page in Today. A pin in a split keeps its pane and opens the previous address in a new Today tab.

Right-click a collapsed folder and choose **Search Folder…** to find a pin by title or URL, including pins in nested folders. Press Return to open the first match. [Mac folder preview](../../../../../preview/ark/mac/features/folder-search-nested.png)

Rename a folder directly in the sidebar, or drag it above or below a Live Folder to reorder it. Sharing a Space from the sidebar now includes its profile name when it uses a named profile.

## 1.0.325 · Start a Pull Requests folder from GitHub

On Mac, submitting GitHub’s pull-request creation form and landing on the new pull request adds it to a **Pull Requests** Live Folder in the source Space. Opening an existing PR leaves your sidebar alone. Private browsing and paused subscriptions are excluded. [Mac preview](../../../../../preview/ark/mac/features/github-created-pull.png)

## 1.0.324 · Filter a GitHub Live Folder by repository

Right-click **Pull Requests** in the sidebar and choose **Repositories**. Hide one repository while keeping its organization’s other pull requests visible. Turn the repository on again to show its cached pull requests. The choice belongs to that Space. [Mac preview](../../../../../preview/ark/mac/features/github-repository-filter.png)

## 1.0.323 · Keep working drafts when duplicating tabs

On Mac, right-click a loaded tab or split and choose **Duplicate**. Ordinary text fields and text areas retain your edits on the copied page. You can then edit each copy independently. Password forms and fields marked with autocomplete hints such as **off** are excluded from draft copying. [Mac preview](../../../../../preview/ark/mac/features/sidebar-duplicate-drafts.png)

## 1.0.322 · Peek from Mac pins and Favorites

Shift-click a web link to preview it while keeping your page and draft open. A plain click on a link to another host from a pin or Favorite also opens Glance by default. General settings lets you reassign the gesture or turn it off. With Peek set to Off, Shift-click opens a separate window and respects private browsing. [Mac preview](../../../../../preview/ark/mac/features/peek-favorite.png)

## 1.0.321 · Open a link in a Mac window

Right-click a web link and choose **Open Link in Little Ark** for a compact window or **Open Link in New Window** for a full browser window. A link opened in a new window from private browsing stays private. Closing Little Ark with ⌘W returns to the original page with its draft intact. [Mac preview](../../../../../preview/ark/mac/features/link-menu-little-ark.png)

## 1.0.320 · Duplicate sidebar sites on Mac

Right-click a site or a selection of sites and choose **Duplicate**. Each copy appears beside its original. A copied pin stays in its folder. Duplicating a split row creates a second group with its own panes and dividers. The copy retains the page’s Back history. Unsubmitted text can stay only in the original tab. [Mac preview](../../../../../preview/ark/mac/features/sidebar-duplicate.png)

## 1.0.319 · Split View in private windows on Mac

Command-click two private sites in the sidebar and choose **Open in Split View**. The pane headers use the same split and resize controls as a regular window. The layout belongs to that private window and expires when it closes. Right-click a link and choose **Open Link in Split View** to load it alongside the current page. [Mac preview](../../../../../preview/ark/mac/features/private-split.png)

## 1.0.318 · Archive selected Today tabs on Mac

Command-click the tabs you want and choose **Archive Tabs**. **Archive Other Tabs** keeps every selected site. **Archive Tabs Above** starts above the first selected row, and **Archive Tabs Below** starts below the last. In a private window, **Close Tabs** closes the selected sites without adding them to Archive. [Mac preview](../../../../../preview/ark/mac/features/sidebar-bulk-archive.png)

## 1.0.317 · Work with several sidebar tabs on Mac

Command-click individual sites or Shift-click a range across pinned and Today tabs. **Copy Links** (⇧⌘C) copies one address per line in sidebar order and follows your Clean Links preference. To tile two to six selected sites together, right-click the selection and choose **Open in Split View**. [Mac preview](../../../../../preview/ark/mac/features/sidebar-selection.png)

## 1.0.316 · Save a Split View as one Favorite

Choose **Add Split to Favourites** from a pane’s **…** menu or a split row’s context menu. Click the resulting tile to return to the live split. In another Space using the same profile, the tile opens the saved addresses with their pane order, divider positions and focus. Right-click the tile to rename it, change its icon or copy all its links.

## 1.0.315 · Split Favorites on Mac

Option-click a Favorite to open it beside the current page. Option-click its tile again to detach that pane. From an empty Space, choose **Open in Split View** on a Favorite to open it beside a blank pane with the address field ready. [Mac preview](../../../../../preview/ark/mac/features/favorite-split.png)

## 1.0.314 · Search archived tabs on Mac

Open **History → Archived Tabs** to search closed pages by title or address. Filter by automatic or manual closure, by Space, or by Little Ark. Closing an ordinary Today tab or a regular Little Ark page adds it to Archive. Restoring a tab removes its archive entry.

## 1.0.313 · Keep incoming links in their profile

When Ark reuses an open page for a link from another app, it looks in the destination Space’s browsing profile. Private previews stay private. Next Tab and Previous Tab in Little Ark cycle through previews in the same profile.

## 1.0.312 · Choose a Space from Little Ark

Press **⌘O** to move the current page into the Space named in the Little Ark toolbar. Use the arrow beside it to search for another Space. Spaces using the same profile keep the live page. Choosing a different profile opens the address in that profile’s browsing session.

## 1.0.311 · Mac sidebar and site controls

Click the site icon beside the address to share the page, edit a Boost, capture part or all of the page, or change its picture-in-picture setting. On a loaded HTTPS page, choose **Certificate** to inspect the certificate supplied by WebKit.

Right-click an empty area of the sidebar to create a folder or change the Space’s profile. Drag a nested folder onto the Space heading to move it back to the top level. Right-click a site or folder and choose **Move to** to send it to another Space.

## 1.0.310 · Mac layout and settings

Mac settings now have a searchable category sidebar and an Interface page. Choose a left or right sidebar, or show a tab bar above or below the page while keeping the sidebar for organizing tabs. Split panes have refreshed headers and buttons to add or remove a pane.

## 1.0.309 · Restore mirrored tabs

When Ark opens a fresh Mac window after a restart, it avoids listing multiple saved copies of the same mirrored tab.

## 1.0.308 · Tabs across Mac windows

In Mac General settings, optionally show the same ordinary web tabs in each window of a Space. Each window keeps its own page; private tabs remain local to their window.

## 1.0.307 · Download details for extensions

On Mac, extensions can see a download's final address and content type when available, including after restart.

## 1.0.306 · Extension callback errors

On Mac, callback-based extensions can inspect errors from more browser APIs instead of treating failed operations as successful.

## 1.0.305 · Reading-list extension events

On Mac, loaded extensions with reading-list permission can receive events when regular Saved entries are added, changed or removed.

## 1.0.304 · Reading-list extensions

On Mac, extensions with reading-list permission can manage regular saved pages. Saved entries can also be marked read or unread from the panel.

## 1.0.303 · Rotate Easel images

On Mac, rotate an Easel image clockwise from its card menu. Annotations rotate with the image.

## 1.0.302 · Saved page previews on Mac

Saved pages can show a locally stored preview of the page when it was saved. Previews stay on the Mac.

## 1.0.301 · Saved pages across devices

Newly saved regular web pages can participate in Ark’s configured sync. Older Saved entries remain local because their original privacy context is unknown; private pages stay local.

## 1.0.300 · Saved pages on Mac

Save regular web pages for later and open or remove them from the new Saved panel on Mac.

## 1.0.299 · Extension storage events

On Mac, loaded extensions with storage-device permission can receive mounted-volume attach and detach events.

## 1.0.298 · Extension storage information

On Mac, extensions with storage-device permission can request mounted volume names and capacity.

## 1.0.297 · Extension browsing data controls

On Mac, extensions with browsing-data permission can request supported website-data and history removal for the active regular profile.

## 1.0.296 · Sidebar bookmarks

On Mac, the optional bookmarks bar can be placed in the sidebar as rows or compact icons.

## 1.0.295 · Bookmarks bar

On Mac, optionally show profile bookmarks above the page, with folder menus and options for icons only or new tabs only.

## 1.0.294 · Profile bookmark cleanup

On Mac, deleting a website profile also removes its locally stored bookmarks.

## 1.0.293 · Bookmark import dates

On Mac, bookmark HTML imports retain available creation dates. Search bookmark JSON without dates is kept with an unknown creation date.

## 1.0.292 · Firefox-family bookmark folders

On Mac, importing bookmarks from a Firefox-family browser also brings their folders into the Bookmarks panel.

## 1.0.291 · Bookmark suggestions

On Mac, bookmarks in the current regular profile can appear in address and New Tab search results.

## 1.0.290 · Move bookmarks by dragging

On Mac, drag bookmarks onto folders or before links, or use the top-level drop target to move them out of a folder.

## 1.0.289 · Import bookmark HTML

On Mac, the Bookmarks panel can import bookmark HTML files alongside Search bookmark JSON, preserving nested folders.

## 1.0.288 · Export bookmarks

On Mac, export the current profile’s bookmark folders to HTML for import into other browsers. Ark reports links omitted from the export.

## 1.0.287 · Find and open bookmarks

On Mac, search bookmark titles and addresses, copy a saved address, or open a folder’s links in background tabs.

## 1.0.286 · Import Search bookmarks

On Mac, import a Search bookmarks JSON file from the Bookmarks panel to bring its folders and links into the current profile.

## 1.0.285 · Recent bookmarks

New Mac bookmarks retain their creation time for extension recent-bookmark queries. Removed-folder events include their saved descendants.

## 1.0.284 · Extension bookmark events

On Mac, loaded extensions with bookmark permission can receive bookmark creation, change, move and removal events for the active regular profile.

## 1.0.283 · Extension bookmark changes

On Mac, extensions with bookmark permission can create, edit, move and remove bookmarks in the active regular profile.

## 1.0.282 · Extension bookmark reads

On Mac, extensions with bookmark permission can read and search the active regular profile’s bookmark folders.

## 1.0.281 · Import bookmarks on Mac

Imported bookmarks appear in the Bookmarks panel. Chromium and Safari imports also preserve their bookmark folders.

## 1.0.280 · Organize bookmarks on Mac

Edit bookmark addresses, move items between folders, and change their order in the Bookmarks panel.

## 1.0.279 · Bookmarks on Mac

The Bookmarks panel can save pages in profile-specific folders. Create nested folders, rename or remove items, and open saved pages in a new tab.

## 1.0.278 · Extension history events

On Mac, loaded extensions with history permission can receive ordinary profile visit and removal events.

## 1.0.277 · Extension history changes

On Mac, extensions with history permission can add and remove visits in the active ordinary profile. Bookmarks are retained.

## 1.0.276 · Extension history search

On Mac, extensions with history permission can search the active ordinary profile’s history and read its most recent recorded visit for a URL.

## 1.0.275 · Extension top sites

On Mac, extensions with top-sites permission can read the active ordinary profile’s frequently visited sites.

## 1.0.274 · Extension session updates

On Mac, loaded extensions with sessions permission can receive changes to the recently closed list.

## 1.0.273 · Extension sessions

On Mac, extensions with sessions permission can list and restore recently closed ordinary web tabs.

## 1.0.272 · User-script coordination

On Mac, user-script registration operations are coordinated across an extension’s open contexts.

## 1.0.271 · User-script registration

On Mac, extension user-script operations wait for restoration and recover registrations if saving a removal fails.

## 1.0.270 · Extension user scripts

On Mac, extensions with user-script permission can register, update and execute scripts in the page’s main world. The restricted user-script world remains unsupported.

## 1.0.269 · Password-manager setting updates

On Mac, loaded password-manager extensions can receive changes to Ark’s automatic password-save setting.

## 1.0.268 · Password-manager extensions

On Mac, a password-manager extension with privacy permission can suppress Ark’s automatic save offer without changing your saved preference.

## 1.0.267 · Display changes for extensions

On Mac, loaded extensions with display permission can receive display-configuration change events.

## 1.0.266 · Extension display information

On Mac, extensions with display permission can read connected display names, geometry and basic attributes.

## 1.0.265 · Extension system information

On Mac, extensions with the corresponding permissions can read basic processor and memory information.

## 1.0.264 · Extension font information

On Mac, extensions with font settings permission can read the installed font list and compatibility defaults.

## 1.0.263 · Extension idle detection

On Mac, extensions with idle permission can check whether the session is active, idle or locked.

## 1.0.262 · Extension search targets

On Mac, extensions can direct a search to a specific ordinary tab.

## 1.0.261 · Extension search

On Mac, extensions with search permission can search using Ark’s selected search engine in an ordinary tab or window.

## 1.0.260 · Extension power controls

On Mac, extensions with power permission can request that the system or display stay awake. Ark releases their requests when they unload.

## 1.0.259 · Show extension downloads

On Mac, compatible extensions can reveal an available download in Finder. Ark also saves the Downloads list when quitting.

## 1.0.258 · Mac download history

Completed ordinary downloads remain in the Mac Downloads list after Ark restarts. Clearing history removes their saved source addresses; removing a list entry keeps the file.

## 1.0.257 · Extension download search

On Mac, extensions with download permission can search the current session’s ordinary downloads. Private-tab downloads stay excluded.

## 1.0.256 · Extension download events

On Mac, compatible extensions can receive creation and state-change events for downloads they start.

## 1.0.255 · Extension download progress

On Mac, extension download searches include received bytes, known total size and finished file size.

## 1.0.254 · Extension downloads

On Mac, compatible extensions can find and cancel downloads they started during the current session.

## 1.0.253 · Extension notification clicks

On Mac, notification clicks can be delivered to the owning loaded extension.

## 1.0.252 · Extension permission checks

On Mac, extensions must declare the notification, download or side-panel permission before using the corresponding Ark bridge.

## 1.0.251 · Extension notifications

On Mac, compatible extensions can list and update their own notifications.

## 1.0.250 · More contact form labels

On Mac, contact filling recognizes more Spanish, French and German field labels and avoids common mail-composition fields.

## 1.0.249 · Contact names

On Mac, contact filling uses the system's preferred full-name format.

## 1.0.248 · Blank split backgrounds

On Mac, blank panes in Split View now use your blank-tab background.

## 1.0.247 · Mobile background presets

On iPhone and iPad, choose solid and gradient blank-tab background presets.

## 1.0.246 · Blank-tab backgrounds on mobile

On iPhone and iPad, choose a solid colour, gradient or local image for blank tabs in Settings.

## 1.0.245 · Reopen the selected Easel

On Mac, reopening Easels returns to the latest selected board, including after switching windows.

## 1.0.244 · Capture to the selected Easel

On Mac, page links and captures go to the Easel you most recently selected.

## 1.0.243 · Capture pages to Easels

On Mac, capture a regular web page to an Easel from the page menu, File menu or command bar.

## 1.0.242 · Easel card names and colors

On Mac, rename Easel cards and choose a color for note cards from their header menu.

## 1.0.241 · Arrange Easel cards

On Mac, use a card header’s menu to duplicate it or move it in front of or behind other cards.

## 1.0.240 · Resize Easel cards

On Mac, resize Easel cards using their lower-right handle. Sizes are saved and included in board exports.

## 1.0.239 · More split controls

On Mac, cycle focus through split panes or reverse their order from the Tabs menu or command bar. Both actions can be assigned shortcuts.

## 1.0.238 · Import Search Home sites

On Mac, import sites from Search’s Home bookmark folder into the current profile’s New Tab tiles. Existing tiles are kept.

## 1.0.237 · Private browsing icons

On Mac, icons fetched for private tabs are kept out of the shared in-memory icon cache.

## 1.0.236 · New Tab site privacy

On Mac, New Tab site tiles use already-cached icons without requesting icons when the field opens. Duplicate or excessively long site addresses are rejected.

## 1.0.235 · Keep Peek with its tab

On Mac, optionally keep a Peek with its source tab when switching tabs. Its media pauses while the preview is hidden.

## 1.0.234 · Fading scrollbars

On Mac, optionally use scrollbars that fade when scrolling stops, regardless of the system scrollbar preference.

## 1.0.233 · Mouse navigation

On Mac, use supported mouse Back and Forward buttons to navigate page history.

## 1.0.232 · High-refresh pages

On Mac, choose whether supported pages use higher refresh rates, including an option to enable them only on power.

## 1.0.231 · Extension companion connections

On Mac, extension workers can wait for their companion-app connection and keep it active while in use.

## 1.0.230 · Focus split panes

On Mac, use Control-Command-Left or Right to move focus between split panes. The shortcuts can be changed in Settings.

## 1.0.229 · Split View shortcut

On Mac, press Option-Command-N to add a blank split pane. You can change the shortcut in Settings.

## 1.0.228 · Blank split panes

On Mac, Option-click the active sidebar tab to open a blank page beside it. The Tabs menu can add a blank pane to an existing split too.

## 1.0.227 · Split tabs from the sidebar

On Mac, Option-click another sidebar tab to add it to Split View, or Option-click a split pane to remove it.

## 1.0.226 · Notes after updates

On Mac, Ark can show its release notes once after an update. Change this in General settings.

## 1.0.225 · What’s New in Ark

On Mac, read the release notes offline from General settings.

## 1.0.224 · Open links in the background

On Mac, use **Open Link in Background Tab** in a page's link menu to keep reading the current page.

## 1.0.223 · Open links privately

On Mac, use **Open Link in Private Tab** in a page's link menu to open it in a private session.

## 1.0.222 · Split links from the page menu

On Mac, use **Open Link in Split View** from a page's link menu to open it beside the current page.

## 1.0.221 · Open links in Split View

On Mac, optionally open a link beside its source with Option-click. Choose a different modifier for Peek when enabling this option.

## 1.0.220 · Site notifications

On Mac, turn site notifications off in Privacy settings while keeping your site permission choices for later.

## 1.0.219 · Pinned tab counts

On Mac, pinned tiles show an unread count when a live page places one at the start of its title.

## 1.0.218 · Tab group contrast

On Mac, the high-contrast tab title setting also applies to Today group names.

## 1.0.217 · Tab title contrast

On Mac, keep sidebar tab titles at full contrast even when sleeping tabs are dimmed.

## 1.0.216 · Extension companion connections

On Mac, eligible Chrome extensions that declare companion-app access as optional can also connect to their registered apps.

## 1.0.215 · Extension companion apps

On Mac, eligible Chrome extensions can communicate with a registered companion app when both the extension and the app allow the connection.

## 1.0.214 · Chrome extension packages

On Mac, Ark checks a Chrome Web Store package’s publisher signature against the requested extension ID before installing or updating it.

## 1.0.213 · Background presets

On Mac, choose from solid-colour and gradient presets for blank-tab backgrounds.

## 1.0.212 · Background controls

On Mac, choose exact blank-tab colours, adjust gradient direction and intensity, or remove your copied image.

## 1.0.211 · Blank-tab backgrounds

On Mac, choose a solid colour, gradient or your own image for blank tabs in General settings.

## 1.0.210 · Page scrolling

On Mac, optionally reduce the bounce at page edges while retaining horizontal panning on zoomed pages.

## 1.0.209 · Embedded games

On Mac, pointer lock can follow a trusted interaction inside a supported embedded game. Escape returns focus to the game so WebKit can release the pointer.

## 1.0.208 · Browser games

On Mac, supported games can lock the pointer after you interact with the active page. Press Escape to release it.

## 1.0.207 · Full-screen tab shortcuts

On Mac, tab-switching and new-tab shortcuts can leave a full-screen webpage and return you to the browser window.

## 1.0.206 · Full-screen page return

On Mac, Ark keeps a full-screen page’s place while you switch tabs, so it can return to the browser window when full screen ends.

## 1.0.205 · Full-screen browsing

On Mac, optionally keep the browser window available on its desktop while a video is full screen on another.

## 1.0.204 · Full-screen reminder

On Mac, the Escape reminder closes when the full-screen page or window closes by another route.

## 1.0.203 · Full-screen Escape

On Mac, optionally require two Escape presses to leave a full-screen window or webpage.

## 1.0.202 · Open tabs from the launcher

On Mac, selecting an open-tab suggestion in the global launcher returns to that tab, including when preview-window mode is enabled.

## 1.0.201 · Global launcher suggestions

On Mac, the global launcher shows local matches as you type. Use the arrow keys or click a result to open it.

## 1.0.200 · Global launcher

On Mac, choose separately whether results from the global address launcher open in a preview window.

## 1.0.199 · Address selection lists

On Mac, contact filling can replace an untouched default selection while preserving choices you made in the form.

## 1.0.198 · More contact suggestions

On Mac, opt-in contact suggestions can appear on recognizable contact fields even when a page omits autocomplete labels.

## 1.0.197 · Contact suggestions

On Mac, turn on contact suggestions in Passwords settings to offer contact filling under supported fields. Ark asks before accessing Contacts or filling a form.

## 1.0.196 · Sign-in forms

On Mac, Ark can keep track of a user-entered password when a site replaces its password field during sign-in.

## 1.0.195 · Saving sign-ins

On Mac, Ark can offer to save the last password you entered on pages with multiple password fields.

## 1.0.194 · More sign-in pages

On Mac, saved account suggestions recognize more labelled username fields alongside passwords, including supported pages without an HTML form.

## 1.0.193 · More contact pages

On Mac, contact filling also works on supported pages that group their fields without an HTML form.

## 1.0.192 · Contact form visibility

On Mac, contact filling skips hidden, clipped and covered fields.

## 1.0.191 · More contact forms

On Mac, contact filling can recognize common field labels and input types when a form omits autocomplete labels.

## 1.0.190 · Address forms

On Mac, contact filling supports empty address selection lists and keeps shipping and billing fields in their selected section.

## 1.0.189 · Choose contact details

On Mac, choose which email address, phone number and postal address to use when filling a form from your Contacts card.

## 1.0.188 · Fill contact details

On Mac, use **Fill My Contact Details** to review details from your own Contacts card and fill recognized, empty fields in the selected form.

## 1.0.187 · More sign-in forms

On Mac, Ark can offer to save user-entered credentials when a site submits a sign-in form through JavaScript.

## 1.0.186 · Multi-step sign-in

On Mac, Ark can offer saved account names on eligible email-first sign-in pages.

## 1.0.185 · New-password fields

On Mac, saved sign-ins stay out of new-password fields while accommodating sites that mislabel their sign-in forms.

## 1.0.184 · Sign-in field detection

On Mac, Ark avoids offering or filling saved sign-ins in fields marked for one-time verification codes.

## 1.0.183 · Saved sign-ins

On Mac, Ark skips the save offer when the same password is already stored for the account.

## 1.0.182 · Fewer password prompts

On Mac, a successful fill authentication is remembered for the same site for one minute. Locking the screen, sleeping or switching users clears it.

## 1.0.181 · Password fill settings

On Mac, choose whether Ark asks for device authentication before filling a saved account. Authentication remains on by default.

## 1.0.180 · Imported password preferences

On Mac, browser password imports also carry over sites where you chose not to save passwords.

## 1.0.179 · Choose where to save passwords

On Mac, choose **Never for This Site** on a save offer. You can allow offers again in Passwords settings.

## 1.0.178 · Account suggestions

On Mac, saved-account suggestions can fill supported username fields, including the first step of a sign-in.

## 1.0.177 · Related sign-in pages

On Mac, saved accounts and multi-step sign-ins can match related subdomains of the same site.

## 1.0.176 · Multi-step sign-ins

On Mac, Ark can retain the account name briefly when a site asks for it before the password.

## 1.0.175 · More sign-in forms

On Mac, password save offers also support Enter and common sign-in buttons when a site does not submit a standard form.

## 1.0.174 · Save sign-ins

On Mac, Ark can offer to save a password after a submitted sign-in leaves its password field. Control this in Passwords settings.

## 1.0.173 · Passwords in embedded sign-ins

On Mac, saved account suggestions also work in same-origin embedded sign-in frames.

## 1.0.172 · Saved account suggestions

On Mac, saved accounts for a site appear when you focus its password field. Select an account and authenticate to fill it.

## 1.0.171 · Password field menu

On Mac, right-click a password field to save or fill an Ark password.

## 1.0.170 · Save a password from a page

On Mac, use **Save Password from Page** in the View menu to save a focused password after confirming its account and authenticating.

## 1.0.169 · Fill a saved password

On Mac, use **Fill Saved Password** from the View menu, choose an account and authenticate to fill a focused password field.

## 1.0.168 · Find saved accounts

On Mac, search saved passwords by website or account in Passwords settings.

## 1.0.167 · Copy saved passwords

On Mac, copy a saved password from the unlocked Passwords screen. Ark clears it after 30 seconds if the clipboard has not changed.

## 1.0.166 · Firefox password imports

On Mac, Passwords settings can import Firefox-family profiles without a primary password. Protected profiles can be imported from a CSV export.

## 1.0.165 · More browser password imports

On Mac, Passwords settings can also import from supported Opera, Chrome pre-release and other Chromium browser profiles.

## 1.0.164 · Import browser passwords

On Mac, Passwords settings can import from supported Chromium browser profiles after macOS grants access to their Safe Storage key.

## 1.0.163 · Password CSV import

On Mac, import passwords from a CSV file in Passwords settings. Existing Ark accounts are kept.

## 1.0.162 · Password lock

On Mac, the Passwords screen locks when the screen locks, when the Mac sleeps, or after one minute.

## 1.0.161 · Password storage

On Mac, add and remove Ark passwords in Settings after authenticating. Password import and page autofill are still being built.

## 1.0.160 · Arc Space icons

Imported Arc Spaces now retain a matching icon on Mac, iPhone and iPad.

## 1.0.159 · Read-only AppleScript

On Mac, apps allowed to automate Ark can read non-private tab addresses and names, and the current Space and profile.

## 1.0.158 · Browser profile imports

On Mac, bookmarks and history from a separate Ardia, Yab or Dia profile retain their profile grouping even when Spaces are not imported.

## 1.0.157 · Ardia folder imports

On Mac, Ardia folder membership is indexed once when importing Spaces with many tabs.

## 1.0.156 · Imported profiles

On Mac, Spaces and favourites imported from separate Ardia, Yab and Dia profiles retain their profile grouping.

## 1.0.155 · Imported Space icons

On Mac, supported Space icons from Ardia and Yab are retained. Yab open tabs also use their current address.

## 1.0.154 · Ardia and Yab import

On Mac, imports from Ardia and Yab now bring favourite tiles into Favourites and carry over recognised Space colours.

## 1.0.153 · Dia Space colours

On Mac, importing Spaces from Dia now carries over recognised Space colours.

## 1.0.152 · Suggestion sources

Choose whether suggestions come only from your selected search engine or also from Ark’s additional sources.

## 1.0.151 · Search suggestion requests

Suggestion requests do not follow redirects or use stored cookies and credentials.

## 1.0.150 · Search suggestion privacy

Filters address-like input, local paths, site shortcuts and likely credentials from remote suggestion requests. Ordinary searches can still receive suggestions when enabled.

## 1.0.149 · Video autoplay

On Mac, optionally require a click before videos play, including muted videos.

## 1.0.148 · Search suggestion selection

On Mac, Up Arrow releases an automatically selected suggestion so Return uses what you typed.

## 1.0.147 · Middle-button scrolling

On Mac, optionally click the middle mouse button on a page and move the pointer to scroll.

## 1.0.146 · Mouse-wheel scrolling

On Mac, optionally smooth the movement from a notched mouse wheel. Trackpads and modified wheel gestures keep their normal behavior.

## 1.0.145 · Sized site pop-ups

On Mac, optionally open site pop-ups that request a size in a small window. Private pop-ups stay private when opened as a tab.

## 1.0.144 · Active tab address

On Mac, optionally show the active tab’s site in the sidebar. Unsecured and potentially deceptive addresses are marked.

## 1.0.143 · Grouped tab shortcuts

On Mac, optionally count folded tab groups and split rows as single numbered shortcut targets.

## 1.0.142 · Tab shortcut hints

On Mac, optionally show tab numbers in the sidebar while holding the tab shortcut modifier.

## 1.0.141 · Command-click pins

On Mac, optionally Command-click a pin to open its page in the background. If the pin has navigated away, Ark keeps the current page in Today and returns the pin to its saved page.

## 1.0.140 · Command field input

The Mac command field handles commands safely when the current system event is not a keyboard event.

## 1.0.139 · Find tabs from New Tab

On Mac, optionally find open tabs while typing in New Tab. Return switches to the first match; Up Arrow lets you open or search what you typed instead.

## 1.0.138 · New Tab suggestions

The optional recent places view avoids loading top sites when they are not shown.

## 1.0.137 · Recent places in New Tab

On Mac, optionally show recent pages that are not already open when opening a new tab. Private Spaces do not show recent history.

## 1.0.136 · Incoming links on launch

On Mac, choosing Spaces for links received while Ark starts opens them in the first browser window.

## 1.0.135 · Incoming link sources

On Mac, incoming links retain the sending app when macOS provides it, so source-app routing and the Space chooser can identify it.

## 1.0.134 · Choose a Space for incoming links

On Mac, optionally choose which Space opens a link from another app. The chooser can remember the last Space for a site or save a routing rule.

## 1.0.133 · Space shortcuts across windows

Hidden Spaces no longer retain active numbered shortcuts when switching Mac windows.

## 1.0.132 · Space menu updates

The Mac Space menu and its numbered shortcuts now follow Spaces as they are added, renamed, reordered and removed.

## 1.0.131 · Space number shortcuts

On Mac, choose Command-1–9 for Spaces and Control-1–9 for tabs.

## 1.0.130 · Mac favorite previews

Recent-page previews close and discard outdated results when a Space changes profiles during a lookup.

## 1.0.129 · Recent page previews

Mobile recent-page previews discard outdated results when a Space changes profiles during a lookup.

## 1.0.128 · Address editing from pinned tiles

The Mac active-tab address option also works on pinned tiles.

## 1.0.127 · Edit an active tab’s address

On Mac, choose to open the address editor when clicking the active sidebar tab.

## 1.0.126 · Site fonts and accents on mobile

On iPhone and iPad, choose a font and accent color for a site in the site-style editor.

## 1.0.125 · Site-style preview

On iPhone and iPad, previewing a hidden element collapses the editor so you can inspect the page. End Preview returns to the editor.

## 1.0.124 · Accessible site-style controls

On iPhone and iPad, VoiceOver identifies the page element affected by each Preview and Restore control.

## 1.0.123 · Foreground link order

On Mac, links opened in front beside their source keep their opening order when you return to the source tab.

## 1.0.122 · Foreground link position

On Mac, choose whether links opened in front appear beside their source or use the new tab position.

## 1.0.121 · Links opened in front

On Mac, links and page-created tabs opened in front stay outside split panes and retain their source tab group.

## 1.0.120 · New tab position

On Mac, choose whether new tabs appear at the top or bottom of Today.

## 1.0.119 · Background links in split view

On Mac, links opened from a pinned split pane now appear after the split rather than between its panes.

## 1.0.118 · Background tab order

On Mac, links opened consecutively in background tabs stay in the order you opened them and remain in their source tab group.

## 1.0.117 · Rename the active tab

On Mac, an optional setting lets you click the active sidebar tab to rename it.

## 1.0.116 · Arc profile-aware import

Newly imported Arc Spaces and favourites keep their profile separation. On Mac, imports use the selected Arc profile for bookmarks and history as well.

## 1.0.115 · More Zen workspace icons

On Mac, Zen workspace import now recognizes more built-in icons and emoji variants.

## 1.0.114 · Download cleanup

On mobile, Ark now releases its active-download tracking when a download finishes or fails.

## 1.0.113 · Sleeping tabs on mobile

On iPhone and iPad, an optional setting dims the labels and icons of sleeping tabs.

## 1.0.112 · Remember folded tab groups

On iPhone and iPad, regular tab groups now keep their folded state when Ark reopens.

## 1.0.111 · Arc sidebar files on mobile

Arc sidebar imports on iPhone and iPad now coordinate reads with the Files provider.

## 1.0.110 · Extension notification clearing

On Mac, extension notification clearing now reports whether the notification existed.

## 1.0.109 · Import empty Arc Spaces

Arc sidebar imports now retain empty Spaces and report malformed sidebar files on Mac.

## 1.0.108 · Import Arc Spaces on mobile

On iPhone, iPad and iPhone Duo, choose a transferred Arc `StorableSidebar.json` in Settings to import Spaces, pinned folders, tabs and favourites.

## 1.0.107 · Stable recent-page previews

Recent-page previews now use a consistent order when visits have the same timestamp.

## 1.0.106 · Keep quickly reopened pins live

On Mac, reopening a pin while its close is finishing keeps its live page available.
On Mac, a normal quit saves wandered pins at their pinned pages for the next launch.
On iPhone, iPad and iPhone Duo, closing a pin that has wandered now returns it to its saved page.

## 1.0.105 · Return closed pins home

On Mac, closing a pinned tab that has navigated away now returns it to its saved pinned page after unloading.

## 1.0.104 · Re-enable folder previews

On Mac, re-enabling folded-folder previews now respects a pointer already resting on a folder.

## 1.0.103 · Control folder previews

On Mac, General settings can turn off the hover preview for folded pin folders.

## 1.0.102 · Recent pages for favourites

On iPhone, iPad and iPhone Duo, touch and hold a favourite to open recent pages from that site in the current website profile.

## 1.0.101 · Protect unsaved Easel edits

On Mac, Ark retries saving Easel edits when quitting and asks before discarding them if the save still fails.

## 1.0.100 · Retry Easel saves

On Mac, Easels now warn when edited notes, drawings or card positions could not be saved, and offer a retry while keeping those changes open.

## 1.0.99 · Safer Easel changes

On Mac, creating or renaming an Easel and adding a page, note, or doodle now reports a save failure instead of showing an unsaved change as complete.

## 1.0.98 · Safer Easel image changes

On Mac, adding or removing an Easel image now checks that the board was saved before completing the change.

## 1.0.97 · Clearer Boost restore controls

On Mac, each changed element’s Restore button now identifies that element to VoiceOver.

## 1.0.96 · Recover Zen session backups

Mac imports skip incomplete Zen session files and continue to a usable backup or older profile data.

## 1.0.95 · Consistent Zen imports

Older Zen Spaces and pins are read from the same database copy during a Mac import.

## 1.0.94 · Lighter Zen imports

Older Zen profile imports skip unrelated binary database fields while reading Spaces and pins.

## 1.0.93 · Restore larger tab batches

Mac keeps each bulk close together in recent history, including batches larger than 30 tabs.

## 1.0.92 · Keep the chosen tab in front

On Mac, Close Other Tabs selects the tab you chose, and restoring the closed batch keeps it selected.

## 1.0.91 · Restore closed tab batches

On Mac, Reopen Closed Tab restores tabs closed together by Close Other Tabs or Clear Today in one step.

## 1.0.90 · Reopen tabs reliably

Reopening a just-closed Mac tab no longer lets its pending close unload the restored page.

## 1.0.89 · Reopen tabs in place

On Mac, reopening a closed tab returns it to its previous Space and position when the Space still exists.

## 1.0.88 · Keep the last tab

On Mac, an optional General setting keeps an empty tab when the last page closes.

## 1.0.87 · More Zen Space appearance

Zen imports carry single-color Space hues and map supported Space icons to Ark symbols.

## 1.0.86 · Bring Zen Space gradients

Zen Space imports retain supported gradient colors, angle and texture on Mac.

## 1.0.85 · Keep older Zen session tabs

When importing an older Zen profile, open tabs from unknown or missing Spaces are retained in the first imported Space.

## 1.0.84 · Import older Zen Spaces

Mac imports can now read Spaces, folders, pins and favorites from older Zen profile databases.

## 1.0.83 · Zen import refinement

Zen imports leave Live Folder items out of ordinary pins and place pins with unknown Spaces in the first imported Space.

## 1.0.82 · Keep imported groups folded

On Mac, groups that were collapsed in a Firefox or Zen session remain folded in the Ark window receiving the import.

## 1.0.81 · Import tab groups

On Mac, Firefox and Zen session imports preserve named groups of open tabs as Ark Today groups.

## 1.0.80 · Restore pin previews

Turning pinned-tab hover previews back on now restores the preview when the pointer is already over a pin.

## 1.0.79 · Control pinned-tab previews

On Mac, turn pinned-tab hover previews on or off in General settings. Turning them off also closes an open preview.

## 1.0.78 · More responsive Spaces imports

On Mac, reading and validating a Spaces backup now happens in the background so the window can remain responsive during larger imports.

## 1.0.77 · Easels across windows

When an Easel is deleted in another Mac window, the current window switches its controls to an available board.

## 1.0.76 · Delete an Easel

Remove an Easel from its board menu after confirming. Images still used by another Easel are kept.

## 1.0.75 · Faster Boost updates

Boosts now do less repeated work when guarded hidden elements are checked after page changes.

## 1.0.74 · Reorder folded groups

Dragging a folded tab-group row in the Mac sidebar now keeps that window's group members together. Dropping another tab before a folded group preserves its boundary.

## 1.0.73 · Keep folded groups after reopening

The first Mac window now restores folded groups after a normal quit and reopen, including when macOS does not restore the previous window scene.

## 1.0.72 · Remember folded groups

Mac windows now save their folded tab-group state for window restoration. Private groups are excluded.

## 1.0.71 · Fold tab groups together

Use **Fold All Groups** and **Unfold All Groups** from the View menu or command bar to change the current window's tab groups at once.

## 1.0.70 · Choose download filenames

When Ark asks where to save a Mac download, the native Save dialog lets you choose a filename and confirm replacement of an existing file. Replaced files go to Trash.

## 1.0.69 · Extension download folders

Mac extensions can save downloads in requested subfolders inside the downloads folder. Unsafe paths fall back to the downloads folder.

## 1.0.68 · Pinned layout switching

Switching between pinned rows and tiles now updates the sidebar's drag targets for the displayed layout.

## 1.0.67 · Pinned tile view

Turn off **Show pinned tabs as rows and folders** in Mac settings to display pinned tabs as tiles. Folder membership and saved row styles are retained when switching back.

## 1.0.66 · Glance command bar

The reload cache command in the command bar now applies to the open preview, including when the source tab has no page.

## 1.0.65 · Glance reload settings

The per-site reload cache command now applies to the open Glance preview. Private previews keep their choice only while the preview is open.

## 1.0.64 · Reload Glance previews

Reload and Reload Without Cache now refresh the open Glance preview instead of its source tab. Stop also targets the preview while it is open.

## 1.0.63 · Navigate inside Glance

Use Back and Forward in the Glance header or History menu to navigate preview history while keeping the source tab in place.

## 1.0.62 · Preserve split order when moving pins

Moving a saved split before another pin keeps its panes in their existing order.

## 1.0.61 · Preserve split pin order

Moving a split keeps the order shown in its current sidebar list, including when that order differs from the panes’ split order.

## 1.0.60 · Keep split pin styles across devices

Dragging a Today split into pinned tabs saves each pane as a row, so its presentation carries across Ark backups and sync.

## 1.0.59 · Reorder Today splits

Moving a split row within Today keeps its panes together and retains their window ownership.

## 1.0.58 · Today split rows on Mac

An active split in Today appears as one sidebar row with its pane count in the owning window.

## 1.0.57 · Move split pins to Today

Dragging a pinned split to Today moves both panes together and keeps the split open.

## 1.0.56 · Reorder split pins in folders

Move a split row and other pins within a folder while keeping the split panes together.

## 1.0.55 · Keep split pin order when moving

Moving a pinned split before another pin keeps the panes in their original order.

## 1.0.54 · Move split pins together

Moving a pinned split to a folder keeps its panes together. The folder shows the split as one row in the Mac window that owns it.

## 1.0.53 · Split pins in each Mac window

Pinned panes in a split share one sidebar row in the window showing the split. Other windows retain their own sidebar view.

## 1.0.52 · Keep split pins in rows

Pins in an active split stay in rows so the split can remain visible together.

## 1.0.51 · Pin a pane from a mixed split

When a split contains a pane that is already pinned, pinning another pane as a row separates it from the split and keeps the existing pin.

## 1.0.50 · Pin a split as rows

Choose **Pin as Row** on an eligible split pane to keep its panes together as pinned rows.

## 1.0.49 · Pin a tab as a row

Use **Pin Tab as Row** in the Mac tab menu, or **Pin as Row** in the iPhone and iPad tab menu. On Mac, the action also works for multiple selected tabs.

## 1.0.48 · Choose how a pinned tab appears

Right-click a top-level pin on Mac, or touch and hold it on iPhone or iPad. Choose **Show Pin as Row** for a visible title or **Show Pin as Tile** for a compact icon. Importing Search Spaces brings that choice across for each Space’s pins. Existing Ark pins keep their current appearance.

## 1.0.47 · Downloads moved in Finder or Files

You can still find a download in Ark’s history after moving or deleting its file. On Mac, the row shows its Finder button only while the file is available. On iPhone and iPad, Quick Look and sharing check that the file still exists.

## 1.0.46 · Preview a filtered download on Mac

Select a file in Downloads and press **Space**, or choose **Quick Look** from its context menu. You can narrow the list by filename or source host before previewing.

## 1.0.45 · Keep campaign tags when cleaning links

In Privacy settings, enable **Remove tracking from links**, then **Remove only advertising click IDs**. Ark removes identifiers such as `fbclid` and `gclid` from links you open or copy while keeping campaign tags such as `utm_source`. Your existing cleaning preference carries forward. Private browsing continues to remove click IDs on navigation when regular link cleaning is off.

## 1.0.44 · Global Privacy Control in private tabs

On Mac, iPhone and iPad with native WebKit support, private tabs send Global Privacy Control even when you turn it off for regular tabs. On iPhone and iPad, choose **Settings → Privacy → Ask sites not to sell or share my data** to change what regular tabs send on their next page load.

## 1.0.43 · Move Mac Easel cards with the keyboard

Focus a card title and use the arrow keys to move it 20 points at a time. The title exposes the card’s name, coordinates, and four move actions to assistive technology. When editing a note, the arrow keys still move the text cursor.

## 1.0.42 · Image files on Mac Easels

Choose **Add to Easel → Add Image File…** to place an image on a board. Ark now converts the image in the background so you can keep using the board. Newly added image cards have enough space between columns to keep their controls visible.

## 1.0.41 · Text substitutions on Mac

Use **Edit → Substitutions** to control Smart Quotes, Smart Dashes and Text Replacement while typing in webpages. Quotes and dashes start off. Text Replacement follows your Mac’s setting until you choose otherwise in Ark. **Show Substitutions** opens the macOS panel.

## 1.0.40 · Typing in Mac webpages

In **Edit → Spelling and Grammar**, you can turn **Correct Spelling Automatically** and **Show Inline Predictions** on or off independently. Both choices apply to the page you already have open.

## 1.0.39 · Start fresh on launch

Enable **Start with a fresh window** in Mac General settings or **Start with a fresh session** in mobile Tabs settings to reopen Ark with a blank tab selection. Ark removes ordinary Today tabs from the saved session on launch. Your Spaces, pins, favorites, and named or grouped tabs stay available. Leave the setting off to restore the previous session.

## 1.0.38 · Open a pin folder in the background

Choose **Open All Tabs in Folder** from a folder menu on Mac, iPhone or iPad. Ark adds the pins from that folder and its nested folders to Today in sidebar order. Each opens at its saved address, even if you’ve navigated elsewhere in the pinned tab. Your current tab stays selected. Mobile loads the pages as you select them. Mac follows your background-tab loading setting.

## 1.0.37 · Recent articles in imported Search feeds

When you import a Search Spaces backup, expand a live folder to see the article titles and links saved in that backup. They remain available after restarting Ark. Choose **Resume Feed** when you want Ark to fetch updates.

## 1.0.36 · Spaces backups on iPhone and iPad

In **Settings → Spaces**, choose **Export Spaces Backup…** to save all regular Spaces and their profile favourites in one JSON file. **Import Spaces Backup…** accepts backups from Ark on Mac or mobile, and Search’s Spaces JSON. Import adds Spaces alongside existing ones and gives imported named profiles fresh identities. Cookies and sign-ins stay on the original device.

## 1.0.35 · Clear Ark’s iCloud copy

In an iCloud-enabled build, **Settings → Sync → Delete Ark data from iCloud…** removes the synced browser data for your Apple account. Ark keeps your local Spaces, pins and shared-folder files. Devices running this version stop cloud sync when they next see the erasure. Reconnecting explicitly shares local data again.

## 1.0.34 · Protect drafts on mobile

Ark keeps a background page in memory while it holds an unsaved text draft or plays audio. Those pages also stay out of the automatic archive.

## 1.0.33 · A full archive interval after leaving a tab

Leaving the focused tab starts a fresh archive interval. Removing its pin, custom name, group, or favorite status also restarts that interval. Ark remembers the time after you quit and keeps your Recent Tabs order intact.

## 1.0.32 · Keep organized tabs out of the automatic archive

Named tabs, grouped tabs, and favorites stay in their Space. A split archives only when every pane is eligible. Mac also protects tabs holding unsaved input. Mac and mobile now offer the same archive intervals, from six hours to 30 days, plus **Never**.

## 1.0.31 · Sleeping tabs on Mac

In General settings, enable **Dim sleeping tabs in the sidebar** to see which tabs have released their pages. Opening a large batch of tabs now queues only the page releases needed to return to the 24-page limit. Pages in use can stay open above that limit.

## 1.0.30 · Control-Tab between tabs and Link Previews on Mac

Hold Control and press Tab to choose a tab or a Link Preview from the same browsing profile. From a preview, other previews come first. Release Control to focus your choice, or press Escape to stay in the current window.

## 1.0.29 · Cycle through Link Preview windows on Mac

Use your Next Tab and Previous Tab shortcuts inside a Link Preview to move between open previews in opening order. Cycling wraps at either end and preserves your selection in the main window.

## 1.0.28 · Hold Control to choose a recent tab on Mac

With recent-tab switching enabled, hold Control and press Tab to move through the list. Add Shift to move backward. Release Control to open the highlighted tab, or press Escape to stay on the current page.

## 1.0.27 · Switch back to a split on Mac

Recent Tabs lists a split once and shows its pane count. Choosing the split reopens it with the last focused pane when that pane is eligible.

## 1.0.26 · Recent tabs across Spaces on Mac

With background tabs first, each Space remembers its own unopened links when you switch Spaces. With pinned tabs excluded, Recent Tabs still shows the pin you are currently viewing.

## 1.0.25 · Shift-Return search on Mac

If your custom Shift-Return search URL is invalid, Ark keeps the command bar open and tells you which setting to check. Your query stays in the field.

## 1.0.24 · Newest Mac downloads first

The Downloads panel, popover, and tab now show the latest download or saved page capture first.

## 1.0.23 · Choose how Downloads opens on Mac

In **Settings → General → Open Downloads in**, choose **Side Panel**, **Popover**, or **Tab**. Each shows the same files and search controls. Opening Downloads again in tab mode selects the existing Downloads tab in that Space and window.

## 1.0.22 · Name Mac downloads before saving

Enable **Choose a folder and filename for each download** in Mac Settings. The chooser starts with the suggested filename. Edit it or keep it as shown. If the name is already taken, Ark adds a number and keeps the existing file.

## 1.0.21 · Bookmark import fixes

Ark reads and parses selected import files in the background. Importing bookmarks HTML now preserves three levels of folders beneath a browser’s bookmarks bar. Links in deeper folders stay in the third-level folder. Titles and addresses decode HTML escapes once, preserving deliberately escaped text and recognizing uppercase hexadecimal character references.

## 1.0.20 · Save a copy of page captures

Turn on **Save copied page captures to Downloads** in Settings to keep a PNG when you copy a full page, an area, or an element. Ark uses the configured downloads folder on Mac and its Downloads folder in Files on iPhone and iPad. Copying from a private tab skips automatic saving.

## 1.0.19 · Default page zoom

Choose **Default page zoom** in Settings to size pages from 50% to 300% in 5% steps. Sites with their own zoom keep it. On Mac, **Actual Size** returns the current site to your default. On iPhone and iPad, the same controls are under **Page Zoom** in the page menu. Zoom changes in a private tab last only for that site in the live tab.

## 1.0.18 · Reader appearance

Open **Reader Appearance** while reading an article on Mac, iPhone or iPad. Choose **Automatic** to follow the window, or **Light** or **Dark** to keep articles in that appearance. Ark remembers your choice for the next article on that device.

## 1.0.17 · Fold Today tab groups on iPhone and iPad

Touch and hold a grouped tab in the gallery or sidebar, then choose **Tab Group → Collapse Group**. Use **Expand Group** on a remaining member to show the group again. The sidebar and gallery share the choice when you fold or unfold iPhone Duo. Both panes of an active split stay available.

## 1.0.16 · Fold Today tab groups on Mac

Click the chevron beside a group name in the sidebar to fold or expand it in that window. A folded group keeps its active page visible. A background group keeps its first tab visible so you can return to it.

## 1.0.15 · Name and colour tab groups

On Mac and iOS, choose **Tab Group → Edit Group** to rename a group or give it a colour. Changes apply to every member in the Space. Choose **Ungroup Tabs** to remove the group and keep its pages open. New groups open the same editor before they are created.

## 1.0.14 · Today tab groups

Mac imports named groups of open tabs from Search Spaces JSON. Group names appear beside their tabs on Mac and mobile. Open a tab’s **Tab Group** menu to move it into a group, leave a group, or switch to a member. Space exports preserve group membership in JSON and as folders under **Open Tabs** in bookmarks HTML.

Importing Search backups with deeply nested folders is faster. Ark now checks each chain of parent folders once and still rejects circular folder references.

## 1.0.13 · Space gradients

Choose a Space gradient on Mac, iPhone or iPad. Pick two or three colours, set their direction, and optionally add grain. On Mac, open the Space theme editor. On mobile, open Settings → Spaces, then choose **Edit Gradient** from the colour menu. Mac can also import gradients from Search Spaces JSON.

## 1.0.12 · Export bookmarks on iPhone and iPad

In Settings → Spaces, choose **Export All Spaces as Bookmarks** to save an HTML bookmarks file. It includes profile favourites, folders, pins and open tabs from regular Spaces. Mac uses the same export format.

## 1.0.11 · Mac motion and energy settings

General settings can reduce Ark’s tab, Space and panel animations. Low Power Mode and serious thermal pressure shorten interface animations by default. In Low Power Mode, eligible idle tabs can sleep after ten minutes or the configured interval, whichever comes first. Disabling idle unloading still applies.

Private tabs on Mac and iOS remove advertising click identifiers even when full link cleaning is off. Signed URLs retain their original query.

Search Downloads by filename or source site on Mac, iPhone or iPad.

## 1.0.10 · Search and secure browsing

Choose an alternate engine in General settings. Shift-Return in the command bar searches the text you typed with that engine. Return continues to use your usual engine and suggestions.

Ark tries HTTPS first when you open a public HTTP address on Mac or iOS. WebKit can fall back to HTTP. Local network names and IP addresses keep the requested scheme. The switch is in privacy settings.

On Mac, choose a default download folder or pick a folder for each file. You can also hide the Downloads button while idle.

## 1.0.9 · Page translation and browser import

- Choose **Translate Page** on Mac, iPhone or iPad to translate a webpage with Apple’s on-device language models. Choose a target language, prepare a language pair, or use **Show Original** to restore the page. Automatic translation choices made in private tabs apply only to that tab.
- Import a bookmarks HTML export as pinned tabs and folders in a new Space on either platform.
- On Mac, the recent-tab switcher can omit pins or prioritize background links. Background links can wait to load until selected.
- On Mac, import bookmarks, history and open tabs from Firefox, Zen, Floorp, LibreWolf, Waterfox and Mullvad Browser profiles. Chrome Beta, Dev and Canary, Opera and additional Chromium profiles are also discoverable for bookmark and history import. Choose a history range and whether toolbar bookmarks should become Ark Favourites.

## 1.0.8 · Continue a webpage on another device

Enable **Offer the current page with Handoff** on Mac, iPhone or iPad to offer a regular web tab to another device on your Apple Account. Private tabs, local-only Spaces and separate browsing profiles stay on the originating device.

Mac and iOS can open clicked email links as drafts in Gmail, Outlook.com, Fastmail or Proton Mail. Mac also has an optional confirmation for the Quit Ark command.

Ark news and beta signup appears in Settings as **Coming soon**. To enable signup in a beta build, set `signupUrl` in `apps/ark/vx.deploy.yaml` to the published HTTPS signup page and rebuild.

## 1.0.7 · Zen workspaces and search preferences

- Import Zen session workspaces and their pinned and open tabs on Mac.
- Configure a custom default search engine on Mac or iOS, with an optional HTTPS OpenSearch suggestions endpoint. Use `%s` for the search term.
- On Mac, Settings can hide the current page during address entry and enable Backspace and Shift-Backspace for history navigation.
- Private CloudKit sync distributes entries across 16 records and retries concurrent writes per record. Upgrade each client to receive changes written in this format. The per-device sync file can now hold up to 32 MiB, up from 4 MiB.

## 1.0.6 · Address editing, sync and developer tools

- On Mac, click the docked address pill or press ⌘L to edit it in place with Ark’s existing suggestions. A hidden sidebar uses the floating command bar.
- Mac and iOS can sync Spaces and pins through private iCloud storage, either directly or alongside a shared sync folder. The current beta still needs an Apple Developer container.
- Both platforms gain CSS Overview and a dark backdrop for standalone image documents. Resource Timing ships in iOS Settings and as a separately buildable Mac tool. The Mac catalog supports installing and opening signed Ark tool bundles. [Publishing and provisioning instructions](/docs/ark/developer-tools).

## 1.0.5 · Mac global shortcut

Choose the address launcher’s key in Settings → General. The field can complete addresses from local suggestions. When Ark is in front, the shortcut stays available to the current page unless links are set to open in preview windows. New previews fit within the visible area of the pointer’s display.

## 1.0.4 · Developer tools catalog

Choose **Audit current webpage** to inspect accessibility and page metadata on Mac and iOS. Settings can also list tools from the configured catalog. The beta uses an unpublished placeholder. See [how to publish the catalog](/docs/ark/developer-tools).

## 1.0.3 · Site controls and Mac media

- Turn on **Return opens the top matching place** in Settings to open a matching local result from the address field. Typed addresses and inline completions retain priority.
- Use **Clear Cache** in Settings on Mac, iPhone and iPad to remove cached resources while keeping sign-ins.
- Choose **Keep This Site Awake** from a tab’s menu to protect that site from automatic archiving and idle tab eviction.
- On Mac, selecting a tab playing fullscreen video brings its video window forward. Floating video adapts to the player’s aspect ratio after layout settles.
- On Mac, enable the global address field in General settings and press ⇧⌘Space from another app. Searches and addresses follow Ark’s external-link routing preference.
- Mac link previews initially open on the right of the pointer’s display. Extension side panels load once and leave keyboard focus with the current page when WebKit supports it.

## 1.0.2 · Tab gallery and recent tabs

- On Mac, iPhone, iPad and Duo, the Ads filter now includes Browsa’s YouTube player rules and scripts. They follow the Ads setting and site exceptions.
- On Mac, the Agents panel learns the client name during connection setup. Connection errors give separate guidance for a missing or outdated token.
- The Mac extension downloader and extension compatibility script now report the same Chrome version when selecting and running store packages.
- Swipe left on a gallery card to close it. Short and rightward swipes keep the gallery open. On Duo, hold Tabs in the vertical toolbar to switch to a recent tab.

The full mobile suite passed on iOS 27.2 simulators, with 54 of 54 checks passing on each of iPhone 18 Pro, iPad Pro 11-inch (M5), and iPhone Duo. These checks include opening the Files picker to export a Space.

## 1.0.1 · Beta candidate in preparation

November 29, 2026. Mac is the first beta testing target.

- **Background audio on Mac.** Pause and resume a playing background tab from the sidebar. Try switching back to the tab and navigating to another page.
- **Favorite previews on Mac.** When a favorite’s address changes during hover, Ark clears the old preview and looks up recent pages for the new address.
- **Picture-in-picture on Mac.** Switch away from a tab playing an embedded video with sound. Ark can float it even when another site hosts the player.
- **Shared-folder sync.** Ark preserves edits made while a sync is running. Try renaming a Space while another device adds a different Space, then sync both and check that both changes survive.

Local fixtures covered background playback and concurrent Space edits. Live hover changes, real file providers and cross-device convergence still need beta testing.
