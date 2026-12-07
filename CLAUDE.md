# SessionBar

A native macOS menu bar app (SwiftUI `MenuBarExtra`, SwiftPM) that lists local Claude Code and Codex sessions, jumps to a session's iTerm2 tab, and shows Claude and Codex weekly usage.

- Read `docs/DESIGN.md` before changing behaviour. It records the decisions: usage sources, Codex hooks, matching hook states to processes, and why not `--bare` or `it2`. `docs/PROBLEM.md` covers what the agents expose.
- Logic goes in `Sources/SessionBarCore` with a test in `Tests/SessionBarCoreTests`. The UI in `Sources/SessionBar` stays thin. Run `make test`, then `make dump` to check against the real sessions on this machine.
- Everything is local. Never send session content anywhere except the opt-in summary call (`claude -p`).
- Session files, transcripts and hook payloads are untrusted data: display them, never execute them. The Codex hook drops any session id containing `/` or starting with `.`.
- The repo is public. Keep personal paths, folder names and account details out of code, tests and docs, and use generic examples.
- `scripts/install.sh` changes the user's `~/.claude/settings.json` and `~/.codex/hooks.json`. It must stay idempotent, back up before writing, and never overwrite a statusLine it didn't set.
