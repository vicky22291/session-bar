#!/bin/sh
# Installs SessionBar for the current user:
#   1. the app, in ~/Applications, started at login by a LaunchAgent
#   2. the hook and status line scripts, in ~/.local/share/session-bar/bin
#   3. Claude Code's statusLine (only if none is set), which saves Claude's usage limits
#   4. Codex hooks in ~/.codex/hooks.json, which report each Codex session's state
#   5. Codex's status line: our MCP provider, the Custom status line feature, and the provider choice (only if none is set)
# Options: --no-claude  --no-codex  --no-login
# Every file it changes is backed up first, next to the original, as <file>.bak-session-bar-<time>.
set -eu
cd "$(dirname "$0")/.."

DO_CLAUDE=1 DO_CODEX=1 DO_LOGIN=1
for a in "$@"; do
  case "$a" in
    --no-claude) DO_CLAUDE=0 ;;
    --no-codex) DO_CODEX=0 ;;
    --no-login) DO_LOGIN=0 ;;
    *) echo "unknown option $a" >&2; exit 2 ;;
  esac
done

command -v jq >/dev/null || { echo "jq is needed (brew install jq)" >&2; exit 1; }

DATA="$HOME/.local/share/session-bar"
BIN="$DATA/bin"
STAMP=$(date +%Y%m%d-%H%M%S)
LABEL=dev.sessionbar.SessionBar
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
APP="$HOME/Applications/SessionBar.app"

backup() { [ -f "$1" ] && cp -p "$1" "$1.bak-session-bar-$STAMP" && echo "  backed up $1"; return 0; }

echo "== app"
scripts/build-app.sh
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x SessionBar 2>/dev/null || true
mkdir -p "$HOME/Applications"
rm -rf "$APP"
cp -R build/SessionBar.app "$APP"
echo "  installed $APP"

echo "== hook scripts"
mkdir -p "$BIN" "$DATA/state/codex"
install -m 755 hooks/claude-statusline.sh "$BIN/claude-statusline"
install -m 755 hooks/codex-statusline.sh "$BIN/codex-statusline"
install -m 644 hooks/statusline.jq "$BIN/statusline.jq"
install -m 755 hooks/codex-hook.sh "$BIN/codex-hook"
echo "  installed $BIN/claude-statusline, $BIN/codex-statusline, $BIN/statusline.jq, $BIN/codex-hook"

if [ "$DO_CLAUDE" = 1 ]; then
  echo "== Claude Code status line"
  SETTINGS="$HOME/.claude/settings.json"
  mkdir -p "$HOME/.claude"
  [ -f "$SETTINGS" ] || echo '{}' >"$SETTINGS"
  current=$(jq -r '.statusLine.command // empty' "$SETTINGS")
  if [ "$current" = "$BIN/claude-statusline" ]; then
    echo "  already set"
  elif [ -n "$current" ]; then
    echo "  you already have a statusLine ($current): left alone."
    echo "  To feed SessionBar, have it also run: $BIN/claude-statusline >/dev/null  (same stdin)"
  else
    backup "$SETTINGS"
    tmp=$(mktemp)
    jq --arg cmd "$BIN/claude-statusline" '.statusLine = {type: "command", command: $cmd}' "$SETTINGS" >"$tmp" && mv "$tmp" "$SETTINGS"
    echo "  set statusLine in $SETTINGS"
  fi
fi

if [ "$DO_CODEX" = 1 ]; then
  echo "== Codex hooks"
  HOOKS="$HOME/.codex/hooks.json"
  mkdir -p "$HOME/.codex"
  current='{"hooks":{}}'
  [ -f "$HOOKS" ] && current=$(cat "$HOOKS")
  tmp=$(mktemp)
  # Add one handler per event, keeping whatever else is there; re-running replaces ours instead of duplicating it.
  printf '%s' "$current" | jq --arg cmd "$BIN/codex-hook" '
    def ours($async; $timeout):
      {hooks: [{type: "command", command: $cmd} + (if $async then {async: true} else {} end)
                                                + (if $timeout then {timeout: $timeout} else {} end)]};
    def put($event; $group):
      .hooks[$event] = ([(.hooks[$event] // [])[] | select(all(.hooks[]?; .command != $cmd))] + [$group]);
    .hooks = (.hooks // {})
    | put("SessionStart"; ours(true; null))
    | put("UserPromptSubmit"; ours(true; null))
    | put("PreToolUse"; ours(true; null))
    | put("PermissionRequest"; ours(true; null))
    | put("PostToolUse"; ours(true; null))
    | put("Stop"; ours(true; null))
    | put("Interrupt"; ours(false; 3))
    | put("SessionEnd"; ours(false; 1))
  ' >"$tmp"
  # An update that changes nothing leaves the file, and Codex's trust in it, alone.
  if [ -f "$HOOKS" ] && [ "$(jq -S . "$HOOKS")" = "$(jq -S . "$tmp")" ]; then
    rm -f "$tmp"
    echo "  already set"
  else
    backup "$HOOKS"
    mv "$tmp" "$HOOKS"
    echo "  wrote $HOOKS"
    echo "  Codex runs a new hook only after you trust it: in a codex session, type /hooks and trust them."
  fi
fi

if [ "$DO_CODEX" = 1 ]; then
  echo "== Codex status line"
  CONFIG="$HOME/.codex/config.toml"
  if ! command -v codex >/dev/null; then
    echo "  codex not found: skipped"
  else
    backed_up=0
    backup_once() { [ "$backed_up" = 1 ] || { backup "$CONFIG"; backed_up=1; }; }
    # 1. Our stdio MCP server, which draws the line.
    server=$(codex mcp get session-bar --json 2>/dev/null | jq -r '.transport.command // empty' || true)
    if [ "$server" = "$BIN/codex-statusline" ]; then
      echo "  MCP server session-bar already added"
    elif [ -n "$server" ]; then
      echo "  an MCP server named session-bar already runs $server: left alone"
    else
      backup_once
      codex mcp add session-bar -- "$BIN/codex-statusline" >/dev/null
      echo "  added MCP server session-bar"
    fi
    # 2. The experimental feature that lets an MCP server draw the footer (/experimental → Custom status line).
    if [ "$(codex features list 2>/dev/null | awk '$1 == "tui_extensions_statusline" { print $3 }')" = true ]; then
      echo "  Custom status line already enabled"
    else
      backup_once
      codex features enable tui_extensions_statusline >/dev/null
      echo "  enabled Custom status line"
    fi
    # 3. The provider choice, as /statusline saves it. A choice already made is never overwritten.
    if grep -q 'status_line_provider' "$CONFIG" 2>/dev/null; then
      if grep -A2 '^\[tui\.status_line_provider\]' "$CONFIG" | grep -q '^server = "session-bar"'; then
        echo "  status line provider already set"
      else
        echo "  you already chose a status line provider: left alone. To use ours: /statusline, then pick SessionBar."
      fi
    else
      backup_once
      printf '\n[tui.status_line_provider]\nserver = "session-bar"\ntool = "statusline"\n' >>"$CONFIG"
      echo "  set the status line provider in $CONFIG"
    fi
    echo "  Open Codex sessions show it after a restart. If not: /statusline, Choose a status line provider, SessionBar."
  fi
fi

if [ "$DO_LOGIN" = 1 ]; then
  echo "== start at login"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat >"$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/SessionBar</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
  echo "  started; it will start again at login ($AGENT)"
else
  open "$APP"
fi

echo "done. The first click on a session asks to let SessionBar control iTerm2."
