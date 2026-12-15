# Ark collection links

Run the service with Node 24 or later. Set `ARK_COLLECTIONS_PUBLISHER_KEY` to a randomly generated secret of at least 32 bytes and keep it in your secret store. Set `ARK_COLLECTIONS_DB` to a persistent SQLite file accessible only to the service account. Run `node apps/ark/tools/collections/server.mjs`. It listens on loopback port 8787, configurable with `PORT`. For remote use, forward a dedicated HTTPS origin to the loopback listener and redact reader paths and Authorization headers from proxy logs.

In Ark for Mac, **Share Space** and **Share Folder** offer **Share as File…**. **Share as Link…** is disabled while publishing requires a service URL and publisher key. This does not revoke existing links.

In builds with link sharing enabled, enter the service origin and publisher key, then choose **Publish Snapshot**. The sheet displays the reader link. Publishing again updates the same link. **Find Link** retrieves an existing link for this collection and origin. **Revoke Link** immediately removes the hosted snapshot. Reissuing it creates a fresh reader link.

Each service instance has one publisher. Anyone who holds its publisher key can manage that instance’s collections. Give readers only the individual collection link. Readers see the ordered pin and open-tab titles and URLs, including any query strings in those URLs. Keep the SQLite file and publisher key in separate backups. Restoring an older database can also restore revoked links.

## Neon QA deployment

The `ark-collections-qa` Free project runs in AWS Singapore. Its collection service origin is `https://br-sweet-wildflower-bi1bmjja-collections.compute.c-5.ap-southeast-1.aws.neon.tech`. The QA Mac stores its publisher credential in Keychain under service `Ark Collections QA`, account `ark-collections-qa`.

The function in `neon/index.mjs` uses the branch's injected `DATABASE_URL` and the `ARK_COLLECTIONS_PUBLISHER_KEY` function secret. Apply `neon/schema.sql` to the target database, install the driver's locked dependencies in the `neon` directory with `pnpm --ignore-workspace install --frozen-lockfile`, and deploy the entry file as the `collections` function. Both backends use the same HTTP handler.
