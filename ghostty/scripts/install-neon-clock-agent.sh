#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This LaunchAgent installer is for macOS only." >&2
  exit 1
fi

LABEL="com.local.ghostty-neon-clock"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS_DIR/$LABEL.plist"
DOMAIN="gui/$(id -u)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "${1:-}" == "--uninstall" ]]; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  rm -f "$PLIST_PATH" /tmp/ghostty-neon-clock.err
  echo "Uninstalled LaunchAgent: $LABEL"
  exit 0
fi

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  cat <<EOF
Usage: $(basename "$0") [--uninstall]

Installs and enables the macOS LaunchAgent ($LABEL) that runs
sync-neon-clock.sh every minute to keep Ghostty's neon_clock_*_live.glsl
synced to the current local time.
EOF
  exit 0
fi

SYNC_SCRIPT="${XDG_CONFIG_HOME:-$HOME/.config}/ghostty/scripts/sync-neon-clock.sh"
if [[ ! -f "$SYNC_SCRIPT" ]]; then
  SYNC_SCRIPT="$SCRIPT_DIR/sync-neon-clock.sh"
fi

if [[ ! -f "$SYNC_SCRIPT" ]]; then
  echo "Error: sync-neon-clock.sh not found at $SYNC_SCRIPT" >&2
  exit 1
fi

chmod +x "$SYNC_SCRIPT"
mkdir -p "$LAUNCH_AGENTS_DIR"

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$SYNC_SCRIPT</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>StartCalendarInterval</key>
  <dict>
    <key>Second</key>
    <integer>0</integer>
  </dict>
  <key>StandardErrorPath</key>
  <string>/tmp/ghostty-neon-clock.err</string>
</dict>
</plist>
EOF

# Generate neon_clock_*_live.glsl immediately so Ghostty can load them right away
"$SYNC_SCRIPT"

# Register (or reload) the LaunchAgent idempotently
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST_PATH"
launchctl enable "$DOMAIN/$LABEL"

echo "Installed and started LaunchAgent: $LABEL"
echo "  plist : $PLIST_PATH"
echo "  script: $SYNC_SCRIPT"
