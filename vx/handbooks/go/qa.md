# Ark Share as Link • Development QA

## Scope

Use only the Development environment of `iCloud.app.vezham.ark`, synthetic collections and a localhost Go viewer. Keep browser sync off. Avoid publishing, changing CloudKit roles or deploying a schema. Keep the user's real profile and Keychain entries intact. Do not sign out, erase simulators or reset iCloud to troubleshoot a failure.

Use the build Mac and `vezham-lab-mini` through Rex. Run only one simulator at a time on the mini. Use the existing signed-in iPhone 17, iPad Pro 11-inch (M5) and iPhone Duo. Check the selected runtime and the device name before launch. Keep credentials inside Apple's system prompts.

The regular [Ark Mac Debug configuration](../../../apps/ark/project.yml) clears `ARK_CLOUD_CONTAINER` and uses a separate `.dev` identifier. It cannot validate live sharing. Use an isolated signed host with the registered Ark identifier and the Development entitlement. Verify the effective container and environment before running the first write. Never point this test at the installed Production app.

## Results • 28 December 2026

These results use an isolated QA host linked against Ark's BrowserCore and VxShare and the actual Go viewer. They cover the archive and cloud code paths. A shipping binary walkthrough and any blocked cross-device checks remain separate.

| Surface                             | Observed result                                                                                                                                                                                                                                                                                                                                                                                                               |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Build Mac                           | Passed Development create, fresh-process lookup and import, update, revoke, reissue, and nested folder-only sharing. Verified 22/43-character components, ciphertext in the public record, an ID-only receipt, the expected Keychain group, unlocked accessibility and the synchronizable attribute.                                                                                                                          |
| Anonymous Go                        | Chromium and WebKit returned HTTP 200 on Development lookup, decrypted valid snapshots, rejected a wrong key, copied the complete canonical link, exported JSON, reflected updates and rejected revoked links. The network assertions found no fragment key in the outgoing requests. Ark imported the downloads and restored the nested pin, Today tab and split.                                                            |
| Mini Mac                            | Resolved “No matching profile found” by registering the mini with approval and creating the separate Vezham Ark Mac Development Lab Mini profile with one Mac and one existing certificate. The checksum, signature, native launch, publication, import, relaunch, revoke, reissue and nested folder checks passed.                                                                                                           |
| Mac ↔ mini                          | Each Mac published a separate synthetic collection. The remote device resolved each original UUID, authenticated the ciphertext, restored the split and nested folder and updated it under the original link. The build Mac initially saw the mini's receipt before its key. Retry succeeded without transferring a URL or key.                                                                                               |
| Missing owner key • build Mac       | Removed the key for a new disposable share. Owner lookup reported a missing key and publication refused to overwrite the live link. The complete reader URL remained usable until the owner revoked the exact receipt ID. After reissue, revoking with the stale ID failed and the fresh link still opened. Both test records and the receipt were cleaned up.                                                                |
| iPhone 17 • iOS 26.3                | Verified the temporary-unavailability message. After Apple Account verification, CloudKit rejected a temporary bundle ID. Rechecked with the registered ID on a simulator with no existing Ark install. Creation, import, relaunch, restart, update, revoke, reissue, old-link denial, nested folder and cleanup passed. The remote key was absent in both directions, including the delayed retry after a simulator restart. |
| iPad Pro 11-inch (M5) • iPadOS 26.3 | After Apple Account verification, create, import, relaunch, update, revoke, reissue, old-link denial, nested folder and cleanup passed. In both directions the private receipt arrived without the remote key during the retry window.                                                                                                                                                                                        |
| iPhone Duo • iOS 27.3               | Simulator boot reported Data Migration Failed. After Apple Account verification, publication, import, relaunch, same-link update, revoke, reissue, old-link denial, nested folder and cleanup passed. Both directions saw the private receipt but the key was still missing after 24 retries.                                                                                                                                 |
| Local regression checks             | 5 VxShare tests, 227 BrowserKit tests and 19 Go unit tests passed. The iOS simulator build compiled. The local Go rebuild omitted the Development token.                                                                                                                                                                                                                                                                      |
| Additional browser fixtures         | 20 of 35 Playwright cases passed. Chrome and Edge were absent, and the Playwright Firefox build could not find its temporary profile on retry. Those 15 cases failed at browser launch. The signed-out live Chromium and WebKit results above are independent.                                                                                                                                                                |

