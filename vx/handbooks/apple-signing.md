# Apple App Signing and Distribution

Use Vezham’s existing Apple Developer Program organization for development and
distribution on iOS, iPadOS, macOS, watchOS, tvOS and visionOS. Adding a product
or platform does not require another membership.

## Company identity and public contact

| Purpose                            | Vezham default                                          |
| ---------------------------------- | ------------------------------------------------------- |
| Organization and legal seller      | Vezham Technologies Private Limited                     |
| Apple team ID                      | `P9W66784XL`                                            |
| Public developer and support email | `developers@vezham.com`                                 |
| Account administration             | Existing organization Account Holder in Apple Developer |

Use the same active mailbox as Google Play for public contact and verification.
It needs no separate Apple enrollment. Keep the Account Holder’s sign-in email
out of public listings and release files.

Before creating the first App Store record, check the [developer display name](https://developer.apple.com/help/app-store-connect/create-an-app-record/set-your-developer-name).
Apple lets organizations choose an eligible name when adding their first app.
Review public contact information separately in App Store Connect, including
[EU trader details](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/)
where applicable. A certificate request does not update the store listing.

## Choose the signing identity

| Channel                              | Certificate on the Vezham team | Release check                                                                              |
| ------------------------------------ | ------------------------------ | ------------------------------------------------------------------------------------------ |
| Development on registered devices    | Apple Development              | Check the target’s bundle ID, capabilities and development profile.                        |
| TestFlight and App Store Connect     | Apple Distribution             | Verify the signed archive and export settings for each platform.                           |
| Mac app and DMG distributed directly | Developer ID Application       | Verify the app and disk image signatures, notarization tickets and Gatekeeper assessments. |

Apple documents the [certificate types and supported platforms](https://developer.apple.com/help/account/certificates/certificates-overview/).
For a new product, register the appropriate bundle IDs for the app and its
extensions. Ark uses `app.vezham.ark`. Recheck managed capabilities for each
eligible app ID and platform before distribution.

For signed device builds and archives, select Vezham in Xcode and verify the
resolved build settings for each target.

```xcconfig
DEVELOPMENT_TEAM = P9W66784XL
CODE_SIGN_STYLE = Automatic
```

For a local App Store Connect export, set `teamID` to `P9W66784XL`,
`signingStyle` to `automatic`, `method` to `app-store-connect` and
`destination` to `export`. Upload and publication are separate steps.

## Direct Mac releases

1. Check the team and role in [Apple Developer membership details](https://developer.apple.com/account/).
   Xcode may display **Admin** even when the portal confirms **Account Holder**.
2. Xcode can [cloud sign the app](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/).
   For the local DMG signing workflow, run `security find-identity -v -p codesigning`
   and confirm a Developer ID Application identity for team `P9W66784XL`.
   Signing into a second Mac does not copy the private key.
3. If the identity is missing, the Account Holder can [issue a Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)
   using a [certificate signing request](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/)
   from the signing Mac. Use the company name and public mailbox. Install the
   returned certificate in the Keychain that holds the matching private key.
4. Sign, notarize and staple the app, then repeat for the DMG. Mount it read-only
   and verify the enclosed app. For Sparkle, check the ZIP signature against the
   app’s embedded public key and compare its contents with the mounted app.
5. Check release files and embedded profiles for personal names, email addresses
   and local paths. Keep private keys, credentials and signing logs out of Git and
   public downloads.

## Ark 1.1.32 reference

On 12 December 2026, the Mac beta (build 1702, commit `1d5de3fa`) passed
company signature, notarization and Gatekeeper checks for both the app and DMG.
The Sparkle ZIP matched the mounted app and its signature check rejected a
one-byte change. The release scan found no Account Holder name or email.

Xcode resolved the company team for Mac, iPhone and iPad using a local override.
This check covered build settings only. Ark had no watchOS, tvOS or visionOS targets.

The release Mac stored the following files relative to the workspace root.
These are local build outputs and may be absent on a fresh checkout.

- `dist/ark/beta/1.1.32/` contains `Ark-1.1.32.dmg`, `Ark-1.1.32.zip`,
  `appcast.xml` and `SHA256SUMS.txt`.
- `dist/ark/signing/` contains `Vezham.xcconfig`, `AppStoreExportOptions.plist`
  and local signing instructions.

At handoff, the release owner still had to deploy the reviewed CloudKit schema,
verify production sync, publish the release and test the hosted update.
See [Ark’s Mac release guide](../../apps-docs/docs/content/docs/ark/mac-releases.mdx)
and [deployment configuration](../../apps/ark/vx.deploy.yaml) for app-specific steps.
