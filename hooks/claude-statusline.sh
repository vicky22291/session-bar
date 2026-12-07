#!/bin/sh
# Claude Code status line for session-bar.
# Prints "model · folder · 5h N% · 7d N%" and saves the rate limits Claude Code passes in,
# because the status line is the only documented place they appear.
# Docs: https://code.claude.com/docs/en/statusline (fields rate_limits.five_hour / seven_day)

input=$(cat)
dir="${SESSION_BAR_STATE:-$HOME/.local/share/session-bar/state}"

limits=$(printf '%s' "$input" | jq -c '.rate_limits // empty' 2>/dev/null)
if [ -n "$limits" ] && [ "$limits" != "{}" ]; then
  mkdir -p "$dir"
  tmp="$dir/.claude-usage.$$"
  printf '{"at":%s,"rate_limits":%s}\n' "$(date +%s)" "$limits" >"$tmp" && mv -f "$tmp" "$dir/claude-usage.json"
fi

printf '%s' "$input" | jq -r '
  def pct(w): if w and w.used_percentage != null then "\(w.used_percentage | floor)%" else "–" end;
  [ (.model.display_name // .model.id // "Claude"),
    ((.workspace.current_dir // .cwd // "") | split("/") | last),
    (if .rate_limits then "5h \(pct(.rate_limits.five_hour)) · 7d \(pct(.rate_limits.seven_day))" else empty end)
  ] | map(select(. != "")) | join(" · ")' 2>/dev/null
