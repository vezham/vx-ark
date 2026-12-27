# Share as Link

See the [Go handbook](../../../../vx/handbooks/go/README.md) for the shared link format, Keychain ownership and [Development verification results](../../../../vx/handbooks/go/qa.md).

Ark uses the local VxShare Swift package with the app's CloudKit container. Browser sync can stay off. On Mac choose Share Space or Share Folder → Share as Link. On mobile use Settings → Share Space Links or the folder menu. Check the preview before creating or updating a link. Anyone who receives the complete URL can view the snapshot, including query strings and fragments in the shared pages. Revocation stops future lookups. It cannot erase downloaded copies.

On Mac use Import and Export → Import Shared Link. On iPhone and iPad choose Import Shared Link in Settings. Review the pages before importing as a new Space. The JSON file option works independently.

Ark shares `https://go.vezham.app/ark/<id>#<key>`. Copy the complete URL for import. VxShare encodes the UUID in 22 Base64URL characters. The viewer converts it back to 32 lowercase hex digits to look up `ark-<hex>`, reads the 43-character key from the fragment and decrypts locally.

## CloudKit setup

Use the environment corresponding to the signed app. For Ark the container is `iCloud.app.vezham.ark`. Keep the following schema separate from browser and membership sync.

- `VxSnapshot.payload` is Bytes in the public database. Grant only world read, iCloud create and creator write. Lookup by record name needs no query index.
- `VxShareReceipt.link` is a String in the owner's private database. Store only the 22-character ID, or an empty string after revocation. Keep the owner's key in Apple Keychain. If it has not synced, retry on the original device or revoke the old link before sharing again. The target public permissions for this type are empty. Verify all three roles before promoting any schema.
- Set up a web API token restricted to the Go origin for each environment. See the vx-go app README. Verify a signed synthetic create, unauthenticated web read, update, revoke and new publication with a different URL before enabling distribution.

## Development web checks

Use a Development-signed build and a synthetic Space. In the Ark Development web token's Allowed Origins enter `localhost:8080` without a scheme or path. Follow the TLS preview instructions in `vx-go/apps/go/README.md`. Open the link in a signed-out browser by replacing only the origin with `https://localhost:8080`. Keep the original link for Ark import. A native CloudKit read alone does not test anonymous access.

Verify the nested folder and split panes, copy the link, download the file and import both in Ark. Update the same link, confirm the new content, then revoke it. Re-share and confirm the new link works while the original stays unavailable. Revoke the test link when done.

If the viewer receives HTTP 401, check the web token, environment and exact HTTPS origin. Plain HTTP and a mismatched port failed with this token. Keep the origin restricted. A revoked link instead returns a successful lookup with an empty payload or a missing record.

## Before Production

- Review Development Security Roles for VxShareReceipt. World read was removed. Check and remove the remaining public iCloud create and creator write grants before deployment. Keep VxSnapshot permissions as specified above.
- Configure a separate Production web token for the final origin. Repeat the signed-out read, import, update and revocation checks there before distributing links.

## Legacy QA service

Run the service with Node 24 or later. Set `ARK_COLLECTIONS_PUBLISHER_KEY` to a randomly generated secret of at least 32 bytes and keep it in your secret store. Set `ARK_COLLECTIONS_DB` to a persistent SQLite file accessible only to the service account. Run `node apps/ark/tools/collections/server.mjs`. It listens on loopback port 8787, configurable with `PORT`. For remote use, forward a dedicated HTTPS origin to the loopback listener and redact reader paths and Authorization headers from proxy logs.


In builds with link sharing enabled, enter the service origin and publisher key, then choose **Publish Snapshot**. The sheet displays the reader link. Publishing again updates the same link. **Find Link** retrieves an existing link for this collection and origin. **Revoke Link** immediately removes the hosted snapshot. Reissuing it creates a fresh reader link.

Each service instance has one publisher. Anyone who holds its publisher key can manage that instance’s collections. Give readers only the individual collection link. Readers see the ordered pin and open-tab titles and URLs, including any query strings in those URLs. Keep the SQLite file and publisher key in separate backups. Restoring an older database can also restore revoked links.

## Neon QA deployment

The `ark-collections-qa` Free project runs in AWS Singapore. Its collection service origin is `https://br-sweet-wildflower-bi1bmjja-collections.compute.c-5.ap-southeast-1.aws.neon.tech`. The QA Mac stores its publisher credential in Keychain under service `Ark Collections QA`, account `ark-collections-qa`.

The function in `neon/index.mjs` uses the branch's injected `DATABASE_URL` and the `ARK_COLLECTIONS_PUBLISHER_KEY` function secret. Apply `neon/schema.sql` to the target database, install the driver's locked dependencies in the `neon` directory with `pnpm --ignore-workspace install --frozen-lockfile`, and deploy the entry file as the `collections` function. Both backends use the same HTTP handler.
