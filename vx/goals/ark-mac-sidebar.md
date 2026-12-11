# Ark for Mac · Beta verified

## Milestone 3 · Mac feature checks complete

Use Arc as the interaction reference and preserve Ark’s Rex sidebar glass, Space colors and four tab placements. The [Mac work queue](../TODO/ark-mac-batch.md) has the individual cases. Record verified behavior, missing behavior and external dependencies in the [feature comparison](../../apps-docs/docs/content/docs/ark/comparison.mdx).

- **On hold · Easels redesign.** The existing Mac editor received maintenance fixes in 1.1.1. Reassess interaction, accessibility, persistence, editing and sync against the new design.
- **Verified · Two-Mac CloudKit sync.** On December 9, 2026, the QA Space reached the second Mac and its rename to `QA-RETURN-7429` returned to the build Mac on Ark QA 1.1.18 (4).
- **Verified · Native passkeys.** On December 12, 2026, Ark 1.1.29 (4) created a passkey in macOS Passwords and signed in with it. The localhost test server confirmed user verification during registration and sign-in. It checked the sign-in signature against a fresh challenge using the registered public key. The Apple Development signature and embedded profile both grant the browser passkey entitlement to `app.vezham.ark` (Apple request `WQ67H9UQU9`).
- **Verified · EZDRM FairPlay playback.** On the second QA Mac, the operator confirmed picture movement and saw the player clock advance from 1:01 to 2:00 (end) in signed Ark QA 1.1.18 (4). Hosted account sync remains deferred.

## Milestone 4 · Packaged Mac beta verified

Ark QA 1.1.0 (4), arm64, macOS 26 or later. Built from `96b2c990`, packaged as `dist/ark/qa/Ark-QA-1.1.0-4-arm64-96b2c990.dmg`. SHA-256: `172b3507f647a756f9e24ab8411ab4237da197b307f4c79e7be55c164d6d7bb2`. The disk image checksum and the mounted app’s ad hoc signature passed verification. The separate Ark 1.1.18 Apple review image uses the shipping bundle ID `app.vezham.ark` and Developer ID signing. Apple accepted its notarization and the stapled ticket validates on `dist/ark/review/Ark-1.1.18-review.dmg`.

- On December 5, 2026, the read-only mounted app opened a window and quit normally with both a clean home and a copied existing QA profile.
- The clean profile and a separate previously populated profile passed Arc import, profile switching, opening a Favorite, nested folder and split membership, Peek, archiving and restoring a tab, and split focus. A new process restored their saved sessions.
- A copy of a prior build’s QA session matched its original saved identities, order and focused page on two launches. Testing used a dedicated QA bundle identifier and isolated homes.
