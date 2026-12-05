#!/usr/bin/env bash
set -euo pipefail

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ghostty"
CONFIG_FILE="$CONFIG_DIR/config.ghostty"
SHADERS_DIR="$CONFIG_DIR/shaders"
TEMPLATE="$SHADERS_DIR/neon_clock.glsl"
OUT_FILE="$SHADERS_DIR/neon_clock_live.glsl"

[[ -f "$TEMPLATE" ]] || exit 0

HOUR="$(date +%-H)"
MIN="$(date +%-M)"
TMP_FILE="$(mktemp "$SHADERS_DIR/.neon_clock_live.XXXXXX")"

sed \
  -e "s/^#define CLOCK_LIVE_HOUR.*/#define CLOCK_LIVE_HOUR   $HOUR/" \
  -e "s/^#define CLOCK_LIVE_MIN.*/#define CLOCK_LIVE_MIN    $MIN/" \
  "$TEMPLATE" > "$TMP_FILE"

mv -f "$TMP_FILE" "$OUT_FILE"

# Reload Ghostty only if it is running and currently configured to use neon_clock_live.glsl
if [[ -f "$CONFIG_FILE" ]] \
   && grep -qE '^[[:space:]]*custom-shader[[:space:]]*=.*neon_clock_live\.glsl' "$CONFIG_FILE" \
   && pgrep -x ghostty >/dev/null 2>&1; then
  pkill -USR2 -x ghostty || true
fi
