import { createTreeWithEmptyWorkspace } from '@nx/devkit/testing'
import assert from 'node:assert/strict'
import path from 'node:path'
import { test } from 'node:test'
import { parse } from 'yaml'

import { metadataFiles } from './generate-metadata'
import VersionActions from './version-actions.cjs'

const actionsFor = (root: string) =>
  new VersionActions(
    { projectsRelationship: 'fixed', projects: ['@vx', 'app'] },
    { name: 'app', data: { root } },
    { manifestRootsToUpdate: [] }
  )

for (const hasPackage of [true, false]) {
  test(`versions app YAML ${hasPackage ? 'with' : 'without'} a package manifest`, async () => {
    const tree = createTreeWithEmptyWorkspace()
    tree.write('app/vx.app.yaml', 'core:\n  version: 1.2.3\n')
    if (hasPackage) tree.write('app/package.json', '{"version":"1.2.3"}')
    const actions = actionsFor('app')
    await actions.init(tree)
    const current = await actions.readCurrentVersionFromSourceManifest(tree)
    assert.equal(current.currentVersion, '1.2.3')
    await actions.updateProjectVersion(tree, '1.2.4')
    const yaml = tree.read('app/vx.app.yaml', 'utf-8')
    assert.ok(yaml)
    assert.equal(parse(yaml).core.version, '1.2.4')
    assert.equal(tree.exists('app/package.json'), hasPackage)
    if (hasPackage) {
      const manifest = tree.read('app/package.json', 'utf-8')
      assert.ok(manifest)
      assert.equal(JSON.parse(manifest).version, '1.2.4')
    }
  })
}

test('a native library can come first in the fixed release group', async () => {
  const tree = createTreeWithEmptyWorkspace()
  tree.write('vx/package.json', '{"version":"27.0.0"}')
  const actions = actionsFor('swift-library')
  await actions.init(tree)
  assert.deepEqual(await actions.readCurrentVersionFromSourceManifest(tree), {
    manifestPath: 'vx/package.json',
    currentVersion: '27.0.0'
  })
  assert.deepEqual(
    await actions.readCurrentVersionOfDependency(tree, {}, 'app'),
    {
      currentVersion: null,
      dependencyCollection: null
    }
  )
})

test('collects one file list per requested app and rejects unrelated output', () => {
  const one = path.resolve('vx/package.json')
  const two = path.resolve('vx/tools/release/generate-metadata.ts')
  const roots = [path.dirname(one), path.dirname(two)]
  const output = [
    '> nx run',
    JSON.stringify([two]),
    '',
    JSON.stringify([one]),
    'NX   Done'
  ].join('\r\n')
  assert.deepEqual(metadataFiles(output, roots), [two, one])
  assert.throws(
    () =>
      metadataFiles(
        [JSON.stringify([two]), JSON.stringify([two])].join('\n'),
        roots
      ),
    /Unexpected/
  )
  assert.throws(() => metadataFiles('', roots), /Missing/)
  assert.throws(() => metadataFiles(output, [roots[1]]), /Unexpected/)
  assert.throws(
    () => metadataFiles(JSON.stringify([one, null]), roots),
    /Invalid/
  )
  assert.throws(
    () => metadataFiles(JSON.stringify([path.resolve('package.json')]), roots),
    /Unexpected/
  )
})
