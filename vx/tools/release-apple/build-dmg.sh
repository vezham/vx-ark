#!/bin/bash
set -euo pipefail

project=${1:?usage: build-dmg.sh <app-directory> <built.app> <output.dmg>}
app=${2:?expected a built app bundle}
dmg=${3:?expected an output DMG path}
[[ -d "$app" && "$app" == *.app && "$dmg" == *.dmg ]] || {
  echo "Expected a built .app bundle and an output .dmg path" >&2
  exit 1
}

distribution="$project/Mac/Distribution"
if [[ -f "$distribution/dmg.py" ]]; then
  # vx-bot/NOTE: Older releases and custom layouts expect the short product name.
  product=$(basename "$app" .app)
  exec dmgbuild -s "$distribution/dmg.py" -D "app=$app" "$product" "$dmg"
fi

template=$(cd "$(dirname "$0")/dmg" && pwd)
background="$template/dmg-background.tiff"
if [[ -f "$distribution/dmg-background.tiff" ]]; then
  background="$distribution/dmg-background.tiff"
fi

config="$project/Config/Generated/macos.xcconfig"
name=$(sed -n 's/^VX_APP_NAME = //p' "$config")
[[ -n "$name" ]] || { echo "Missing VX_APP_NAME in $config" >&2; exit 1; }
exec dmgbuild -s "$template/dmg.py" -D "app=$app" -D "background=$background" -- "$name" "$dmg"
