#!/bin/zsh
# Sign only with the company's Developer ID, even on a Mac with multiple teams.
set -euo pipefail
dmg="${1:?usage: mac-sign-dmg.sh <Ark.dmg> | --check}"
identity='Developer ID Application: Vezham Technologies Private Limited (P9W66784XL)'
fingerprint=$(security find-identity -v -p codesigning |
  awk -F '"' -v expected="$identity" '$2 == expected {split($1, fields, " "); print fields[2]; exit}')
if [[ -z "$fingerprint" ]]; then
  echo "Missing local certificate and private key for $identity" >&2
  exit 1
fi
[[ "$dmg" == --check ]] && exit 0
[[ -f "$dmg" && "$dmg" == *.dmg ]] || { echo "Expected an existing DMG" >&2; exit 1; }
codesign --timestamp --identifier app.vezham.ark.dmg --sign "$fingerprint" "$dmg"
codesign --verify --strict --verbose=2 "$dmg"
codesign -dvv "$dmg" 2>&1 | grep -Fx "Authority=$identity"
xcrun notarytool submit "$dmg" --keychain-profile "${ARK_NOTARY_PROFILE:-ArkReview}" \
  --wait --timeout 25m --output-format json | jq -e '., (.status == "Accepted")'
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
codesign --verify --strict "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
