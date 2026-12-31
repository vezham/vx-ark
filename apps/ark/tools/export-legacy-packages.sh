#!/usr/bin/env bash
# Historical Ark projects used local paths into a gitlink. git archive and
# sparse benchmark checkouts omit its contents. Only populate disposable trees.
set -euo pipefail
repo=${1:?source repository}
ref=${2:?source ref}
dest=${3:?export or benchmark directory}
shared=vendor/vx-apple-pkgs
spec="$dest/apps/ark/project.yml"
[[ -f "$spec" ]] || { echo "Missing $spec" >&2; exit 1; }
grep -Fq "../../$shared/packages-apple/" "$spec" || exit 0

pin=$(git -C "$repo" ls-tree "$ref" -- "$shared" | awk '$1 == "160000" && $2 == "commit" {print $3}')
[[ -n "$pin" ]] || { echo "Missing Apple package revision for $ref" >&2; exit 1; }
objects=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)/modules/$shared
if ! git --git-dir="$objects" cat-file -e "$pin^{commit}" 2>/dev/null; then
  scratch=$(mktemp -d "${TMPDIR:-/tmp}/ark-packages.XXXXXXXX")
  trap 'rm -rf "$scratch"' EXIT
  objects="$scratch/packages.git"
  git init --quiet --bare "$objects"
  git --git-dir="$objects" fetch --quiet --no-tags --depth=1 https://github.com/vezham/vx-apple-pkgs.git "$pin"
fi

mkdir -p "$dest/$shared"
git --git-dir="$objects" archive "$pin" -- packages-apple | tar -x -C "$dest/$shared"
