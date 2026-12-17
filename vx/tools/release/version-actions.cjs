const { join } = require('node:path')

const { parseDocument } = require('yaml')
const jsRelease = require('@nx/js/src/release/version-actions')

const JsVersionActions = jsRelease.default ?? jsRelease

const readAppDocument = (tree, path) => {
  const document = parseDocument(tree.read(path, 'utf-8'))
  if (document.errors.length) throw document.errors[0]
  return document
}

class VxVersionActions extends JsVersionActions {
  async readCurrentVersionFromSourceManifest(tree) {
    const { root } = this.projectGraphNode.data
    if (tree.exists(join(root, 'package.json'))) {
      return super.readCurrentVersionFromSourceManifest(tree)
    }

    const manifestPath = join(root, 'vx.app.yaml')
    if (tree.exists(manifestPath)) {
      const document = readAppDocument(tree, manifestPath)
      return {
        manifestPath,
        currentVersion: document.getIn(['core', 'version'])
      }
    }

    // vx-bot/NOTE: Nx can start the first fixed release with a Swift-only library.
    if (
      this.releaseGroup.projectsRelationship === 'fixed' &&
      this.releaseGroup.projects.includes('@vx') &&
      tree.exists('vx/package.json')
    ) {
      return {
        manifestPath: 'vx/package.json',
        currentVersion: JSON.parse(tree.read('vx/package.json', 'utf-8'))
          .version
      }
    }
    return null
  }

  async readCurrentVersionOfDependency(tree, graph, dependencyName) {
    // vx-bot/NOTE: Native Nx dependencies have no npm version range to update.
    if (!tree.exists(join(this.projectGraphNode.data.root, 'package.json'))) {
      return { currentVersion: null, dependencyCollection: null }
    }
    return super.readCurrentVersionOfDependency(tree, graph, dependencyName)
  }

  async updateProjectVersion(tree, newVersion) {
    const logMessages = await super.updateProjectVersion(tree, newVersion)
    const vxConfigPath = join(this.projectGraphNode.data.root, 'vx.app.yaml')

    if (!tree.exists(vxConfigPath)) {
      return logMessages
    }

    const document = readAppDocument(tree, vxConfigPath)
    document.setIn(['core', 'version'], newVersion)
    tree.write(vxConfigPath, document.toString())

    return [
      ...logMessages,
      `✍️  New version ${newVersion} written to Vx app config: ${vxConfigPath}`
    ]
  }
}

module.exports = VxVersionActions
module.exports.afterAllProjectsVersioned = jsRelease.afterAllProjectsVersioned
