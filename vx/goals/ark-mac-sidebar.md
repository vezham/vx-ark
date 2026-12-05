# Ark for Mac · Remaining work

## Milestone 3 · Close Mac feature gaps

Use Arc as the interaction reference and preserve Ark’s Rex sidebar glass, Space colors and four tab placements. The [Mac work queue](../TODO/ark-mac-batch.md) has the individual cases. Record verified behavior, missing behavior and external dependencies in the [feature comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx).

- **On hold · Easels.** Resume after redesign and reimplementation. Reassess interaction, accessibility, persistence, editing and sync against the new design.
- [ ] **Sharing.** Verify the deployed HTTPS collection service once a hosting destination is available. On the QA Mac, the native sheet published and retrieved a disposable snapshot. Revoking it made the same reader URL return HTTP 404.
- **Arc import follow-up.** Check additional real Arc layouts as examples become available.
- [ ] **Sync and platform support.** Verify cross-device changes across profile switches, DRM playback on a supported signed build, and a real passkey sign-in.
- [ ] **Beta scope.** Confirm which remaining gaps block beta. Hosted account sync and the Easels redesign are deferred. The self-hosted collection service passed local access and revocation checks.

## Milestone 4 · Verify the packaged Mac beta

Start when a DMG is requested.

- [ ] Build the versioned DMG and record its version, source commit and any signing or distribution blockers.
- [ ] Launch the packaged app with both a clean QA profile and an existing QA profile. Repeat the core browsing checks, including Arc import, profile switching, Favorites, folders, splits, Peek, archive and restore, and session recovery after quitting.
