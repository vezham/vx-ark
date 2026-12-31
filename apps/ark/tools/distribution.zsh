# Exported release hooks inherit the verified directory from the packaging command.
if [[ -z "${VX_DISTRIBUTION_TOOLS:-}" ]]; then
  VX_DISTRIBUTION_TOOLS=$(python3 -I -B "${0:A:h}/apple_tools.py" distribution) || return 1
  export VX_DISTRIBUTION_TOOLS
fi
[[ -f "$VX_DISTRIBUTION_TOOLS/common.zsh" && -f "$VX_DISTRIBUTION_TOOLS/check-mac.sh" ]] || {
  echo "Expected a verified vx-apple-pkgs distribution tools directory." >&2
  return 1
}
