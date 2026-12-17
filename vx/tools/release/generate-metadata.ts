import { createProjectGraphAsync } from '@nx/devkit'
import { execFileSync, spawnSync } from 'node:child_process'
import { existsSync, statSync } from 'node:fs'
import path from 'node:path'
import { stripVTControlCharacters } from 'node:util'

const target = 'metadata:generate'

export const metadataFiles = (output: string, roots: string[]): string[] => {
  // vx-bot/NOTE: Each generator prints one JSON array alongside Nx's task logs.
  const prefixes = roots
    .map(root => path.resolve(root) + path.sep)
    .sort((a, b) => b.length - a.length)
  const pending = new Set(prefixes)
  const rootFor = (file: string) => {
    const resolved = path.resolve(file)
    return prefixes.find(prefix => resolved.startsWith(prefix))
  }
  const files: string[] = []
  for (const line of stripVTControlCharacters(output).split(/\r?\n/)) {
    if (!line.startsWith('["')) continue
    const paths: unknown = JSON.parse(line)
    if (
      !Array.isArray(paths) ||
      !paths.every(file => typeof file === 'string')
    ) {
      throw new Error(`Invalid ${target} file list`)
    }
    const root = rootFor(paths[0])
    if (
      !root ||
      !pending.has(root) ||
      !paths.every(
        file =>
          path.isAbsolute(file) &&
          rootFor(file) === root &&
          statSync(file).isFile()
      )
    ) {
      throw new Error(`Unexpected ${target} output: ${line}`)
    }
    pending.delete(root)
    files.push(...paths)
  }
  if (pending.size) {
    throw new Error(
      `Missing ${target} --json output for ${[...pending].join(', ')}`
    )
  }
  return files
}

export const generateReleaseMetadata = async (
  names: string[]
): Promise<void> => {
  const graph = await createProjectGraphAsync()
  const apps = names.filter(name => {
    const { root, targets } = graph.nodes[name].data
    if (!existsSync(path.join(root, 'vx.app.yaml'))) return false
    if (!targets?.[target])
      throw new Error(`Missing Nx target ${name}:${target}`)
    return true
  })
  if (!apps.length) return

  const targets = [target]
  if (apps.some(name => graph.nodes[name].data.targets?.['metadata:check'])) {
    targets.push('metadata:check')
  }
  const result = spawnSync(
    'pnpm',
    [
      'nx',
      'run-many',
      '-t',
      ...targets,
      '-p',
      ...apps,
      '--parallel=1',
      '--outputStyle=stream-without-prefixes',
      '--args=--json'
    ],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] }
  )
  if (result.error) throw result.error
  if (result.status !== 0) {
    throw new Error(`Nx ${target} failed\n${result.stdout}`)
  }
  const files = metadataFiles(
    result.stdout,
    apps.map(name => graph.nodes[name].data.root)
  )
  // vx-bot/NOTE: Only stage tracked generator outputs, never local files such as .env.
  const tracked = execFileSync(
    'git',
    ['--literal-pathspecs', 'ls-files', '-z', '--', ...files],
    { encoding: 'utf8' }
  )
    .split('\0')
    .filter(Boolean)
  if (tracked.length) {
    execFileSync(
      'git',
      ['--literal-pathspecs', 'add', '--update', '--', ...tracked],
      {
        stdio: 'inherit'
      }
    )
  }
}
