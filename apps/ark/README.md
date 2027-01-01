# Vezham Ark

Vezham Ark is a browser for iPhone, iPad, and Mac inspired by Arc Browser. We’re building it in public to keep the parts we loved about Arc alive, with a few tweaks of our own. Our aim is to keep Ark open for the long haul, so anyone can follow along, contribute, or carry it forward.

[Watch the 44-second tour](../../README.md#watch-the-44-second-tour) · [See Mac benchmark results](../../README.md#mac-performance)

## Development

`App/` contains the mobile client, `Mac/` contains the desktop client, and [BrowserKit](../../packages-apple/browser-kit/Package.swift) holds their shared Swift modules.

Ark, Ark Lab and BrowserKit use [vx-apple-pkgs](https://github.com/vezham/vx-apple-pkgs) through Swift Package Manager. All three pin version `27.5.0` from GitHub. Update both XcodeGen specs, the BrowserKit manifest and its SwiftPM lockfile together. The minimum system version is 26 on macOS, iOS and iPadOS.

- VxWorkspace and VxUI supply desktop layouts, mobile sidebar adaptation, split panes, navigation, drag geometry, themes and motion. Ark supplies tab content, drag eligibility, browser data and display posture.
- VxSettings, VxShortcuts, VxAbout, VxMembership and VxUpdates supply reusable preferences, bindings, credits, cards and updates. Ark retains its preference keys, website conflicts, feeds and branding.
- VxCommands handles generic ranking and calculations. VxOnboarding provides setup and import presentation. Ark owns providers, migration, sign-in review and browser actions.
- VxCanvas and VxMarkup supply boards, annotation editing and rendering. Ark owns web capture, attachments and destinations.
- VxSync provides the folder transport, private CloudKit bridge and keyed merge. BrowserSyncSchema in BrowserKit preserves Ark's namespaces, identifiers, exclusions and merge policy. VxShare supplies snapshot sheets. Ark supplies previews and controls acceptance.
- VxAgents supplies the loopback server, permission views and client setup. Ark owns tools and grants. Only [Ark Lab](../ark-lab/README.md) links VxLab. Benchmark builds use VxBenchmark.

To test local benchmark tools, set `VX_TOOLS` to the absolute path of `packages-apple/vx-benchmark/tools` in the shared checkout. The metadata CLI, benchmark helpers and distribution tools remain pinned to [version 27.5.0](https://github.com/vezham/vx-apple-pkgs/releases/tag/27.5.0) for CI and release builds.

After `pnpm nx run ark:build-mac`, run `python3 apps/ark/tools/check-workspace.py --extended` on a Mac with an active desktop. It moves the pointer, uses disposable homes and writes screenshots and logs to the printed temporary directory. Omit `--extended` for just the eight split and drag scenarios. Use `--app /path/to/Debug/Ark.app` to repeat them with a previous Debug build.

Run `pnpm install --frozen-lockfile` at the workspace root after a normal clone. The [@vezham/config-apple](https://www.npmjs.com/package/@vezham/config-apple) CLI powers `pnpm nx run ark:metadata:generate` and the Apple release scripts. The [benchmark runner](tools/benchmark-layouts.md) downloads its verified Python helpers on first use.

You can upgrade each component independently.

- For Swift, select the same published version in [Ark](project.yml), [Ark Lab](../ark-lab/project.yml) and [BrowserKit](../../packages-apple/browser-kit/Package.swift). Regenerate the projects, build both apps, run BrowserKit’s tests and commit its updated `Package.resolved`.
- For the CLI, update the catalog in `pnpm-workspace.yaml`, refresh `pnpm-lock.yaml` and check the generated Apple metadata.
- For benchmark helpers, update the version and SHA-256 together in [tools.lock.json](ArkBenchmarks/tools.lock.json) and run the benchmark checks.
- For distribution tools, update the version and SHA-256 in [distribution.lock.json](tools/distribution.lock.json) and verify the download with `python3 apps/ark/tools/apple_tools.py distribution`.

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

- Run `pnpm nx run ark-lab:build-mac` to build the [Ark Lab harness](../ark-lab/README.md) with mock browser data.
- See [CallAudio](tools/call-audio/README.md) for the audio experiments and [WebKit bundling](tools/call-audio/webkit/BUNDLING.md) for building and installing the optional custom engine. The default build uses system WebKit.
- See the [filter rule builder](tools/filter-rules/README.md) to build and host rules. Ark uses bundled starter rules by default. Set `filterRulesUrl` in `vx.deploy.yaml` to enable downloads from your HTTPS rule endpoint.
- See [Mac releases](../../apps-docs/docs/content/docs/ark/mac-releases.mdx) for signing, notarization, DMGs and Sparkle feeds. Configure Developer ID signing and Sparkle in `vx.deploy.yaml`. Ark's release commands call the [shared Apple release tools](https://github.com/vezham/vx-apple-pkgs/tree/27.5.0/vx/tools/release-apple). Local development builds leave Sparkle disabled.
- Use [Ark Mac release](../../.github/workflows/ark-release-mac.yml) to verify a signed GitHub draft. Publication is opt-in. See [Publishing to GitHub](../../apps-docs/docs/content/docs/ark/mac-releases.mdx#publishing-to-github) for the release Mac commands.
- Run [Ark CI](../../.github/workflows/ark.yml) from the Actions tab for native builds and BrowserKit tests.
- Run [ArkBenchmarks](tools/benchmark-layouts.md) with `pnpm nx run ark:benchmark --suite=smoke`. The nightly suite adds large libraries, page visits, media and BrowserBench. Versioned Mac releases require the full suite. [GitHub Actions](../../.github/workflows/ark-benchmarks.yml) also runs it on demand, independently of development QA.

[Third-party notices](THIRD-PARTY-NOTICES.md)
