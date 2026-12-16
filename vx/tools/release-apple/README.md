# Apple release tools

The Mac commands build from a Git ref and read `vx.deploy.yaml` from that export.
Use the app's wrapper where available, or pass the app directory as the first argument.

- `install-mac.sh apps/ark [git-ref]` builds and installs a local Mac app.
- `release-mac.sh apps/ark [--local] <version> [git-ref]` packages a Developer ID release. With `--local`, it exports to disk without submitting to Apple's notary service.
- For Ark, use `apps/ark/tools/publish-mac.sh <version>` to verify locally. Add `--draft` to stage a GitHub draft for the [Mac release workflow](../../../.github/workflows/ark-release-mac.yml). See [publishing instructions](../../../apps-docs/docs/content/docs/ark/mac-releases.mdx#publishing-to-github).
- `publish-mac.sh <app-directory> <version>` is the R2 publisher for apps with a configured bucket.

These scripts expect workspace dependencies, XcodeGen, Xcode, and jq. The release command also uses the signed-in Xcode account, Sparkle signing key, and create-dmg for a notarized release. Cloudflare credentials are supplied through Wrangler. App-specific export, optional WebKit bundling, and release validation hooks stay in the app's `tools/` folder.
