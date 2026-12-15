---
title: Developer tools catalog
description: Create and configure Ark’s developer tools feed for a beta release.
---

Ark reads its catalog address from `developerToolsFeedUrl` in `apps/ark/vx.deploy.yaml`. The value ships in both apps. The placeholder `https://ark-tools.invalid/catalog.json` displays an unpublished message in Settings and makes no request.

## Try the bundled page audit

Open a webpage, then choose **Audit current webpage** in developer tools settings. The snapshot reports the document title, language, meta description, missing image alt attributes and navigation load time when WebKit supplies it. The report runs locally in an isolated content world and works while the feed is unpublished.

## Publish the first catalog

1. Create a static UTF-8 JSON file named `catalog.json` on a Vezham-controlled HTTPS host. For an empty catalog, publish `{"devtools":[]}`. Serve it with HTTP 200 and the content type `application/json`.
2. To list a tool, give it a stable unique ID, a name, a short summary and a display version. Use real entries when the tool is available. The example below illustrates the format.
3. Replace the placeholder in `apps/ark/vx.deploy.yaml` with the final HTTPS URL and rebuild both apps. Later catalog edits at that URL appear when a user checks for tools.
4. On Mac, open Settings → Advanced. On iPhone or iPad, open Settings. Choose **Check developer tools catalog**. An empty catalog displays **No tools have been published yet.**

```json
{
  "devtools": [
    {
      "id": "page-audit",
      "name": "Page Audit",
      "summary": "Inspect page accessibility and performance.",
      "display": "1.0.0"
    }
  ]
}
```

## Publish a native Mac tool

Ark 1.0.6 includes the Resource Timing bundle target. It displays the current page’s latest 800 resource timing entries. iOS includes the same tool in Settings. CSS Overview ships in both apps and captures colors, fonts, media queries, contrast and inactive declarations locally.

1. Build `ArkResourceTiming` in Release with the same Developer ID Application team used for the distributed Ark app. The Nx target `ark:build-resource-timing` produces an ad-hoc Debug bundle for compilation checks.
2. Package the signed bundle with `ditto -c -k --keepParent Tool.bundle resource-timing.zip`. The ZIP must contain `Tool.bundle` at its root. Publish the ZIP beside the catalog on the same HTTPS origin. Use a direct URL with no redirects.
3. Sign the exact ZIP bytes with an Ed25519 release key. Set its base64-encoded 32-byte public key as `developerToolsPublicKey` in `apps/ark/vx.deploy.yaml` and rebuild Ark. Keep the private key with the publisher.
4. Use the catalog ID `resource-timing`. Add a `macPackage` object to its entry containing `url` (the ZIP URL), `bytes` (the exact byte count, up to 64 MiB), and `signature` (the base64 Ed25519 signature). In Settings → Advanced, check the catalog, choose Install, then Open. Installed tools can be opened offline. Restart Ark after updating a tool already opened in that process.

Other Ark tool bundles use identifier `app.vezham.ark.devtools.<catalog-id>`, integer Info.plist key `ArkDeveloperToolAPI` = 1, and an `NSViewController` principal class. Ark sets its `representedObject` to the selected `WKWebView` before loading its view. A plugin runs as native code inside Ark. Both its signed archive and its Developer ID bundle signature must validate. The app-update feed has separate settings under `targets.macos.release.sparkle`.

## Membership card

My Ark uses the private `VxMembershipCard` record in the app’s CloudKit container.
Its encrypted `card` field stores the user-confirmed name, design, edit times and issued day.
Each Apple Account has its own card. A signed-out device uses a local card.
Browser sync, shared folders and browser data deletion operate independently.
The Mac Debug build has no iCloud entitlement and stays local.

## Enable the CloudKit folder bridge

Provision a private CloudKit container for both app IDs and enable iCloud in the signing profiles. Set `cloudKitContainer` in `apps/ark/vx.deploy.yaml` to its `iCloud.…` identifier. Project generation adds the container and CloudKit service entitlements. The private database uses record type `ArkBrowserSnapshot` with an optional Asset field named `snapshot` and an optional String field named `eraseGeneration`. Ark 1.0.7 partitions entries by key across 16 records of that type and reads the original 1.0.6 record during migration. Upgrade all peers to receive new writes. Deploy that schema to production before distributing a signed beta.

In Settings → Sync, choose **Sync Spaces and pins with my private iCloud database**. With iCloud alone, Ark keeps a local merge file scoped to the container and Apple account. To bridge an existing folder, choose it first, then connect iCloud. Subsequent syncs exchange timestamped entries with the private database and apply them to Ark. Choosing another folder clears cloud consent. Today-tab indexes and the search engine setting stay outside the cloud record.

With iCloud connected, **Delete browser data from iCloud…** clears the snapshots for this Apple account. Ark keeps a marker on each cleared record so disconnected devices can recognize erasure before uploading. Local browser data and shared-folder files stay in place. If deletion is interrupted, confirm it again to finish. For beta verification, use two signed Ark clients and a disposable Apple test account.
