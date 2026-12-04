# Ark for Mac · Remaining work

## Milestone 3 · Close Mac feature gaps

Use Arc as the interaction reference and preserve Ark’s Rex sidebar glass, Space colors and four tab placements. The [Mac work queue](../TODO/ark-mac-batch.md) has the individual cases. Record verified behavior, missing behavior and external dependencies in the [feature comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx).

- [ ] **Live Folders and previews.** Verify GitHub refresh with a signed-in account and check the remaining service-specific preview actions. Live Gmail and Calendar checks are deferred until test accounts are available.
- [ ] **Peek.** Verify the screen-sharing permission flow from a preview.
- [ ] **Boosts and Easels.** Check the Boost picker and its accessibility on a site that changes after loading. Verify Easel pointer interaction, board recovery after quitting and VoiceOver narration. Assess the remaining image-editing and sync gaps.
- [ ] **Sharing.** Verify that a folder or selected tabs reach an external share destination in order. Resolve hosted collection links and access controls.
- [ ] **Extensions and import.** Exercise representative extensions across the formats in the comparison and identify the specific unsupported APIs. Check additional Arc sidebar layouts as examples become available.
- [ ] **Sync and platform support.** Verify cross-device changes across profile switches, DRM playback on a supported signed build, and a real passkey sign-in.
- [ ] **Beta scope.** Review unresolved comparison rows, distinguish release blockers from proposed deferrals, and record any approved deferrals.

## Milestone 4 · Verify the packaged Mac beta

Start when a DMG is requested.

- [ ] Build the versioned DMG and record its version, source commit and any signing or distribution blockers.
- [ ] Launch the packaged app with both a clean QA profile and an existing QA profile. Repeat the core browsing checks, including Arc import, profile switching, Favorites, folders, splits, Peek, archive and restore, and session recovery after quitting.
