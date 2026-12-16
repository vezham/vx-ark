#!/bin/zsh
# The shared release tool verifies locally unless --draft is explicit.
set -euo pipefail
deployer="${VX_DEPLOYER_DIR:-$HOME/Downloads/repo-vx-26/deployer/vx-deployer}"
tool="$deployer/.github/actions/apps-desktop/release-mac/bin/main.sh"
[[ -f "$tool" ]] || { echo "Set VX_DEPLOYER_DIR to your vx-deployer checkout." >&2; exit 1; }
export APPLE_RELEASES_DIR="${ARK_RELEASES_DIR:-$HOME/Developer/Ark/releases/mac}"
cd "${0:A:h}/../../.."
exec bash "$tool" local apps/ark "$@"