The mini ran six local checks per simulator, one device at a time through Rex. All 18 passed. The separate Mac-to-simulator and simulator-to-Mac owner lookups failed for all three simulators. Each lookup allowed 24 five-second waits plus CloudKit lookup time. No remote update ran without its key.

After revocation, a separate read-only check confirmed that all seven synthetic receipts were absent from the private Development database. The simulator QA copies were removed and the mini reported no booted simulators. The approved Mac registration and its Development provisioning profile remain available. Production, public roles and releases were unchanged.

### How to interpret the results

The two Macs received each other's keys through iCloud Keychain. The harness shared only a synthetic source UUID for each lookup. It never supplied a URL or a key to the receiving device. A receiver had to reconstruct the URL and decrypt the original snapshot to pass.

Opening a complete link as a recipient and managing a link as its owner are different tests. A recipient already has the key in the fragment. An owner starting from a Space UUID needs both the private CloudKit receipt and the corresponding Keychain item. A local item marked synchronizable proves that the app requested syncing. It does not establish delivery.

### Keychain diagnosis • 28 December 2026

The immediate blocker was **device trust for iCloud Keychain**. After removing the QA apps, we booted the same three simulators separately on the mini using Xcode 27.3. Apple's security service reached the same sequence on iPhone 17 and iPad Pro (26.3) and Duo (27.3).

1. CloudKit became available and the system reported cloud data protection enabled.
2. Apple's device trust service (Octagon) reported an iCloud account with status `Untrusted`.
3. CloudKit Keychain Sync (CKKS) transitioned through `lose_trust` to `waitfortrust`. The two Macs reported `ready` for both Applications and Passwords.

This reproduces the blocker independently of Ark. It does not establish why each device failed to join the trusted set or whether every simulator has the same limitation. Cocoa error 4099 from the status tool is inconclusive. A restricted process on the working build Mac also received 4099.

