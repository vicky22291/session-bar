#!/bin/sh
# Claude Code status line for session-bar. Prints two lines, laid out by statusline.jq (shared with the Codex one):
#   session name · full path
#   model (effort) │ Context N% (used/size) │ Usage 5h N% · week N%
# It also saves the rate limits Claude Code passes in, because the status line is the only documented place they appear.
# Docs: https://code.claude.com/docs/en/statusline (fields rate_limits.five_hour / seven_day)

input=$(cat)
dir="${SESSION_BAR_STATE:-$HOME/.local/share/session-bar/state}"

limits=$(printf '%s' "$input" | jq -c '.rate_limits // empty' 2>/dev/null)
if [ -n "$limits" ] && [ "$limits" != "{}" ]; then
  mkdir -p "$dir"
  tmp="$dir/.claude-usage.$$"
  printf '{"at":%s,"rate_limits":%s}\n' "$(date +%s)" "$limits" >"$tmp" && mv -f "$tmp" "$dir/claude-usage.json"
fi

printf '%s' "$input" | jq -r -L "$(dirname "$0")" 'include "statusline"; claude_view | layout | ansi' 2>/dev/null
