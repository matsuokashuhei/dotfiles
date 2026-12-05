#!/usr/bin/env bash
set -euo pipefail

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ghostty"
CONFIG_FILE="$CONFIG_DIR/config.ghostty"
SHADERS_DIR="$CONFIG_DIR/shaders"

HOUR="$(date +%-H)"
MIN="$(date +%-M)"

updated=0
for variant in neon_clock_hq neon_clock_lq; do
  TEMPLATE="$SHADERS_DIR/${variant}.glsl"
  OUT_FILE="$SHADERS_DIR/${variant}_live.glsl"
  [[ -f "$TEMPLATE" ]] || continue

  TMP_FILE="$(mktemp "$SHADERS_DIR/.${variant}_live.XXXXXX")"
  sed \
    -e "s/^#define CLOCK_LIVE_HOUR.*/#define CLOCK_LIVE_HOUR   $HOUR/" \
    -e "s/^#define CLOCK_LIVE_MIN.*/#define CLOCK_LIVE_MIN    $MIN/" \
    "$TEMPLATE" > "$TMP_FILE"

  mv -f "$TMP_FILE" "$OUT_FILE"
  updated=1
done

[[ "$updated" -eq 1 ]] || exit 0

# Reload Ghostty only if it is running and currently configured to use a neon_clock*_live.glsl shader
if [[ -f "$CONFIG_FILE" ]] \
   && grep -qE '^[[:space:]]*custom-shader[[:space:]]*=.*neon_clock(_(hq|lq))?_live\.glsl' "$CONFIG_FILE" \
   && pgrep -x ghostty >/dev/null 2>&1; then
  pkill -USR2 -x ghostty || true
fi
