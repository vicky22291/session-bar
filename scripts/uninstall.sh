#!/bin/sh
# Removes what install.sh added: the app, its LaunchAgent, our statusLine and our Codex hooks.
# Leaves ~/.local/share/session-bar (config, state) unless you pass --purge.
set -eu

DATA="$HOME/.local/share/session-bar"
BIN="$DATA/bin"
LABEL=dev.sessionbar.SessionBar
STAMP=$(date +%Y%m%d-%H%M%S)

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x SessionBar 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/SessionBar.app"
echo "removed the app and its LaunchAgent"

SETTINGS="$HOME/.claude/settings.json"
if [ -f "$SETTINGS" ] && [ "$(jq -r '.statusLine.command // empty' "$SETTINGS")" = "$BIN/claude-statusline" ]; then
  cp -p "$SETTINGS" "$SETTINGS.bak-session-bar-$STAMP"
  tmp=$(mktemp)
  jq 'del(.statusLine)' "$SETTINGS" >"$tmp" && mv "$tmp" "$SETTINGS"
  echo "removed our statusLine from $SETTINGS"
fi

HOOKS="$HOME/.codex/hooks.json"
if [ -f "$HOOKS" ]; then
  cp -p "$HOOKS" "$HOOKS.bak-session-bar-$STAMP"
  tmp=$(mktemp)
  jq --arg cmd "$BIN/codex-hook" '
    .hooks |= with_entries(.value |= map(select(all(.hooks[]?; .command != $cmd))) | select(.value | length > 0))
  ' "$HOOKS" >"$tmp" && mv "$tmp" "$HOOKS"
  echo "removed our hooks from $HOOKS"
fi

if [ "${1:-}" = "--purge" ]; then
  rm -rf "$DATA"
  echo "removed $DATA"
fi
