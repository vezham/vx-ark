import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { expect, test } from 'vitest'

test('generates both xcconfigs and Swift navigation without XcodeGen', () => {
  const root = mkdtempSync(path.join(tmpdir(), 'apple-metadata-'))
  try {
    writeFileSync(
      path.join(root, 'vx.app.yaml'),
      `core:
  id: example
  name: Example
  shortName: Example
  version: 1.2.3-beta.1+42
  description: Example app
  publisher:
    name: Example
    url: https://example.com
  url: https://example.com
`
    )
    writeFileSync(
      path.join(root, 'vx.deploy.yaml'),
      `targets:
  ios:
    bundleIdentifier: com.example.mobile
    deploymentTarget: '26.0'
    distribution: app-store-connect
  macos:
    bundleIdentifier: com.example.mac
    deploymentTarget: '26.0'
    distribution: developer-id
`
    )
    writeFileSync(
      path.join(root, 'vx.nav.yaml'),
      `navigation:
  - key: home
    title: Home
    href: /
    icon: house
`
    )
    const output = execFileSync(
      process.execPath,
      [
        '--import',
        'tsx',
        path.join(import.meta.dirname, 'cli.ts'),
        'generate',
        root,
        '--json'
      ],
      { encoding: 'utf8' }
    )
    const files = [
      path.join(root, 'Config/Generated/ios.xcconfig'),
      path.join(root, 'Config/Generated/macos.xcconfig'),
      path.join(root, 'Shared/GeneratedNavigation.swift')
    ]
    expect(JSON.parse(output)).toEqual(files)
    for (const file of files.slice(0, 2)) {
      const settings = readFileSync(file, 'utf8').split('\n')
      expect(settings).toContain('MARKETING_VERSION = 1.2.3')
      expect(settings).toContain('VX_APP_VERSION = 1.2.3-beta.1+42')
    }
    expect(readFileSync(files[2], 'utf8')).toContain('Home')
  } finally {
    rmSync(root, { force: true, recursive: true })
  }
})
