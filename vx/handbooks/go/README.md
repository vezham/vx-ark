# Vezham Go

Go gives Vezham apps a shared URL origin, `go.vezham.app`. Ark is the first adapter. Its encrypted snapshot flow is in Development. A link opens a copy of a Space or folder at the last publication. Anyone with the complete link can view and import that copy.

- [Development checks and results](qa.md)
- [Choosing a sharing model for another app](platforms.md)
- [Swift package](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-share/README.md) and [Ark setup](../../../apps/ark/tools/collections/README.md)
- Web implementation in the separate `vx-go` repository under `apps/go`. See its `README.md` for preview configuration and `SHARING.md` for the managed access proposal.

## What the user sees

| Action                                                           | Result                                                                                                                                                               |
| ---------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Mac • Share Space or Share Folder → Share as Link                | Review the included titles and full page URLs, then create the link. Private Spaces are excluded.                                                                    |
| iPhone or iPad • Settings → Share Space Links or the folder menu | Uses the same preview and publication flow.                                                                                                                          |
| Share or Copy Link                                               | Sends or copies the complete URL through the action the owner chooses. Recipients can forward it.                                                                    |
| Edit the source                                                  | The published copy stays unchanged until the owner chooses Update Link. The existing URL then opens the new snapshot.                                                |
| Open in Go                                                       | The viewer reads the encrypted record anonymously, decrypts locally and offers a JSON download.                                                                      |
| Import Shared Link                                               | Paste the complete link in Import and Export on Mac or Settings on mobile. Preview, then import as a new Space. Cancelling the preview leaves the library unchanged. |
| Revoke                                                           | Future reads stop. Already imported Spaces, screenshots and downloads stay with their recipients. Sharing again creates a fresh ID and key.                          |

Browser sync can stay off. Owner management on another device requires the same source Space or folder UUID in that device's library. Importing a shared copy creates a different object. Keychain sync alone does not create Spaces or transfer browser data.

## Wire format

```text
https://go.vezham.app/ark/<id>#<key>
```

| Part               | Contract                                                                                                                                                                                        |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Product            | Lowercase slug starting with a letter, then letters or digits, up to 24 characters. The viewer must explicitly support the slug.                                                                |
| ID                 | A fresh UUID encoded as 16 bytes in network order, then 22 canonical unpadded Base64URL characters. Independent of the source object's identifier and the storage provider.                     |
| Key                | A fresh 32-byte symmetric key encoded in 43 canonical unpadded Base64URL characters. The fragment stays on the client during lookup.                                                            |
| Public record name | Decode the ID and prefix its 32 lowercase hexadecimal digits with `ark-`. For example, `ASNFZ4mrze8BI0VniavN7w` maps to `ark-0123456789abcdef0123456789abcdef`.                                 |
| Payload            | AES-256-GCM with the UTF-8 public record name as authenticated data. The combined bytes contain a 12-byte nonce, ciphertext and a 16-byte authentication tag. Limit plaintext to 700,000 bytes. |

The complete canonical Ark URL is 92 ASCII characters. Reject malformed or missing fragments, invalid lengths, unexpected hosts, extra path components and noncanonical encodings. A missing key must never trigger a weaker access mode.

The [Ark archive adapter](../../../packages-apple/browser-kit/Sources/BrowserCore/SpaceLinkArchive.swift) validates the version, web URLs, folder ancestry, membership and split references. Its snapshot includes the name, pinned and Today pages, folder hierarchy, applicable groups and split layout. Space sharing omits profile names and the separate pin home metadata. Folder sharing uses saved pin destinations inside that subtree. Page URLs may themselves contain account details, query parameters or tokens. Review them before sharing.

## Storage and lifecycle

Ark uses `iCloud.app.vezham.ark`. The two CloudKit databases and the Apple Keychain have different jobs.

| Location                                 | Contents                                                                                                                                                                                                                                       |
| ---------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Public CloudKit • `VxSnapshot.payload`   | Encrypted bytes indexed by record name. Metadata, ciphertext size and the fact of publication may be visible.                                                                                                                                  |
| Private CloudKit • `VxShareReceipt.link` | The 22-character ID only, or an empty string after revocation. The receipt name is `share-ark-<source UUID>`.                                                                                                                                  |
| Apple Keychain                           | The owner key in a synchronizable generic password item under the signed app's access group. The service is scoped to the container. The account combines CloudKit user, receipt and snapshot record name. Access requires an unlocked device. |

1. The [owner adapter](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-share/Sources/VxShare/CloudSnapshots.swift) checks iCloud availability and resolves the current user and receipt. It saves the new key in [Keychain](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-share/Sources/VxShare/OwnerKeychain.swift) before reserving the ID in the private database and writing the public payload.
2. Reopening checks the receipt and public record, loads the matching key and authenticates the snapshot. The app reconstructs the URL locally. Keychain and CloudKit can arrive at different times. A successful receipt lookup alone proves only that the ID arrived.
3. Updating checks the expected URL and authenticates the old data. The encryption operation generates a new nonce. CloudKit change tags protect against writes to a stale version. Reload after a conflict. A retry after an interrupted first publication uses the reserved key.
4. Revocation verifies the expected ID, empties the public payload, deletes the owner's synchronizable key and clears the receipt. The empty record prevents stale saves from resurrecting it. Keep these records for real links. Delete only uniquely identified synthetic test records after the test has finished.

The [sharing sheet](../../../packages-apple/browser-kit/Sources/BrowserCore/CollectionLinkSheet.swift) offers Try Again if the key is missing. An owner can revoke the exact receipt ID even when the key is unavailable. Never copy a key into CloudKit, files, logs, source, user preferences or analytics to work around a delayed sync. A change of Apple Account resolves a different private database and key namespace. Previously distributed links remain readable until revoked by their owner.

## Security language

Describe Ark as using **client-side AES-256-GCM snapshot encryption**. [NIST's guidance on symmetric encryption](https://csrc.nist.gov/projects/post-quantum-cryptography/faqs) supports the long-term use of AES-256. This alone cannot establish a post-quantum guarantee for the entire flow. Anyone who obtains the full URL already has the key. The sending channel, clipboard, browser history, viewer code, device security and [Apple's keychain sync](https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web) are separate trust boundaries. A live functional test cannot certify those boundaries.

Keep links and tokens out of test reports. The viewer must avoid third-party scripts, analytics, referrers and caches. The HTTPS preview tests check that the key is absent from the viewer's network requests. Avoid publishing real links in issue trackers or public repositories.

## Before any release

Development only. Keep Production deployment and release separate from QA. Review public roles for `VxShareReceipt` before promotion, including the remaining `_icloud` create and `_creator` write grants. The target is no public rights on receipts. The intended `VxSnapshot` roles allow world read, iCloud create and creator write. No query index is needed for direct record lookup. Do not broaden roles to work around an origin or token error.

Production requires a separate approved schema, a viewer token restricted to the real origin, correct app entitlements and an authorized end-to-end test. The Development viewer uses the same URL format, so keep its synthetic links inside QA.
