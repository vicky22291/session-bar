# SessionBar design

## Shape

```
SessionBar (SwiftUI MenuBarExtra, .window style)
  Store            main thread: polls every pollSeconds, notifies on "needs you", jumps to tabs
  SessionBarCore   no UI, unit-tested
    Collector      one poll → Snapshot; summaries and live Codex usage run on their own queues
    ClaudeSessions ~/.claude/sessions/*.json + ps
    CodexSessions  ps + hook state files; matches a hook state to its process
    Nesting        a Codex run goes under the session whose process started it
    Transcripts    incremental JSONL tail reading (Claude transcripts, Codex rollouts)
    Usage          Claude: status line cache · Codex: app-server live read, else rollout logs
    Summarizer     claude -p --model haiku, no tools, nothing saved
    Codes          folder → 3-letter code
    ITerm          AppleScript select by tty
hooks/
  claude-statusline.sh   prints the status line, saves rate_limits
  codex-hook.sh          writes the Codex session's state on each lifecycle event
```

## Decisions

1. **Claude usage comes from the status line, not the private OAuth usage endpoint.** The status line's `rate_limits` field is documented. The endpoint is undocumented and would mean reading Claude Code's OAuth token from the Keychain. The cost is that the numbers are as fresh as the last reply in any session, and an existing custom status line has to call our script itself (the installer never overwrites one).
2. **Codex usage is read live from `codex app-server` (`account/rateLimits/read`), with the rollout logs as fallback.** A read takes about 2 s, runs every 5 min and when the menu opens (at most once a minute). The weekly window is picked by `windowDurationMins`, not slot: some plans have only a weekly window, and it arrives in `primary`.
3. **Codex sessions are first-class, and their state comes from hooks.** Codex hooks (SessionStart, UserPromptSubmit, Pre/PostToolUse, PermissionRequest, Stop, Interrupt, SessionEnd) write one small JSON file per session. PermissionRequest means "needs you". Without trusted hooks, a Codex process still shows, as `running`.
4. **A hook state finds its process by pid, else by working folder.** The hook walks up from its parent to the nearest `codex` process. If that is the TUI or an exec run, the state is that process's. If it is a shared server (no parent but launchd, `--managed-daemon`, or the desktop app's), the state is matched to an unclaimed TUI or exec process with the same cwd (from `lsof`), else shown as an `app` thread. If a script started the server (an SDK client, a pipeline job), its threads are automation: never matched by folder, hidden unless `showAutomation`, and nested under a session when the script runs inside one. Such a server can start a thread every few seconds, so its idle threads are listed for 2 minutes and their files pruned after 10.
5. **Claude sessions are read from `~/.claude/sessions/*.json`, not `claude agents --json`.** The files carry the same fields and cost nothing to read. The command starts a transient daemon on every call, which is too heavy for a 3-second poll. Files whose pid is gone, or whose pid now runs something other than `claude`, are ignored.
6. **Summaries run through `claude -p`**, with `--no-session-persistence --tools "" --strict-mcp-config --setting-sources ""`. Not `--bare`: it skips the Keychain, so subscription sign-in fails. A summary is refreshed when the talk changes: at once for a finished turn, at most every 3 minutes while busy. The calls' own sessions are `entrypoint: sdk-cli`, which the board hides.
7. **Tabs are found by tty through AppleScript**, not iTerm's `it2` CLI. `it2` needs the Python API cookie that processes inside iTerm get and a menu bar app does not.
8. **Polling, not FSEvents.** One poll reads a few small JSON files, runs one `ps`, and reads only new transcript bytes. Every 3 s is cheap and simple.

## Files written

- `~/.local/share/session-bar/state/claude-usage.json`, by the status line
- `~/.local/share/session-bar/state/codex/<session>.json`, by the Codex hook; removed on SessionEnd, or by the app: 5 minutes after its process is gone or a newer session took its process, 10 minutes after a script's thread went idle, an hour after a shared server's did
- `~/.local/share/session-bar/summarizer/`, the empty working folder for summary calls
