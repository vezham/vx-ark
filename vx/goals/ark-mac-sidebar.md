# Ark for Mac · Arc sidebar parity

Use installed Arc as the reference for browser interactions. Ark keeps its Rex-derived sidebar glass, Space colors and four tab placements. The separate cross-platform [feature audit](ark-feature-audit.md) has its own scope.

## Phase 1

| Area | Verification | Mac checks |
| --- | --- | --- |
| Pins and splits | Exercised in Ark | Pin a split as a group, unload and reopen it, move it through a nested folder, and restore independent split layouts after relaunch. |
| Favorites | Exercised in Ark | Compare tile spacing, drag to reorder, rename a favorite and move it between profiles. Check the footer’s Add and Downloads controls with enough Spaces to require scrolling. |
| Folders | Exercised in Ark | Create a nested folder, change its icon, convert it into a Space and move a folder between Spaces. After dragging a nested folder onto the Space heading, collapse its former parent and confirm the moved folder stays visible. |
| Context menus | Exercised in Ark | Compare right-clicking an empty Space, a pinned site, a Today tab and a folder. Export an empty Space into another Space and inspect the new folder. |
| Site controls | Exercised in Ark | Open the center on a loaded site. Check per-site settings, zoom, Boosts, the extension library and the certificate for the current connection. |
| New Space | Compared in both apps | Both forms focus the name and disable Create until it has a value. In Ark, cancel a named draft, then choose a profile and theme and create a Space. Confirm the new Space opens. |

The 1.0.311 Mac build passed. The QA app opened the certificate for the loaded HTTPS host, retained its blocked camera and microphone choice across relaunch, and restored Ask from the More menu. A blank Space offered extension management without showing the previous site’s certificate.

Use an isolated Ark library for destructive or state-changing checks. Record user-facing milestones in [What’s New](../../apps-docs/docs/content/docs/ark/whats-new.md).

## Phase 2 · Little Ark Space handoff

In installed Arc, a loaded Little Arc window showed the destination Space, offered ⌘O, and opened a searchable list of Spaces. An unmatched search showed **No results**.

In Ark 1.0.312 on Mac, ⌘O moved a local form into its default Space with the typed draft intact. Choosing another Space in the same profile also kept the draft. Searching for a Space in a different profile and pressing Return loaded the same URL with an empty form. A private Little Ark window offered only Private and returned its page to a private browser window. The Mac build passed. [Little Ark preview](../../preview/ark/mac/features/link-preview-window.png)

### Private windows and incoming links

Installed Arc’s New Incognito Window opened a separate window with a temporary sidebar. Closing it returned to the regular window. In Ark 1.0.313, with existing-tab reuse enabled, macOS delivered a URL already open in a private preview to the regular Space. The regular page had an empty form. For a URL already open in a regular preview, the same external action brought the preview and its draft forward. Switching the destination to a different named profile opened a fresh page there.

Next Tab and Previous Tab moved between two regular previews while a private preview stayed open. Next Tab in the only private preview kept its draft on screen. All checks used the isolated Mac QA library and loopback pages.