The [VxShare key store](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-share/Sources/VxShare/OwnerKeychain.swift) requests [synchronizable items](https://developer.apple.com/documentation/security/ksecattrsynchronizable) when saving, reading and removing. It uses `WhenUnlocked`, permits syncing and uses the [data protection Keychain](https://developer.apple.com/documentation/security/ksecusedataprotectionkeychain). The QA hosts reported the same [default access group](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps), `P9W66784XL.app.vezham.ark`. Changing entitlements or moving the key into the receipt would not establish device trust.

To reproduce on the mini with one simulator running, run this after startup settles. This prints only selected state labels. Log wording can change between OS builds. An empty result is inconclusive.

```sh
xcrun simctl list devices booted
xcrun simctl spawn booted log show --last 12m --style compact --info \
  --predicate 'process == "securityd" AND (category CONTAINS[c] "ckks" OR category CONTAINS[c] "octagon" OR eventMessage CONTAINS[c] "ckks" OR eventMessage CONTAINS[c] "octagon")' \
  | grep -Eio 'CDP is (ENABLED|DISABLED)|ending in (CloudKitNewlyAvailable|Untrusted|Trusted|Ready|waitfortrust|lose_trust),|trust status to: [a-z_]+'
```

Apple describes [device approval for Keychain syncing](https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web) separately from Apple Account sign-in. On a test device, check [Settings → Apple Account → iCloud → Passwords → Sync this Device](https://support.apple.com/en-us/109016) if available. Only the account owner should complete an approval prompt. Do not reset encrypted data, disable protection or transfer a key manually. Verify both directions on a physical iPhone and iPad with the same account and signed access group, keeping the source UUID stable and withholding the complete URL.

## Repeatable checks

1. Confirm a matching Development profile for both Macs, the same iCloud account and keychain sync on all test endpoints, the same app access group and the correct Development entitlement. Keep the devices unlocked. If a separate simulator host is used, check its effective simulated access group against the signed app. A different bundle ID alone can change the default group.
2. Make a fresh synthetic Space with a nested folder, a pin inside it, a Today page, a 40/60 split and a private test profile label. Use public example URLs. Confirm the snapshot drops the profile label and separate pin home metadata. Share the folder separately and verify unrelated tabs are absent.
3. On the first device create a share, quit and reopen, then call `find` for its source UUID. Check the receipt, Keychain attributes and public record. Do not inspect or print the key. Save only pass/fail evidence.
4. On the second device use the same synthetic source UUID. Do not paste the URL or seed its Keychain. Wait for the receipt and key independently. Require authenticated decryption and compare the imported Space, nested membership, pane order and sizes. Repeat on a new launch.
5. Update the original share from that second device. Confirm the first device reads the new content with its original URL. Create a separate share on the second device. Recover it independently from the first device to prove key delivery in the reverse direction. Repeat for each simulator, shutting it down before moving on.
6. Revoke, then confirm the old URL cannot be read, the owner cannot resolve it and there is no remaining usable key for that share. Reissue from the same source. Confirm both the ID and key change, and the first link stays unreadable. Revoke QA links, then clean up only the test records and test apps.
7. For a missing-key test, generate a separate source UUID and verify that no receipt exists before publication. Keep the resulting link in memory as a reader. Remove only the new item's key through the test host, then verify that owner lookup reports the specific missing key, replacement fails and the reader can still open the link. Revoke by the exact ID and reissue. Retry the old revocation and confirm a conflict while the new link remains readable. Retire the replacement and clean up the two test records and the receipt. Never run this against a user's collection.

### Go preview

Run the viewer from `vx-go` with `V_GO_CK_ENV=development`, an origin-restricted browser token in `V_GO_ARK_CK_TOKEN` and localhost TLS paths in `GO_TLS_CERT` and `GO_TLS_KEY`. Supply values through local test configuration. Use `localhost:8080` in CloudKit's allowed domain field. Never relax public record permissions to fix HTTP 401.

```sh
pnpm nx run go:preview --skipNxCache
```

Use only the synthetic link's path and fragment with `https://localhost:8080`. Check an anonymous request to the Development public record lookup, restricted to the expected record name and the payload field. Inspect requests for accidental key, cookie, authorization header and referrer inclusion without logging them. Try a wrong key and an incomplete URL. A revoked record can return HTTP 200 with an empty payload or a missing-record response. HTTP 401 points to the token, environment or origin. Check HTTPS, host and port exactly.

After the run stop the preview. Unset the temporary variables, run `pnpm nx run go:build --skipNxCache` and check that the preview token is absent from the regenerated output.

### Native regression suite

Run BrowserKit’s integration tests from the Ark repository root on the build Mac. The [shared package repository](https://github.com/vezham/vx-apple-pkgs) runs the VxShare unit tests.

```sh
pnpm nx run browser-kit:test-swift --skipNxCache
```

### Diagnosis

| Observation                            | Next check                                                                                                                                                                                                                                                        |
| -------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| No account                             | Sign in on that endpoint. Simulator sign-in is separate from the host.                                                                                                                                                                                            |
| Temporarily unavailable                | Check Apple Account verification alerts, network and device readiness. Retry after resolving the alert. This state alone says nothing about key delivery.                                                                                                         |
| Restricted                             | Review device restrictions with the device owner.                                                                                                                                                                                                                 |
| Receipt arrived, key missing           | Check [Keychain syncing](https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web), account, group, source ID and the original device. Preserve the encrypted record while waiting.                                                      |
| No matching profile                    | Compare the Mac with [Apple Developer devices](https://developer.apple.com/help/account/devices/devices-overview/) and the profile's device list. Obtain approval before using a new annual device slot.                                                          |
| Permission failure with invalid bundle | Verify the app ID attached to the container. A simulator host with an arbitrary bundle ID can have the right Keychain group and still be refused by CloudKit. Preserve an existing Ark install. Use an isolated test device where the registered ID is available. |
| Duo migration warning                  | Check simulator boot state, then app launch and the app's own result separately. A simulator warning does not prove an Ark data migration failure.                                                                                                                |
