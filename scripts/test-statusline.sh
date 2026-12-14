#!/bin/sh
# Checks the Claude and Codex status lines: the same session draws the same two lines in both,
# Claude's rate limits are saved, and the Codex MCP server answers the protocol. Run by `make test`.
set -eu
cd "$(dirname "$0")/.."
export TZ=UTC
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SESSION_BAR_STATE="$tmp/state"
fail=0
check() { # name, expected, actual
  if [ "$2" = "$3" ]; then echo "ok   $1"; else printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fail=1; fi
}
plain() { sed 's/\x1b\[[0-9;]*m//g'; }

expected='Fix the parser · /home/user/projects/demo
Model X (high effort) │ Context 30% (123k/400k) │ Usage 5h 41% (resets Thu 00:00) · week 12% (resets Wed 00:00)'

claude='{"session_name":"Fix the parser","workspace":{"current_dir":"/home/user/projects/demo"},
  "model":{"display_name":"Model X"},"effort":{"level":"high"},
  "context_window":{"context_window_size":400000,"used_percentage":30.8,
    "current_usage":{"input_tokens":6,"cache_creation_input_tokens":3450,"cache_read_input_tokens":120000}},
  "rate_limits":{"five_hour":{"used_percentage":41.2,"resets_at":1767225600},"seven_day":{"used_percentage":12,"resets_at":1767744000}}}'

codex='{"account":{"rate_limits":[{"limit_id":"codex","limit_name":null,
    "primary_limit":{"used_percent":41.2,"window_minutes":300,"resets_at":1767225600},
    "secondary_limit":{"used_percent":12,"window_minutes":10080,"resets_at":1767744000}}]},
  "thread":{"id":"t1","name":"Fix the parser","agent":{"state":"working"},
    "model":{"display_name":"Model X","provider":"p","reasoning_level":"high"},
    "workspace":{"cwd":"/home/user/projects/demo"},
    "usage":{"context":{"context_window_size":400000,"used_tokens":123456,"used_percentage":30.8}}}}'

# Claude Code
check "claude: two lines" "$expected" "$(printf '%s' "$claude" | hooks/claude-statusline.sh | plain)"
check "claude: saves rate limits" "41.2" "$(jq -r '.rate_limits.five_hour.used_percentage' "$SESSION_BAR_STATE/claude-usage.json")"
check "claude: fields it lacks are left out" "/tmp/x
Model X" "$(printf '%s' '{"cwd":"/tmp/x","model":{"display_name":"Model X"},"context_window":{"context_window_size":1000}}' | hooks/claude-statusline.sh | plain)"

# Codex: one MCP session over stdio
replies=$(
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    jq -nc --argjson s "$codex" '{jsonrpc:"2.0",id:3,method:"resources/read",
      params:{uri:"ui://session-bar/statusline",_meta:{"com.openai/codex-statusline-state":$s}}}'
    echo '{"jsonrpc":"2.0","id":4,"method":"nope"}'
    echo 'not json'
    echo '{"jsonrpc":"2.0","id":5,"method":"ping"}'
  } | hooks/codex-statusline.sh
)
reply() { printf '%s\n' "$replies" | jq -c "select(.id == $1)"; }
check "codex: one reply per request and per bad line, none to a notification" "6" "$(printf '%s\n' "$replies" | grep -c .)"
check "codex: advertises the statusline entrypoint" "ui://session-bar/statusline" \
  "$(reply 2 | jq -r '.result.tools[0]._meta["openai/ui"].entrypoints[] | select(.type == "statusline") | .resourceUri')"
check "codex: draws the same two lines" "$expected" "$(reply 3 | jq -r '.result.contents[0].text | fromjson
  | def leaves: if type == "string" then . elif type == "object" then (.children // [] | map(leaves) | join("")) else "" end;
    .children[] | leaves')"
check "codex: path inherits terminal foreground" '["/home/user/projects/demo"]' \
  "$(reply 3 | jq -c '.result.contents[0].text | fromjson | .children[0].children[-1].children')"
check "codex: unknown method" "-32601" "$(reply 4 | jq -r '.error.code')"
check "codex: parse error" "-32700" "$(printf '%s\n' "$replies" | jq -r 'select(.id == null) | .error.code')"
check "codex: ping" "{}" "$(reply 5 | jq -c '.result')"

exit $fail
