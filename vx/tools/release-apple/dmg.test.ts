import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  rmSync,
  writeFileSync
} from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { type TestContext, test } from 'node:test'

const tools = path.resolve('vx/tools/release-apple')
const fixture = (t: TestContext, product: string, iconFile: string) => {
  const dir = mkdtempSync(path.join(tmpdir(), 'installer test '))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const project = path.join(dir, 'source')
  const config = path.join(project, 'Config/Generated')
  const distribution = path.join(project, 'Mac/Distribution')
  const app = path.join(dir, `${product}.app`)
  const resources = path.join(app, 'Contents/Resources')
  const icon = path.join(resources, iconFile.replace(/(\.icns)?$/, '.icns'))
  for (const folder of [config, resources])
    mkdirSync(folder, { recursive: true })
  writeFileSync(
    path.join(config, 'macos.xcconfig'),
    `VX_APP_NAME = Vezham ${product}\n`
  )
  writeFileSync(
    path.join(app, 'Contents/Info.plist'),
    `<plist><dict><key>CFBundleIconFile</key><string>${iconFile}</string></dict></plist>`
  )
  writeFileSync(icon, 'icon')

  // vx-bot/NOTE: Execute the real settings on Linux without creating a disk image.
  writeFileSync(
    path.join(dir, 'dmgbuild'),
    `#!/usr/bin/env python3
import argparse, json, runpy
parser = argparse.ArgumentParser()
parser.add_argument("-s")
parser.add_argument("-D", action="append")
parser.add_argument("volume_name")
parser.add_argument("output")
args = parser.parse_args()
settings = runpy.run_path(args.s, init_globals={
    "defines": dict(item.split("=", 1) for item in args.D),
    "volume_name": args.volume_name,
})
keys = ["volume_name", "icon", "background", "files", "symlinks", "window_rect", "icon_locations"]
print(json.dumps({k: settings.get(k) for k in keys}))
`,
    { mode: 0o755 }
  )
  const run = () =>
    spawnSync(
      'bash',
      [
        path.join(tools, 'build-dmg.sh'),
        project,
        app,
        path.join(dir, 'preview.dmg')
      ],
      {
        cwd: dir,
        env: { ...process.env, PATH: `${dir}:${process.env.PATH}` },
        encoding: 'utf8'
      }
    )
  const settings = () => {
    const result = run()
    assert.ifError(result.error)
    assert.equal(result.status, 0, result.stderr)
    return JSON.parse(result.stdout)
  }
  return { app, icon, distribution, run, settings }
}

for (const [product, iconFile] of [
  ['Ark', 'AppIcon'],
  ['Notes', 'Notes Logo.icns']
]) {
  test(`${product} uses the shared layout, full name and its own icon`, t => {
    const { app, icon, settings } = fixture(t, product, iconFile)
    const background = path.join(tools, 'dmg/dmg-background.tiff')
    assert.ok(existsSync(background))
    assert.deepEqual(settings(), {
      volume_name: `Vezham ${product}`,
      icon,
      background,
      files: [app],
      symlinks: { Applications: '/Applications' },
      window_rect: [
        [200, 120],
        [640, 422]
      ],
      icon_locations: {
        [`${product}.app`]: [163, 195],
        Applications: [477, 195]
      }
    })
  })
}

test('an app can supply artwork or keep a historical custom layout', t => {
  const { distribution, settings } = fixture(t, 'Notes Pro', 'AppIcon')
  mkdirSync(distribution, { recursive: true })
  const art = path.join(distribution, 'dmg-background.tiff')
  writeFileSync(art, 'art')
  assert.equal(settings().background, art)
  writeFileSync(
    path.join(distribution, 'dmg.py'),
    'window_rect = ((200, 120), (520, 260))'
  )
  const legacy = settings()
  assert.equal(legacy.volume_name, 'Notes Pro')
  assert.deepEqual(legacy.window_rect, [
    [200, 120],
    [520, 260]
  ])
})

test('a missing bundle icon fails packaging', t => {
  const { icon, run } = fixture(t, 'Notes', 'AppIcon')
  rmSync(icon)
  const result = run()
  assert.notEqual(result.status, 0)
  assert.match(result.stderr, /Missing disk image icon/)
})
