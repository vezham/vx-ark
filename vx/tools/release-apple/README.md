# Apple release tools

The Mac commands build from a Git ref and read `vx.deploy.yaml` from that export.
Use the app's wrapper where available, or pass the app directory as the first argument.

- `install-mac.sh apps/ark [git-ref]` builds and installs a local Mac app.
- `release-mac.sh apps/ark [--local] <version> [git-ref]` packages a Developer ID release. With `--local`, it exports to disk without submitting to Apple's notary service.
- For Ark, use `apps/ark/tools/publish-mac.sh <version>` to verify locally. Add `--draft` to stage a GitHub draft for the [Mac release workflow](../../../.github/workflows/ark-release-mac.yml). See [publishing instructions](../../../apps-docs/docs/content/docs/ark/mac-releases.mdx#publishing-to-github).
- `publish-mac.sh <app-directory> <version>` is the R2 publisher for apps with a configured bucket.

These scripts expect workspace dependencies, XcodeGen, Xcode, and jq. The release command also uses the signed-in Xcode account, the Sparkle signing key and `dmgbuild==2.0.0`. Cloudflare credentials are supplied through Wrangler. App-specific export, optional WebKit bundling, and release validation hooks stay in the app's `tools/` folder.

For in-app updates, follow the [VxUpdates integration guide](https://github.com/vezham/vx-apple-pkgs/blob/timeline/packages-apple/vx-updates/README.md). Each app has its own Sparkle feed, public key and checks for work that must finish before relaunch.

## Shared Mac installer

The release script takes [the template](dmg/dmg.py) and its universal background from the same Git ref as the app. Each app supplies its full name in `vx.app.yaml` (`core.name`, generated as `VX_APP_NAME`) and its product name in `vx.deploy.yaml`. For example, the **Vezham Notes** volume shows **Notes.app** and an Applications shortcut. The volume icon comes from the app bundle's `.icns` resource.

For a local preview, activate the Python environment containing `dmgbuild`, generate the app metadata, then pass an existing built app and a fresh output path from the workspace root.

```sh
pnpm nx run ark:metadata:generate
bash vx/tools/release-apple/build-dmg.sh apps/ark /path/to/Ark.app /tmp/Ark-preview.dmg
```

The preview only creates a disk image. During a release, the app's `tools/mac-sign-dmg.sh` hook handles signing and notarizing the outer image.

To change just the artwork, supply `Mac/Distribution/dmg-background.tiff` in the app directory at 640 × 390 points with 1× and 2× representations. A custom `Mac/Distribution/dmg.py` takes precedence over the entire template, including the volume title. Historical refs retain their own layout. Refs predating both templates use `create-dmg`.
