import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync
} from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { type TestContext, test } from 'node:test'

const helper = path.resolve('vx/tools/release-apple/generate-appcast.py')
const base = 'https://github.com/owner/repo/releases/download/'
const current = '1.2.10'
const previous = '1.2.9'
const oldest = '1.2'

const feed = (corrected: boolean) => {
  const item = (version: string, build: number, sources: number[]) => {
    const prefix = base + 'v' + (corrected ? version : current) + '/Ark%20Test'
    return `<item>
      <sparkle:version>${build}</sparkle:version>
      <sparkle:shortVersionString>${version}</sparkle:shortVersionString>
      <description><![CDATA[<enclosure url="${base}v${current}/Ark%20Test-${version}.zip"/>]]></description>
      <enclosure length="456" url="${prefix}-${version}.zip" sparkle:edSignature="zip=="/>
      <sparkle:deltas>${sources.map(source => `<enclosure url="${prefix}${build}-${source}.delta" sparkle:deltaFrom="${source}" sparkle:edSignature="delta=="/>`).join('')}</sparkle:deltas>
    </item>`
  }
  return `<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>${item(current, 33, [22, 11])}${item(previous, 22, [11])}${item(oldest, 11, [])}</channel>
  </rss>`
}

const fixture = (t: TestContext) => {
  const dir = mkdtempSync(path.join(tmpdir(), 'appcast-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  mkdirSync(path.join(dir, '.vx'))
  const read = (name = 'appcast.xml') =>
    readFileSync(path.join(dir, name), 'utf8')
  const write = (name: string, data: string) =>
    writeFileSync(path.join(dir, name), data, { mode: 0o755 })
  write(
    'generate_appcast',
    `#!/usr/bin/env node
const fs = require('node:fs')
const args = process.argv.slice(2)
fs.writeFileSync('args.json', JSON.stringify(args))
const output = args.includes('-o') ? args[args.indexOf('-o') + 1] : 'appcast.xml'
if (fs.existsSync(output)) fs.copyFileSync(output, 'seed.xml')
fs.copyFileSync('generated.xml', output)
if (fs.existsSync('fail')) process.exit(1)
`
  )
  const run = (xml: string, prefix = base) => {
    write('generated.xml', xml)
    const result = spawnSync(
      'python3',
      [helper, dir, 'test-account', prefix, 'Ark Test', current, dir],
      { cwd: dir, encoding: 'utf8' }
    )
    assert.ifError(result.error)
    assert.deepEqual(readdirSync(path.join(dir, '.vx')), [])
    return result
  }
  return { read, write, run }
}

test('GitHub ZIPs and deltas keep their own target tags and signatures', t => {
  const { read, write, run } = fixture(t)
  write('appcast.xml', 'previous feed')
  const result = run(feed(false))
  assert.equal(result.status, 0, result.stderr)
  assert.equal(read('seed.xml'), 'previous feed')
  assert.equal(JSON.parse(read('args.json'))[3], base + 'v' + current + '/')
  assert.equal(read(), feed(true))
  assert.equal(run(feed(true)).status, 0)
  assert.equal(read(), feed(true))
})

test('invalid feeds and failed generation leave the existing appcast intact', t => {
  const { read, write, run } = fixture(t)
  write('appcast.xml', 'previous feed')
  const xml = feed(false)
  for (const invalid of [
    '<rss>',
    xml.replaceAll(current, '1.2.11'),
    xml.replace('>1.2.9<', '>unknown<'),
    xml.replace('<item>', '<item><sparkle:version>999</sparkle:version>'),
    xml.replace('Ark%20Test22-11.delta', 'Ark%20Test33-11.delta'),
    xml.replace(
      'length="456" url="https://github.com',
      'length="456" url="https://elsewhere.example'
    ),
    xml.replace(
      'Ark%20Test-1.2.zip" sparkle:',
      'Ark%20Test-1.2.1.zip" sparkle:'
    )
  ]) {
    assert.equal(run(invalid).status, 1)
    assert.equal(read(), 'previous feed')
  }
  write('fail', '')
  assert.equal(run(xml).status, 1)
  assert.equal(read(), 'previous feed')
})

test('a feed signature is refreshed only after the GitHub URLs are corrected', t => {
  const { read, write, run } = fixture(t)
  const signature = '<!-- sparkle-signatures:\nedSignature: fixture\n-->'
  write('appcast.xml', 'previous feed')
  write('sign_update', '#!/bin/sh\nexit 1\n')
  assert.equal(run(feed(false) + signature).status, 1)
  assert.equal(read(), 'previous feed')
  write('sign_update', '#!/bin/sh\nset -eu\ncp "$3" signing-input.xml\n')
  const result = run(feed(false) + signature)
  assert.equal(result.status, 0, result.stderr)
  assert.equal(read('signing-input.xml'), feed(true) + signature)
})

test('non-GitHub feeds retain the configured prefix and direct Sparkle output', t => {
  const { read, run } = fixture(t)
  const prefix = 'https://cdn.example.com/releases/'
  const result = run('unmodified output', prefix)
  assert.equal(result.status, 0, result.stderr)
  const args = JSON.parse(read('args.json'))
  assert.equal(args[3], prefix)
  assert.ok(!args.includes('-o'))
  assert.equal(read(), 'unmodified output')
})
