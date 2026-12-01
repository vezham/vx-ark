# Ark Mac UI/UX preparation

This is a source-based brief for the upcoming Mac redesign. It maps current Ark behavior and known gaps; it does not prescribe a visual design or establish release readiness. Arc is the UI/UX reference; Browsa and Search are implementation references. Mobile and iPad layouts can be designed and verified separately.

## Surfaces and behavior to account for

| Surface | Existing behavior and controls | Main source |
| --- | --- | --- |
| Browser window and sidebar | Show/hide sidebar; Space switcher; profile-scoped Favorites; pinned tabs and nested folders; Today tabs and groups; navigation controls; loading, audio and call states. Rows support selection, drag, rename and context menus. Pins can use row or tile layouts; live folders have refresh and feed states. | `Views/Sidebar.swift`, `Views/SpaceTabs.swift`, `Views/SidebarDragging.swift` |
| Address and commands | Open or edit an address, search with suggestions and shortcuts, find open tabs, invoke commands, and use the optional global launcher. Account for loading, errors, private context, keyboard focus and selecting a result. | `Views/CommandBar.swift`, `Views/AddressLauncher.swift`, `State/Browser+Actions.swift` |
| Web page and navigation | Back, forward, reload, stop, page loading/error states, find, zoom, reader, translation, site permissions, blocking, dark-page choice, page capture and saved passwords. Present prompts and permission decisions in the correct tab and profile. | `Views/PageArea.swift`, `Views/Sheets.swift`, `Commands.swift`, `State/TabController.swift` |
| Tabs, previews and windows | Create, close, reopen, duplicate, rename, pin/unpin, move, group, select and split tabs. Support private tabs, sleeping tabs, Peek/Glance, external-link preview windows, and optional same-tabs-in-every-window mode. Show the source and destination when promoting a preview or moving a tab. | `State/Browser.swift`, `Views/Glance.swift`, `Views/LinkPreviewWindow.swift`, `Views/SplitPageView.swift` |
| Spaces and profiles | Create, select, rename, reorder, theme and delete Spaces; assign website profiles; create, rename and delete profiles; configure link routing. Make private context and profile isolation visible where the user makes decisions. | `Views/SettingsView.swift`, `Views/SpaceTheme.swift`, `State/SpaceRouting.swift` |
| Bookmarks and saved pages | Profile-scoped bookmark folders, search, add/edit/move/remove and import/export; optional bookmarks bar/sidebar. Saved pages have their own read/unread, open and remove actions and optional preview. Treat bookmarks, Favorites, pins and Saved as distinct current concepts until their future relationship is decided. | `Library/Bookmarks.swift`, `Views/BookmarkBar.swift`, `Library/SavedSitesPanel.swift` |
| Downloads and history | Find and filter downloads, show progress/errors, cancel, open, Quick Look, reveal, copy address and remove from list. Downloads can appear in a panel, popover or tab. History, recently closed tabs and archive need accessible entry points. | `Views/SpaceTabs.swift`, `Library/LibraryPage.swift`, `Commands.swift` |
| Settings and privacy | General, Spaces, routing, shortcuts, privacy, passwords, audio, sync, agents and advanced settings. Preserve controls for search, tab behavior, downloads, appearance, permissions, blocking, update settings and imports. Show empty, disabled, permission, error and confirmation states. | `Views/SettingsView.swift`, `Views/PasswordSettings.swift` |
| Library, tools and extensions | Provide access to the Library and workbench: Notes, Agents, downloads, bookmarks, Saved, Radar, Easels and installed extension panels. Agent connection/activity and stop controls must remain reachable; extension permissions and failures need visible states. | `Library/LibraryPage.swift`, `Workbench/BuiltInTools.swift`, `Views/RightPanel.swift` |
| Media and customization | PiP and Mini Player, audio/call controls, Boosts/site styles, hide or move page elements, Easels and page captures. Preserve relevant page, Space and privacy context. | `State/VideoMiniPlayer.swift`, `Views/CallCapsule.swift`, `Views/SiteStyleEditor.swift`, `Library/Easels.swift` |

Paths in the table are relative to `apps/ark/Mac/Sources/`. Exact placement, hierarchy, labels, shortcuts and visual treatment are open for the UI/UX direction.

## Gaps and dependencies to consider

- General Chromium SNSS open-tab/group import and extension discovery during import are not established in Ark's importer. Arc, Gecko and other browser-specific import paths exist; support varies by source.
- Apple Passwords integration is not available. Ark has its own Keychain password manager; passkeys and signed credential flows need verification.
- Extension support is partial and API-dependent. For example, Ark's `downloads.open` fallback rejects requests, and the `userScripts` callback fallback does not expose `runtime.lastError` on failure.
- iCloud sync needs an Ark-provisioned container and signed device verification. Shared-folder sync exists. Shared Collections hosting/access controls and service-specific web-app previews are not established.
- The signup and developer-tools catalog URLs in `apps/ark/vx.deploy.yaml` are placeholders. Developer-tools distribution remains deferred. Mac signing and Sparkle feed settings still need configuration for the intended release.
- The optional mirrored-tabs feature has isolated model checks, but full app restart, live WebKit navigation and settings interaction are not yet verified. Live extensions, DRM and real cross-device sync also remain unverified.

These are candidates for follow-up, not an agreed release-blocking list. See [Search source assessment](ark-search-parity.md), [Mac work queue](ark-mac-batch.md), [Arc comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx), and [upstream markers](ark-sync-log.md) for detail and evidence.

## Ready for design direction

The next decisions are the first surface to redesign, the intended interaction/reference examples, and which existing features belong in the first Mac beta. Keep launcher icons empty for proof-of-concept apps until instructed otherwise. The UI can evolve around existing state and actions; verify behavior affected by each change when implementation begins.
