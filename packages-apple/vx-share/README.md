# VxShare

A Swift package for sharing encrypted snapshots from Apple apps. Each app chooses its own CloudKit container and stable lowercase product slug. Pass a stable local UUID per collection and a validated, privacy-filtered Data value of at most 700,000 bytes. Call find before publish, pass the expected URL for updates and revoke, and reload after a conflict. The private receipt tracks only the current snapshot ID. An empty public payload marks revocation and prevents an older client from silently restoring it.

See the [Go handbook](../../vx/handbooks/go/README.md) for the security model and cross-device checks.

Go URLs use `https://go.vezham.app/<product>/<id>#<key>`. Generate a UUID on the device and encode its 16 bytes in network order as 22 unpadded Base64URL characters. Each new link has a 32-byte key encoded as 43 unpadded Base64URL characters. Keep the fragment in the browser during web lookup. Never log a full URL.

CloudKit public lookups and AES-GCM authenticated data both use the UTF-8 record name `<product>-<32 lowercase UUID hex digits>`. The path `/ark/ASNFZ4mrze8BI0VniavN7w` maps to `ark-0123456789abcdef0123456789abcdef`. The mapping requires no ID registry or lookup service. AES-GCM uses a 12-byte nonce and a 16-byte tag. Public CloudKit records still reveal record metadata and ciphertext size.

The private receipt stores only the 22-character ID in the existing String field. VxShare saves the owner's key separately in a synchronizable Keychain item scoped to the signed app, container, iCloud user, collection and snapshot. The key is accessible when the device is unlocked. Cross-device access depends on iCloud Keychain and the same app access group. Never fall back to storing a key in CloudKit or preferences.

If the receipt arrives before the key, wait for Keychain sync, retry on the original device or revoke the exact ID. Revocation empties the public payload before removing the key and clearing the receipt. A new publication creates a fresh ID and key. Anyone holding the full link can still read a live snapshot. Revoking cannot recall copies. Pre-release long links are outside this format.

Add a product-specific decoder and viewer to vx-go and validate incoming data independently in the native app. Ark's setup is documented in apps/ark/tools/collections.

Run `swift test --package-path packages-apple/vx-share` on a Mac.
