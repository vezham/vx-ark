#!/usr/bin/env bash
# Export the app and its local Swift packages from the same Git ref.
set -euo pipefail

commit=${1:?usage: export-source.sh <commit> <destination>}
destination=${2:?usage: export-source.sh <commit> <destination>}
workspace=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
paths=(apps/ark)
notes=apps-docs/docs/content/docs/ark/whats-new.md
if git -C "$workspace" cat-file -e "$commit:$notes" 2>/dev/null; then
  paths+=("$notes")
fi
# Only include packages that existed in the requested release.
for package in packages-apple/{browser-kit,vx-share,vx-ui,vx-video-player,vx-membership,vx-about,vx-brand,vx-updates,vx-benchmark}; do
  if git -C "$workspace" cat-file -e "$commit:$package/Package.swift" 2>/dev/null; then
    paths+=("$package")
  fi
done

mkdir -p "$destination"
git -C "$workspace" archive "$commit" -- "${paths[@]}" | tar -x -C "$destination"
bash "$workspace/apps/ark/tools/export-legacy-packages.sh" "$workspace" "$commit" "$destination"
