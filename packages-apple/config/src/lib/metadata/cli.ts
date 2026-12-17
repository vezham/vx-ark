#!/usr/bin/env node
import { writeGeneratedFiles } from '../generated-file'
import { getNavigationFiles } from '../navigation'
import { getProjectConfigFiles } from '../project-config'

const [, , command = 'generate', projectRoot = process.cwd(), output] =
  process.argv

if (command !== 'generate') {
  throw new Error(
    `Unknown Apple metadata command "${command}". Use "generate".`
  )
}

const files = writeGeneratedFiles([
  ...getProjectConfigFiles(projectRoot),
  ...getNavigationFiles(projectRoot)
])
console.log(
  output === '--json'
    ? JSON.stringify(files)
    : `Generated ${files.length} Apple metadata files for ${projectRoot}`
)
