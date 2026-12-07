# Why SessionBar exists

## The problem

I run five or six Claude Code sessions in iTerm2 tabs at once, plus Codex runs, many of them `codex exec` started from inside a Claude session. My first fix was a "session board": a Claude Code plugin pane, in a tab of its own, that listed the sessions. It helped, but:

- It lived in a terminal tab. To see whether anything needed me, I first had to find the board's tab.
- It saw only Claude. Codex runs were invisible.
- It showed nothing about usage limits, so I found out I was near the Claude or Codex weekly cap only when I hit it.
- It took up a Claude session of its own.

## Goals

1. Always visible: the menu bar title counts sessions that need me and sessions working, plus weekly usage.
2. Every local session listed with its state, project, title, how long in that state, a one-line "now", and the last prompt. Sessions that need me come first, with the longest wait on top.
3. A click jumps to the session's iTerm2 tab.
4. Claude and Codex weekly limits (and the 5-hour window, when available), with reset times and how fresh each number is.
5. A notification when a session starts waiting on me.
6. Codex treated as fully as Claude: interactive sessions in tabs, and `exec` runs under the session that started them.

## Non-goals (v1)

- Driving sessions: sending prompts, approving, killing.
- Terminals other than iTerm2.
- Token or cost history.

## What the agents expose (checked December 2026: Claude Code 2.1, Codex CLI 0.167)

- **Claude sessions:** `~/.claude/sessions/<pid>.json` holds pid, sessionId, cwd, kind, entrypoint, name, status (`busy`/`idle`/`shell`/`waiting`/`blocked`) and statusUpdatedAt, background sessions included. `claude agents --json` lists the same sessions but starts a daemon per call. Transcripts in `~/.claude/projects/<cwd slug>/<sessionId>.jsonl` carry `ai-title` and `last-prompt` lines.
- **Claude usage:** the only documented source is the status line input's `rate_limits.five_hour` and `rate_limits.seven_day` (`used_percentage`, `resets_at`), on Pro/Max/Ultra. There is an OAuth usage endpoint that other tools use, but it is undocumented and needs Claude Code's Keychain token.
- **Codex sessions:** no session registry. Processes are visible in `ps`. Rollouts in `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` log `task_started`/`task_complete` and `item_completed` (UserMessage, AgentMessage). Lifecycle hooks (`~/.codex/hooks.json`) report SessionStart, UserPromptSubmit, Pre/PostToolUse, PermissionRequest, Stop, Interrupt and SessionEnd, with `session_id`, `cwd` and `transcript_path`. New hooks must be trusted in `/hooks` before they run.
- **Codex's daemon:** the TUI runs its threads in a shared `codex app-server --managed-daemon`. Its control socket (`~/.codex/app-server-control/app-server-control.sock`, a WebSocket) answers `thread/loaded/list` and `thread/read`; a thread's status is `idle`, or `active` with flags `waitingOnApproval` / `waitingOnUserInput`, set only when a person must answer. The PermissionRequest hook, by contrast, runs before the auto-reviewer decides.
- **Codex usage:** every rollout's `token_count` events carry `rate_limits`. The weekly window can be in `primary` (`window_minutes: 10080`) with `secondary` null. `codex app-server` answers `account/rateLimits/read` live, in about 2 s.
- **Tabs:** iTerm2's AppleScript lists every session's `tty`, and `select` brings one forward.

## Prior art

CodexBar (steipete) shows Claude and Codex usage meters in the menu bar, but has no session list and no tab jumping. The session list with tab jumping was the part I needed most.
