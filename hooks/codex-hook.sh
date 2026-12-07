#!/bin/sh
# Codex lifecycle hook for session-bar: records each Codex session's state
# (working / waiting on you / idle) in state/codex/<session_id>.json for the menu bar app.
# Docs: https://learn.chatgpt.com/docs/hooks

input=$(cat)
state_dir="${SESSION_BAR_STATE:-$HOME/.local/share/session-bar/state}"
dir="$state_dir/codex"

# Debugging: while state/codex-hook.debug exists, log each call's event and field names (never their values).
if [ -e "$state_dir/codex-hook.debug" ]; then
  printf '%s %s\n' "$(date +%H:%M:%S)" "$(printf '%s' "$input" | jq -c '[.hook_event_name, (keys - ["hook_event_name"])]' 2>&1)" \
    >>"$state_dir/codex-hook.log"
fi

sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
event=$(printf '%s' "$input" | jq -r '.hook_event_name // empty' 2>/dev/null)
case "$sid" in "" | */* | .*) exit 0 ;; esac

case "$event" in
  SessionStart | Stop | Interrupt) state=idle ;;
  UserPromptSubmit | PreToolUse | PostToolUse) state=busy ;;
  PermissionRequest) state=waiting ;;
  SessionEnd) rm -f "$dir/$sid.json"; exit 0 ;;
  *) exit 0 ;;
esac

# The Codex process that ran this hook: the nearest ancestor whose program is codex.
pid=$PPID
while [ "${pid:-0}" -gt 1 ]; do
  case "$(ps -o comm= -p "$pid" 2>/dev/null)" in */codex | codex) break ;; esac
  pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
done
[ "${pid:-0}" -gt 1 ] || pid=null

mkdir -p "$dir"
tmp="$dir/.$sid.$$"
printf '%s' "$input" | jq -c --arg state "$state" --argjson pid "$pid" --argjson at "$(date +%s)" \
  '{session_id, cwd, transcript_path, event: .hook_event_name, state: $state, pid: $pid, at: $at}' >"$tmp" \
  && mv -f "$tmp" "$dir/$sid.json"
rm -f "$tmp"
exit 0
