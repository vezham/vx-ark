# Ark feature audit and implementation

Status: **paused** on December 1, 2026, for Mac UI/UX work and beta preparation. Resume this goal after the redesign and publication priorities are reviewed.

## Objective

Finish the Ark feature audit and implementation against all 42 Arc vs. Ark comparison rows and the pinned Search reference. Close applicable feature gaps across Mac, iPhone, iPad and iPhone Duo, adapt compatible Search implementations to Ark's own UI, measure and improve performance where evidence supports it, and verify each increment. Track validated behavior, platform limitations, upstream references and concrete external blockers in the comparison and Ark sync log. Preserve existing behavior and run only one simulator at a time.

## State at pause

- Browsa reference: `a39e03e`; Search reference: `ac1ecd3`. These markers identify revisions and do not prove complete parity. See [upstream sync log](../TODO/ark-sync-log.md).
- The Search settings source triage identified counterparts for 129 of 175 entries after excluding headings and deferred developer-tool entries; 42 entries were partial or dependent, one was known missing, and three were unresolved. This is not an overall port percentage. Menu, extension API and import comparisons have additional gaps and unknowns. See [Search parity](../TODO/ark-search-parity.md).
- Known gaps include general Chromium SNSS open-tab/group import, Apple Passwords integration, and portions of extension compatibility. iCloud sync requires an Ark-provisioned container and signed-device verification. Developer tools remain deferred.
- Runtime verification is incomplete, including mirrored tabs across a full restart, live WebKit navigation and settings interaction, representative extensions, signed cross-device sync, passkeys and DRM. See the [Mac work queue](../TODO/ark-mac-batch.md) and [Arc comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx) for feature-specific evidence and limitations.
- The Mac UI/UX preparation is in [ark-mac-ui-prep.md](../TODO/ark-mac-ui-prep.md). The user has since selected the installed Rex terminal as the visual reference for settings, four tab-bar positions and split panes. UI work is separate from this paused audit goal.

## Working preferences

- Prioritize Mac when working on the next release; mobile and iPad verification may follow. Run only one simulator at a time on the 8 GB Mac.
- Port functionality first when directed; avoid adding new test files to source. Use appropriate build and focused verification as requested, and accurately distinguish implementation from validated behavior.
- Stage work as it progresses and make local milestone commits when appropriate. Do not push unless asked. Update the Ark patch version and What's New when shipping user-facing increments.
- Keep proof-of-concept app icons empty until the user says otherwise. Follow the user's UI/UX direction and use reference repositories for implementation ideas.

## Resume

Recheck the current worktree and upstream markers, review the linked comparison and outstanding gaps, then continue the original objective rather than assuming the prior source assessment proves completion. Confirm the user's release scope and priorities before treating any specific gap as a beta blocker.
