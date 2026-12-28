# Choosing a sharing model

Ark implements an encrypted, read-only snapshot. The following design for managed access is a proposal for future apps. No permission service, Drive database or Android or Windows owner client ships as part of this change.

## Keep the URL independent of storage

Use the product slug to select the product adapter. Generate one opaque ID per independently revocable share. Keep internal object IDs, user IDs, provider names, bucket paths and database keys out of the public route. Preserve the public ID when changing storage. Never reuse a revoked ID.

| Intent                                                    | Route example                                                   | Decision                                                                                                     |
| --------------------------------------------------------- | --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| Anyone with a complete Ark link can open an exported copy | `/ark/<id>#<key>`                                               | The viewer decrypts the snapshot locally. No recipient account is required.                                  |
| Only authorized people can access a live Drive resource   | `/drive/<id>`                                                   | Authenticate when required and authorize before returning metadata or content. Default to restricted access. |
| Copy a link for people who already have access            | Existing managed URL                                            | Leave the grant set unchanged. Offer access requests without disclosing private titles.                      |
| One product supports both models                          | Reserve an unambiguous managed path such as `/<product>/s/<id>` | Reject incomplete snapshot URLs. Never infer the mode from whether the key was supplied.                     |

The shared viewer can render a product's validated payload. Ark can continue to use CloudKit directly. Generating an ID requires no database. Enforcing managed permissions does require a trusted service with durable state. A Postgres provider such as Neon is one option. Private object storage can hold large files independently. GitHub can host code and static assets. Never put live payloads, keys, identity grants or a privileged credential in a public repository.

## Drive as a design test

| Scenario                             | Required check                                                                                                                                         |
| ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Personal or team ownership           | Keep personal ownership distinct from organization ownership. Audit transfers, offboarding and removal of the last manager.                            |
| Named recipient or group             | Verify the current account, tenant and membership on every request. Forwarding a URL does not grant membership.                                        |
| Guest                                | Verify the invited address with a short-lived challenge. Bind the session to that invitation and expire it.                                            |
| Viewer, commenter, editor            | Check reading, commenting, editing, download, export, sharing, deletion and grant management separately. Editing must not imply ownership.             |
| Folder, restricted child, shortcut   | Evaluate inherited and direct grants, stop inheritance at defined boundaries and recalculate on move. Check a shortcut's target separately.            |
| Multiple grants                      | Check tenant restrictions first. Removing one grant can leave another valid path. Show the owner why access remains.                                   |
| Expiry, passcode or limited use      | Enforce on the server before returning bytes. Rate-limit attempts, count uses atomically and bound signed download lifetimes.                          |
| Public to restricted                 | Revoke the old public access path first. Use a new grant and fresh keys for future encrypted versions. An already distributed copy cannot be recalled. |
| Trash, restore or delete             | Suspend access in trash. Invalidate cached previews and short-lived downloads. Recheck grants on restore and leave revoked links dead.                 |
| Live edits, versions and large files | Bind edits and comments to the resource and version. Check conflicts, range requests, resumed downloads and concurrent revocation.                     |
| Missing service or offline client    | Deny fresh access on authorization failure. Explain limits on copies that were previously saved offline.                                               |

Test with two tenants, two groups, invited and uninvited users, an external guest and a restricted subtree. Exercise each permission both through the UI and through the service. Record subject, action, grant and outcome without logging bearer credentials.

## Device boundaries

- A browser on Android, Windows or another platform can implement the same HTTPS and Web Crypto reader. Test actual clients before claiming support. Ark's native owner flow assumes an Apple Account, CloudKit and the signed app's Keychain access group.
- iCloud Keychain cannot serve as the general enrollment protocol for a cross-platform app. A future service must independently verify identity, devices, recovery and withdrawal of trust. A resource ID alone never establishes a right to decrypt.
- Decide whether each product needs service-side search and previews or end-to-end encryption. For encrypted managed files, choose reviewed device enrollment and key distribution protocols before implementing roles. Plan for lost devices, membership changes, key rotation and recovery.

See [the current snapshot contract](README.md) and the design notes in `vx-go/apps/go/SHARING.md`.
