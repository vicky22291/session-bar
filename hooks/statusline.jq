# The status line layout, shared by Claude Code (claude-statusline, ANSI text) and Codex (codex-statusline, a UI tree).
#
#   session name · /full/path/of/the/working/folder
#   model (effort) │ Context N% (used/size) │ Usage 5h N% (resets Mon 17:30) · week N% (resets Sun 11:30)
#
# Each agent's input becomes one view, the view becomes lines of styled spans, and the spans are drawn for that agent.
# A field the agent doesn't send is left out.

# --- views: what each agent sends, as one shape ----------------------------------------------------------------------
# {name, path, model, effort, context: {pct, used, size}, limits: [{minutes, pct, resets_at}]}

# Claude Code's status line input (https://code.claude.com/docs/en/statusline).
def claude_view:
  (.context_window // {}) as $cw
  | ($cw.current_usage // {}) as $u
  | { name: .session_name,
      path: (.workspace.current_dir // .cwd),
      model: (.model.display_name // .model.id),
      effort: .effort.level,
      context: { pct: $cw.used_percentage,
                 used: (($u.input_tokens // 0) + ($u.cache_creation_input_tokens // 0) + ($u.cache_read_input_tokens // 0)),
                 size: $cw.context_window_size },
      limits: [ (.rate_limits.five_hour | select(. != null) | {minutes: 300, pct: .used_percentage, resets_at}),
                (.rate_limits.seven_day | select(. != null) | {minutes: 10080, pct: .used_percentage, resets_at}) ] };

# Codex's statusline snapshot, params._meta["com.openai/codex-statusline-state"] of a resources/read.
def codex_view:
  .thread as $t
  | (.account.rate_limits // []) as $rl
  | (($rl | map(select(.limit_id == "codex")) | .[0]) // $rl[0]) as $snap
  | { name: $t.name,
      path: $t.workspace.cwd,
      model: ($t.model.display_name // $t.model.id),
      effort: $t.model.reasoning_level,
      context: { pct: $t.usage.context.used_percentage,
                 used: $t.usage.context.used_tokens,
                 size: $t.usage.context.context_window_size },
      limits: [ ($snap.primary_limit | select(. != null) | {minutes: (.window_minutes // 300), pct: .used_percent, resets_at}),
                ($snap.secondary_limit | select(. != null) | {minutes: (.window_minutes // 10080), pct: .used_percent, resets_at}) ] };

# --- layout: a view as lines of fields, each field a list of spans {t: text, s: style} -------------------------------

def tokens:
  if . >= 1000000 then "\((. / 100000 | floor) / 10)M"
  elif . >= 1000 then "\(. / 1000 | floor)k"
  else "\(floor)" end;

def percent_span: {t: "\(floor)%", s: (if . >= 80 then "bad" elif . >= 50 then "warn" else "good" end)};

# A window is named by its length, not its slot: a plan may have only the weekly one, in the first slot.
def window_name:
  if . >= 10020 then "week"
  elif . >= 60 and . % 60 == 0 then "\(. / 60 | floor)h"
  else "\(.)m" end;

def limit_spans:
  [{t: "\(.minutes | window_name) "}, (.pct | percent_span)]
  + (if .resets_at then [{t: " (resets \(.resets_at | localtime | strftime("%a %H:%M")))", s: "dim"}] else [] end);

def joined($sep): reduce .[] as $x ([]; if length == 0 then $x else . + [$sep] + $x end);

def layout:
  . as $v
  | ($v.context.size // 0) as $size
  | ($v.context.used // 0) as $used
  | ($v.context.pct // (if $size > 0 and $used > 0 then $used * 100 / $size else null end)) as $pct
  | [ $v.limits[] | select(.pct != null) ] as $limits
  | [ { sep: " · ",
        fields: [ (if ($v.name // "") != "" then [{t: $v.name, s: "name"}] else empty end),
                  [{t: ($v.path // "?"), s: "path"}] ] },
      { sep: " │ ",
        fields: [ [{t: ($v.model // "?"), s: "model"}]
                    + (if ($v.effort // "") != "" then [{t: " ("}, {t: $v.effort, s: "effort"}, {t: " effort)"}] else [] end),
                  (if $pct != null then
                     [{t: "Context "}, ($pct | percent_span)]
                     + (if $size > 0 then [{t: " (\($used | tokens)/\($size | tokens))", s: "dim"}] else [] end)
                   else empty end),
                  (if ($limits | length) > 0 then
                     [{t: "Usage "}] + ([$limits[] | limit_spans] | joined({t: " · ", s: "dim"}))
                   else empty end) ] } ];

# --- drawing ---------------------------------------------------------------------------------------------------------

# Claude Code: one line of ANSI-coloured text per layout line.
def ansi_span:
  ({name: "1", path: "36", effort: "35", dim: "2", good: "32", warn: "33", bad: "31"}[.s // ""]) as $code
  | if $code then "\u001b[\($code)m\(.t)\u001b[0m" else .t end;

def ansi:
  .[] | . as $line
  | [ .fields[] | map(ansi_span) | join("") ] | join({t: $line.sep, s: "dim"} | ansi_span);

# Codex: a UI tree (rows in a column) in the theme's status colours.
def ui_span:
  # Let paths inherit the terminal foreground so they stay readable on light and dark backgrounds.
  ({name: "status-thread", model: "status-model", effort: "magenta",
    dim: "status-metadata", good: "green", warn: "yellow", bad: "red"}[.s // ""]) as $color
  | if $color == null then .t
    else {type: "text", props: ({color: $color} + (if .s == "name" then {weight: "bold"} else {} end)), children: [.t]} end;

def ui_tree:
  { type: "col", props: {gap: 0},
    children: [ .[] | . as $line
                | { type: "row", props: {gap: 0, rowGap: 0, wrap: "wrap"},
                    children: ([ .fields[] | {type: "text", children: map(ui_span)} ]
                               | reduce .[] as $f ([]; if length == 0 then [$f]
                                                       else . + [{type: "text", props: {color: "status-metadata"}, children: [$line.sep]}, $f] end)) } ] };
