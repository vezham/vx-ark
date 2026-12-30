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

# git archive omits submodule contents. Export the revision recorded by the
# requested Ark commit, even when the current checkout uses a newer version.
shared=vendor/vx-apple-pkgs
if pin=$(git -C "$workspace" rev-parse --verify "$commit:$shared" 2>/dev/null); then
  if [[ ! -e "$workspace/$shared/.git" ]]; then
    git -C "$workspace" submodule update --init -- "$shared"
  fi
  if ! git -C "$workspace/$shared" cat-file -e "$pin^{commit}" 2>/dev/null; then
    git -C "$workspace/$shared" fetch --no-tags origin "$pin"
  fi
  mkdir -p "$destination/$shared"
  git -C "$workspace/$shared" archive "$pin" -- packages-apple | tar -x -C "$destination/$shared"
fi
