#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
version=$(awk '$1 == "MARKETING_VERSION" {print $3; exit}' Config/Generated/macos.xcconfig)
notes=$(awk '$1 == "##" {print $2; exit}' ../../apps-docs/docs/content/docs/ark/whats-new.md)
if [[ -z "$version" || "$notes" != "$version" ]]; then
  echo "Ark version $version requires a matching first release heading in whats-new.md (found $notes)." >&2
  exit 1
fi
