# Vezham Ark

Vezham Ark is a browser for iPhone, iPad, and Mac inspired by Arc Browser. We’re building it in public to keep the parts we loved about Arc alive, with a few tweaks of our own. Our aim is to keep Ark open for the long haul, so anyone can follow along, contribute, or carry it forward.

[Watch the 44-second tour](../../README.md#watch-the-44-second-tour) · [See Mac benchmark results](../../README.md#mac-performance)

## Development

`App/` contains the mobile client, `Mac/` contains the desktop client, and [BrowserKit](../../packages-apple/browser-kit/Package.swift) holds their shared Swift modules.

Clone with `git clone --recurse-submodules` or run `git submodule update --init -- vendor/vx-apple-pkgs` from the workspace root after checkout. The [Apple packages](https://github.com/vezham/vx-apple-pkgs) submodule pins the Swift libraries, metadata generator and benchmark tools together. Use the standalone manifests to keep BrowserKit's dependencies limited to VxShare. Run `pnpm install --frozen-lockfile` in this workspace. No second Node installation is required.

To update the pin, check out a tested commit in `vendor/vx-apple-pkgs`, run Ark's generation, builds and tests, then stage the updated gitlink. Push the shared commit before publishing the Ark change.

Edit `vx.app.yaml` for app identity and version, `vx.deploy.yaml` for platform build settings, and `vx.nav.yaml` for the mobile sidebar’s Settings item.

From the workspace root, run `pnpm nx run ark:generate` to generate the Xcode project. Open `apps/ark/Ark.xcodeproj` and run the Ark scheme on an iOS simulator or ArkMac on your Mac. The corresponding CLI targets are `ark:build-ios` and `ark:build-mac`.

### About icon on iPhone and iPad

After changing `Shared/AppIcon.icon`, refresh both appearances of the 64-point About icon from the workspace root. The system selects the image that matches the current appearance.

```sh
tool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
for style in Default Dark; do
  "$tool" "$PWD/apps/ark/Shared/AppIcon.icon" --export-image \
    --output-file "$PWD/apps/ark/App/Resources/Assets.xcassets/AboutAppIcon.imageset/$style.png" \
    --platform iOS --rendition "$style" --width 64 --height 64 --scale 3
done
```

## Development tools

- Run `pnpm nx run ark-spike:build-mac` to build the [Spike harness](../ark-spike/README.md) with mock browser data.
- See [CallAudio](tools/call-audio/README.md) for the audio experiments and [WebKit bundling](tools/call-audio/webkit/BUNDLING.md) for building and installing the optional custom engine. The default build uses system WebKit.
- See the [filter rule builder](tools/filter-rules/README.md) to build and host rules. Ark uses bundled starter rules by default. Set `filterRulesUrl` in `vx.deploy.yaml` to enable downloads from your HTTPS rule endpoint.
- See [Mac releases](../../apps-docs/docs/content/docs/ark/mac-releases.mdx) for signing, notarization, DMGs and Sparkle feeds. Configure Developer ID signing and Sparkle in `vx.deploy.yaml`. Ark's release commands call the [shared Apple release tools](../../vx/tools/release-apple/README.md). Local development builds leave Sparkle disabled.
- Use [Ark Mac release](../../.github/workflows/ark-release-mac.yml) to verify a signed GitHub draft. Publication is opt-in. See [Publishing to GitHub](../../apps-docs/docs/content/docs/ark/mac-releases.mdx#publishing-to-github) for the release Mac commands.
- Run [Ark CI](../../.github/workflows/ark.yml) from the Actions tab for native builds and BrowserKit tests.
- Run [ArkBenchmarks](tools/benchmark-layouts.md) with `pnpm nx run ark:benchmark --suite=smoke`. The nightly suite adds large libraries, page visits, media and BrowserBench. Versioned Mac releases require the full suite. [GitHub Actions](../../.github/workflows/ark-benchmarks.yml) also runs it on demand, independently of development QA.

[Third-party notices](THIRD-PARTY-NOTICES.md)
