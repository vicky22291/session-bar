# SessionBar

A macOS menu bar app for people who run several Claude Code and Codex sessions at once in iTerm2.

- **Who needs you.** The menu bar title counts sessions waiting on you and sessions working, for example `⚠1 ▶3 · C42 X7`.
- **Jump to the tab.** Click a session, or press 1–9 with the menu open, and iTerm2 brings its tab to the front.
- **Weekly usage.** It shows Claude and Codex weekly limits (and Claude's 5-hour window, when Claude sends it), with reset times.
- **One status line for both agents.** Claude Code and Codex draw the same two lines at the bottom of each session (see [Status line](#status-line)).
- **What each session is doing.** Each row shows a one-line "now:" summary written by Claude Haiku (optional) and the last prompt.
- **Notifications.** You get one when a session starts waiting on you. Clicking it goes to that session.
- **Codex runs in context.** A `codex exec` started from inside a Claude session is listed under that session.

Everything is read locally: there is no server and no telemetry. The only network calls are the agents' own: `claude -p` for summaries (off with `"summaries": false`) and `codex app-server` for live Codex usage.

## Requirements

- macOS 14+, iTerm2, and Xcode or the Swift 6 toolchain (to build)
- `jq` (preinstalled on recent macOS, or `brew install jq`)
- Claude Code with a Pro/Max/Ultra plan, for Claude usage
- Codex CLI, for Codex usage and sessions

## Install

```sh
git clone https://github.com/<you>/session-bar && cd session-bar
make test
scripts/install.sh            # options: --no-claude --no-codex --no-login
```

`install.sh` does the following, and backs up each file it changes to `<file>.bak-session-bar-<time>`:

1. builds `SessionBar.app`, copies it to `~/Applications`, and adds a LaunchAgent so it starts at login
2. installs the hook and status line scripts into `~/.local/share/session-bar/bin`
3. sets Claude Code's `statusLine`, but only if you have none. The status line is the only documented place Claude Code exposes usage limits. It draws the [status line](#status-line) and saves the limits for the app.
4. adds Codex lifecycle hooks to `~/.codex/hooks.json`, which report each Codex session's state
5. sets up Codex's status line in `~/.codex/config.toml`: adds the `session-bar` MCP server (`codex mcp add`), turns on the experimental **Custom status line** feature, and picks SessionBar as the provider, unless you have already picked one

Then do these two things once:

- **Trust the Codex hooks.** Codex skips a new hook until you approve it: open `codex`, type `/hooks`, and trust them. Until then, Codex sessions show as `running` with no finer state.
- **Allow iTerm2 control.** The first click on a session asks to let SessionBar control iTerm2.

`scripts/uninstall.sh` removes everything it added. Add `--purge` to also delete `~/.local/share/session-bar`.

## Update

```sh
git pull && scripts/install.sh
```

Running the installer again rebuilds and restarts the app and refreshes the hook and status line scripts. A status line, status line provider or Codex hooks already in place are left as they are, with no new backup. macOS may ask again to let SessionBar control iTerm2, because each local build gets a new signature. If Codex sessions go back to `running`, trust the hooks again in `/hooks`.

## Status line

Claude Code and Codex show the same two lines, from one layout (`hooks/statusline.jq`):

```
Fix the parser · /home/user/projects/demo
Model X (high effort) │ Context 30% (123k/400k) │ Usage 5h 41% (resets Thu 17:30) · week 12% (resets Sun 11:30)
```

- The session's name, then the full path of its working folder.
- The model and its reasoning effort, how much of the context window is used, and the plan's usage limits with their reset times. Percentages are green below 50 %, yellow from 50 % and red from 80 %.
- A field the agent doesn't send is left out: a session with no name, the context before the first reply, a limit the plan doesn't have.

Claude Code runs `claude-statusline` as its `statusLine` command. Codex has no command status line, so `codex-statusline` is a small stdio MCP server for Codex's Custom status line: Codex sends it the shown thread's state about once a second, and it answers with the same lines as a Codex UI tree. Both are `jq` programs. `scripts/test-statusline.sh` (part of `make test`) checks that the same session draws the same lines in both.

If you keep your own Claude `statusLine`, have it also run `~/.local/share/session-bar/bin/claude-statusline >/dev/null` on the same input, so the app still gets Claude's limits. In Codex, `/statusline` switches between SessionBar and the built-in line.

## How it knows

| What | Source |
|---|---|
| Claude sessions and their state | `~/.claude/sessions/<pid>.json`, written by Claude Code itself; the pid is checked against `ps` |
| Claude titles, last prompt, recent talk | the session transcript under `~/.claude/projects/` (only the new bytes are read) |
| Codex sessions | `codex` processes in `ps` (the TUI, `exec`, `review`) |
| Codex state | for a TUI, the thread status in Codex's shared daemon, read over its control socket (`~/.codex/app-server-control/`): waiting on an approval or on your answer means "needs you". Otherwise, the hook writes `~/.local/share/session-bar/state/codex/<session>.json` on SessionStart, UserPromptSubmit, Pre/PostToolUse, PermissionRequest, Stop, Interrupt and SessionEnd |
| Which session started a Codex run | the run's parent processes |
| Claude usage | `rate_limits` in the status line input, saved by the status line script |
| Codex usage | `account/rateLimits/read` on a short-lived `codex app-server`, every 5 minutes and whenever the menu opens; otherwise the last `rate_limits` in `~/.codex/sessions/**/rollout-*.jsonl` |
| Jumping | AppleScript: find the iTerm2 session whose `tty` is the process's terminal, then select it |

Sessions started by scripts are hidden unless `showAutomation` is on: `claude -p` and Agent SDK runs, Codex threads a script drives through its own `codex app-server`, and `codex exec` runs with no terminal. When the script runs inside a session, they show under that session.

## Config

`~/.local/share/session-bar/config.json` (the menu's **Config…** button creates it). Every key is optional:

```json
{
  "workspaceRoot": "~/workspaces",
  "codeOverrides": [{ "pattern": "^DataPipeline(\\d+)$", "code": "DP$1" }],
  "summaries": true,
  "summaryModel": "haiku",
  "showAutomation": false,
  "pollSeconds": 3,
  "codexLiveUsageMinutes": 5,
  "notify": true,
  "usageInTitle": true,
  "claudePath": null,
  "codexPath": null
}
```

Sessions are grouped by the top-level folder under `workspaceRoot` (default `~/workspaces`); elsewhere, by the cwd's own folder name. Each folder gets a three-letter code (`hotel-booking` → `HBK`), unique among the folders on screen. `codeOverrides` pins a code with a regex; `$1` is the first capture.

## Develop

```sh
make test     # unit tests for the parsers, ordering, codes, nesting
make dump     # one poll printed as text, Codex usage read live
make run      # the menu bar app from the debug build
```

The logic lives in `Sources/SessionBarCore` (no UI, all tested). The SwiftUI menu is in `Sources/SessionBar`. `docs/DESIGN.md` explains the choices, and `docs/PROBLEM.md` covers why the app exists.

## Limits

- iTerm2 only.
- Claude's numbers are only as fresh as the last reply in any Claude session, because Claude Code passes them only to the status line.
- Whether an interactive Codex session's hooks run in its own process or in a shared app-server isn't documented. SessionBar handles both: a hook from a shared server is matched to a session by working folder.
- Builds are ad-hoc signed, so macOS may ask for iTerm2 control again after a rebuild.
- Codex's Custom status line is an experimental feature. Its MCP server is also listed among each Codex session's tools, as `statusline`, which does nothing useful when called.

## License

MIT
