import Foundation
import Testing
@testable import SessionBarCore

private let home = "/Users/me"

@Suite struct CodesTests {
    @Test func aSessionBelongsToItsTopWorkspaceFolder() {
        #expect(Codes.folder(of: "\(home)/workspaces/DataPipeline3/api", home: home) == "DataPipeline3")
        #expect(Codes.folder(of: "\(home)/workspaces/llm-inference-optimisation", home: home) == "llm-inference-optimisation")
        #expect(Codes.folder(of: "\(home)/workspaces", home: home) == "workspaces")
        #expect(Codes.folder(of: "\(home)/IdeaProjects/MyLLDPractise", home: home) == "MyLLDPractise")
        #expect(Codes.folder(of: home, home: home) == "home")
        #expect(Codes.folder(of: "/src/app/web", home: home, workspaceRoot: "/src") == "app")
    }

    @Test func folderNamesSplitIntoWords() {
        #expect(Codes.words("MyLLDPractise") == ["My", "LLD", "Practise"])
        #expect(Codes.words("llm-inference-optimisation") == ["llm", "inference", "optimisation"])
        #expect(Codes.words("RipplingMachineCoding") == ["Rippling", "Machine", "Coding"])
    }

    @Test func everyFolderGetsAThreeLetterCode() {
        let overrides = [CodeOverride(pattern: "^DataPipeline$", code: "DP1"),
                         CodeOverride(pattern: "^DataPipeline(\\d+)$", code: "DP$1")]
        let codes = Codes.assign([
            "DataPipeline3", "DataPipeline", "llm-inference-optimisation", "MyLLDPractise",
            "workspaces", "qa-bank", "hotel-booking", "tutor-app", "Investigations",
        ], overrides: overrides)
        #expect(codes == [
            "DataPipeline3": "DP3",
            "DataPipeline": "DP1",
            "llm-inference-optimisation": "LIO",
            "MyLLDPractise": "MLP",
            "workspaces": "WRK",
            "qa-bank": "QBN",
            "hotel-booking": "HBK",
            "tutor-app": "TAP",
            "Investigations": "INV",
        ])
    }

    @Test func codesAreUniqueAmongTheFoldersPresent() {
        let both = Codes.assign(["hotel-booking", "hotel-bookings"])
        #expect(both["hotel-booking"] == "HBK")
        #expect(both["hotel-bookings"] == "HBN")
        #expect(Codes.assign(["hotel-bookings"])["hotel-bookings"] == "HBK")
        #expect(Codes.candidates("x").first == "XXX")
    }
}

@Suite struct BoardTests {
    @Test func durationsReadShort() {
        let t0 = Date(timeIntervalSince1970: 0)
        #expect(Board.ago(nil, now: t0) == "")
        #expect(Board.ago(t0, now: Date(timeIntervalSince1970: 42)) == "42s")
        #expect(Board.ago(t0, now: Date(timeIntervalSince1970: 300)) == "5m")
        #expect(Board.ago(t0, now: Date(timeIntervalSince1970: 125 * 60)) == "2h5m")
        #expect(Board.ago(t0, now: Date(timeIntervalSince1970: 72 * 3600)) == "3d")
    }

    @Test func sessionsNeedingInputComeFirstLongestWaitOnTop() {
        func row(_ id: String, _ state: SessionState, _ since: Double) -> SessionRow {
            SessionRow(id: id, agent: .claude, pid: 1, tty: nil, sessionId: id, name: id, cwd: "/", kind: "interactive",
                       state: state, since: Date(timeIntervalSince1970: since))
        }
        let sorted = Board.order([
            row("idle-old", .idle, 1), row("busy", .busy, 5), row("wait-new", .waiting, 9),
            row("idle-new", .idle, 8), row("blocked-old", .blocked, 2),
        ])
        #expect(sorted.map(\.id) == ["blocked-old", "wait-new", "busy", "idle-new", "idle-old"])
    }

    @Test func statesReadFromBothAgents() {
        #expect(SessionState(raw: "waiting").needsYou)
        #expect(SessionState(raw: "blocked").needsYou)
        #expect(SessionState(raw: "busy") == .busy)
        #expect(SessionState(raw: "shell") == .shell)
        #expect(SessionState(raw: nil) == .unknown)
    }
}

@Suite struct TranscriptTests {
    @Test func aClaudeSliceGivesTitlePromptAndLatestTalk() {
        let text = [
            #"partial line cut "type":"last-prompt""#,
            #"{"type":"ai-title","aiTitle":"First"}"#,
            #"{"type":"user","message":{"content":"fix the   tests"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"hm"},{"type":"text","text":"Fixed."}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#,
            #"{"type":"user","message":{"content":"<task-notification>done</task-notification>"}}"#,
            #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent"}]}}"#,
            #"{"type":"ai-title","aiTitle":"Second"}"#,
            #"{"type":"last-prompt","lastPrompt":"two"}"#,
        ].joined(separator: "\n")
        let s = Transcripts.scanClaude(text, old: Seen())
        #expect(s.title == "Second")
        #expect(s.prompt == "two")
        #expect(s.recent == ["User: fix the tests", "Claude: Fixed."])
        var kept = Seen()
        kept.title = "kept"
        kept.recent = ["User: a"]
        #expect(Transcripts.scanClaude("nothing here", old: kept) == kept)
    }

    @Test func aCodexSliceGivesPromptTalkAndWhetherATurnIsOpen() {
        let text = [
            #"{"type":"session_meta","payload":{"id":"t1","cwd":"/w/app"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"text","text":"add a   test"}]}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"CommandExecution","command":["ls"]}}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"AgentMessage","content":[{"type":"text","text":"Added."}]}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"a"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"b"}}"#,
        ].joined(separator: "\n")
        let s = Transcripts.scanCodex(text, old: Seen())
        #expect(s.cwd == "/w/app")
        #expect(s.prompt == "add a   test")
        #expect(s.recent == ["User: add a test", "Codex: Added."])
        #expect(s.isTurnOpen)
    }

    @Test func aReadStopsAtTheLastWholeLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("t.jsonl").path
        let first = #"{"type":"user","message":{"content":"one"}}"# + "\n" + #"{"type":"assistant","message":{"con"#
        try first.write(toFile: path, atomically: false, encoding: .utf8)
        let cache = TranscriptCache()
        let a = try #require(cache.read(path, scan: Transcripts.scanClaude))
        #expect(a.seen.recent == ["User: one"])
        let h = try #require(FileHandle(forWritingAtPath: path))
        h.seekToEndOfFile()
        h.write(Data((#"tent":[{"type":"text","text":"two"}]}}"# + "\n").utf8))
        try h.close()
        let b = try #require(cache.read(path, scan: Transcripts.scanClaude))
        #expect(b.seen.recent == ["User: one", "Claude: two"])
        #expect(b.version == a.version + 1)
    }
}

@Suite struct UsageTests {
    @Test func claudeLimitsComeFromTheStatusLineCache() throws {
        let json = #"{"at":1700000000,"rate_limits":{"five_hour":{"used_percentage":12.5,"resets_at":1700003600},"seven_day":{"used_percentage":41,"resets_at":1700500000}}}"#
        let u = try #require(ClaudeUsage.parse(Data(json.utf8)))
        #expect(u.fiveHour?.usedPercent == 12.5)
        #expect(u.weekly?.usedPercent == 41)
        #expect(u.weekly?.resetsAt == Date(timeIntervalSince1970: 1_700_500_000))
        #expect(u.asOf == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(ClaudeUsage.parse(Data(#"{"at":1,"rate_limits":{}}"#.utf8)) == nil)
    }

    @Test func aWindowPastItsResetReadsZero() {
        let w = UsageWindow(usedPercent: 80, resetsAt: Date(timeIntervalSince1970: 100), minutes: 300)
        #expect(w.percent(at: Date(timeIntervalSince1970: 99)) == 80)
        #expect(w.percent(at: Date(timeIntervalSince1970: 100)) == 0)
    }

    @Test func codexWeeklyIsFoundByLengthNotSlot() throws {
        let tail = [
            #"{"timestamp":"2026-12-07T06:37:05.203Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":2.0,"window_minutes":10080,"resets_at":1797019982},"secondary":null}}}"#,
            #"{"timestamp":"2026-12-07T06:40:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":4.0,"window_minutes":10080,"resets_at":1797019982},"secondary":null}}}"#,
            #"{"timestamp":"2026-12-07T06:41:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}"#,
        ].joined(separator: "\n")
        let u = try #require(CodexUsage.parseRollout(tail))
        #expect(u.weekly?.usedPercent == 4)
        #expect(u.fiveHour == nil)
        #expect(u.asOf == CodexUsage.parseTime("2026-12-07T06:40:00.000Z"))

        let both = CodexUsage.classify(primary: UsageWindow(usedPercent: 10, resetsAt: nil, minutes: 300),
                                       secondary: UsageWindow(usedPercent: 30, resetsAt: nil, minutes: 10080))
        #expect(both.fiveHour?.usedPercent == 10)
        #expect(both.weekly?.usedPercent == 30)
    }

    @Test func codexLiveLimitsParse() throws {
        let result: [String: Any] = ["rateLimits": ["limitId": "codex",
                                                    "primary": ["usedPercent": 7, "windowDurationMins": 10080, "resetsAt": 1797019982],
                                                    "secondary": NSNull()]]
        let u = try #require(CodexUsage.parseLive(result, at: Date(timeIntervalSince1970: 5)))
        #expect(u.weekly?.usedPercent == 7)
        #expect(u.source == "Codex live")
    }
}

@Suite struct ProcessTests {
    static let ps = """
      100     1 ??       /Applications/iTerm.app/Contents/MacOS/iTerm2
      200   100 ttys001  -zsh
      300   200 ttys001  claude
      310   300 ??       /bin/zsh -c codex exec "review this"
      320   310 ??       /opt/homebrew/bin/codex exec review this
      400   100 ttys002  /opt/homebrew/bin/codex -c features.x=true --model gpt-5
      500     1 ??       /opt/homebrew/bin/codex -c features.plugins=false app-server
      600     1 ??       /opt/homebrew/bin/codex app-server
    """

    @Test func psParses() throws {
        let t = ProcessTable.parse(Self.ps)
        #expect(t[300]?.tty == "ttys001")
        #expect(t[310]?.tty == nil)
        #expect(t[320]?.program == "codex")
        #expect(t.ancestors(of: 320).map(\.pid) == [310, 300, 200, 100])
    }

    @Test func codexSessionsAreTheTUIAndExecNotTheServers() {
        let t = ProcessTable.parse(Self.ps)
        #expect(CodexSessions.kind(of: t[320]!) == "exec")
        #expect(CodexSessions.kind(of: t[400]!) == "interactive")
        #expect(CodexSessions.kind(of: t[500]!) == nil)
        #expect(CodexSessions.kind(of: t[300]!) == nil)
    }

    @Test func hookStatesFindTheirSessionByPidElseByFolder() {
        let t = ProcessTable.parse(Self.ps)
        let states = [
            CodexHookState(session_id: "exec-1", cwd: "/w/a", transcript_path: nil, event: "PreToolUse", state: "busy", pid: 320, at: 10),
            // ran by the shared app-server (pid 600): matched to the TUI by its working folder
            CodexHookState(session_id: "tui-1", cwd: "/w/b", transcript_path: nil, event: "PermissionRequest", state: "waiting", pid: 600, at: 20),
            CodexHookState(session_id: "gone", cwd: "/w/c", transcript_path: nil, event: "Stop", state: "idle", pid: 999, at: 5),
        ]
        let rows = CodexSessions.list(states: states, procs: t) { pid in pid == 400 ? "/w/b" : "/w/a" }
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        #expect(byId["codex:exec-1"]?.state == .busy)
        #expect(byId["codex:exec-1"]?.kind == "exec")
        #expect(byId["codex:tui-1"]?.state == .waiting)
        #expect(byId["codex:tui-1"]?.tty == "ttys002")
        #expect(byId["codex:gone"] == nil)
        #expect(rows.count == 2)
    }

    @Test func aCodexRunSitsUnderTheSessionThatStartedIt() {
        let t = ProcessTable.parse(Self.ps)
        let claude = SessionRow(id: "claude:c1", agent: .claude, pid: 300, tty: "ttys001", sessionId: "c1", name: "c1",
                                cwd: "/w/a", kind: "interactive", state: .busy, since: nil)
        let exec = SessionRow(id: "codex:e1", agent: .codex, pid: 320, tty: nil, sessionId: "e1", name: "codex exec",
                              cwd: "/w/a", kind: "exec", state: .busy, since: nil)
        let tui = SessionRow(id: "codex:t1", agent: .codex, pid: 400, tty: "ttys002", sessionId: "t1", name: "codex",
                             cwd: "/w/b", kind: "interactive", state: .idle, since: nil)
        let top = Nesting.nest([claude, exec, tui], procs: t)
        #expect(top.map(\.id).sorted() == ["claude:c1", "codex:t1"])
        let c = top.first { $0.id == "claude:c1" }
        #expect(c?.children.map(\.id) == ["codex:e1"])
        #expect(c?.children.first?.parentId == "claude:c1")
    }
}

@Suite struct MiscTests {
    @Test func summaryRepliesAreCleaned() {
        #expect(Summarizer.clean("  \"Fixing the   flaky test\"\n") == "Fixing the flaky test")
        #expect(Summarizer.prompt(title: "Old title", recent: ["User: now do X"]).contains("User: now do X"))
    }

    @Test func summaryCallsRunWithNoToolsAndNothingSaved() {
        let args = Summarizer.arguments(claude: "claude", model: "haiku", title: "", recent: [])
        #expect(args.contains("--no-session-persistence"))
        #expect(args[args.firstIndex(of: "--tools")! + 1] == "")
        #expect(!args.contains("--bare")) // --bare skips the keychain, so subscription sign-in would fail
    }

    @Test func configKeysAreAllOptional() throws {
        let c = try JSONDecoder().decode(Config.self, from: Data(#"{"summaries":false,"pollSeconds":0.2}"#.utf8))
        #expect(c.summaries == false)
        #expect(c.pollSeconds == 1)
        #expect(c.notify)
        #expect(c.summaryModel == "haiku")
        let t = try JSONDecoder().decode(Config.self, from: Data(#"{"workspaceRoot":"~/code"}"#.utf8))
        #expect(t.workspaceRoot == NSHomeDirectory() + "/code")
    }

    @Test func claudeTranscriptPathsFollowClaudeCode() {
        let p = Paths(home: "/Users/me")
        #expect(p.claudeTranscript(cwd: "/Users/me/work/my_app.v2", sessionId: "abc")
            == "/Users/me/.claude/projects/-Users-me-work-my-app-v2/abc.jsonl")
    }

    @Test func itermScriptMatchesTheDevice() {
        #expect(ITerm.script(tty: "ttys004").contains(#"tty of s is "/dev/ttys004""#))
    }
}

@Suite struct AppThreadTests {
    @Test func anOldIdleAppThreadIsLeftOut() {
        let t = ProcessTable.parse(ProcessTests.ps)
        let states = [
            CodexHookState(session_id: "app-old", cwd: "/w/x", transcript_path: nil, event: "Stop", state: "idle", pid: 500, at: 0),
            CodexHookState(session_id: "app-new", cwd: "/w/y", transcript_path: nil, event: "Stop", state: "idle", pid: 500, at: 7000),
            CodexHookState(session_id: "app-busy", cwd: "/w/z", transcript_path: nil, event: "PreToolUse", state: "busy", pid: 500, at: 0),
        ]
        let rows = CodexSessions.list(states: states, procs: t, now: Date(timeIntervalSince1970: 7200)) { _ in "/elsewhere" }
        #expect(Set(rows.filter { $0.kind == "app" }.map(\.id)) == ["codex:app-new", "codex:app-busy"])
    }
}

@Suite struct AutomationTests {
    static let ps = """
      100     1 ??       /Applications/iTerm.app/Contents/MacOS/iTerm2
      200   100 ttys001  -zsh
      300   200 ttys001  claude
      400   100 ttys002  /opt/homebrew/bin/codex
      500     1 ??       /Users/me/.codex/packages/app-server-daemon/releases/1.0/bin/codex app-server --listen unix:// --managed-daemon
      700     1 ??       .venv/bin/python -m pipeline listen
      710   700 ??       /opt/homebrew/bin/codex -c features.plugins=false app-server
      800   300 ??       python run.py
      810   800 ??       /opt/homebrew/bin/codex app-server
      900     1 ??       /opt/homebrew/bin/codex exec nightly report
      950     1 ??       /Applications/Codex.app/Contents/MacOS/Codex
      960   950 ??       /Applications/Codex.app/Contents/Resources/codex app-server
    """

    static func state(_ id: String, pid: Int32, state: String, at: Double, cwd: String = "/w/b") -> CodexHookState {
        CodexHookState(session_id: id, cwd: cwd, transcript_path: nil, event: nil, state: state, pid: pid, at: at)
    }

    @Test func aHookKnowsWhoseServerRanIt() {
        let t = ProcessTable.parse(Self.ps)
        #expect(CodexSessions.host(of: 400, procs: t) == .session(400))
        #expect(CodexSessions.host(of: 900, procs: t) == .session(900))
        #expect(CodexSessions.host(of: 500, procs: t) == .shared) // the CLI's daemon
        #expect(CodexSessions.host(of: 960, procs: t) == .shared) // the desktop app's
        #expect(CodexSessions.host(of: 710, procs: t) == .script)
        #expect(CodexSessions.host(of: 810, procs: t) == .script)
        #expect(CodexSessions.host(of: 12345, procs: t) == .gone)
        #expect(CodexSessions.host(of: nil, procs: t) == .gone)
    }

    @Test func aScriptsThreadsNeverTakeATabsPlace() {
        let t = ProcessTable.parse(Self.ps)
        let states = [
            Self.state("tui", pid: 500, state: "busy", at: 100),
            // newer, and in the same folder as the TUI: still not the TUI's
            Self.state("pipe-busy", pid: 710, state: "busy", at: 110),
            Self.state("pipe-old", pid: 710, state: "idle", at: 0),
            Self.state("pipe-new", pid: 710, state: "idle", at: 950),
            Self.state("nested", pid: 810, state: "busy", at: 900),
        ]
        let rows = CodexSessions.list(states: states, procs: t, now: Date(timeIntervalSince1970: 1000)) { _ in "/w/b" }
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        #expect(byId["codex:tui"]?.pid == 400)
        #expect(byId["codex:tui"]?.state == .busy)
        #expect(byId["codex:pipe-busy"]?.kind == "sdk")
        #expect(byId["codex:pipe-new"]?.kind == "sdk")
        #expect(byId["codex:pipe-old"] == nil) // idle past the 2 minutes a script's thread is listed
        #expect(byId["codex:900"]?.kind == "exec")

        let claude = SessionRow(id: "claude:c1", agent: .claude, pid: 300, tty: "ttys001", sessionId: "c1", name: "c1",
                                cwd: "/w/a", kind: "interactive", state: .busy, since: nil)
        let kept = Nesting.withoutAutomation([claude] + rows, procs: t)
        // a script run from a Claude session shows under it; one run by a job, or an exec with no terminal, does not
        #expect(Set(kept.map(\.id)) == ["claude:c1", "codex:nested", "codex:tui"])
        let top = Nesting.nest(kept, procs: t)
        #expect(top.first { $0.id == "claude:c1" }?.children.map(\.id) == ["codex:nested"])
    }

    @Test func oldStateFilesArePruned() {
        let t = ProcessTable.parse(Self.ps)
        let states = [
            Self.state("gone", pid: 999, state: "idle", at: 9000),
            Self.state("gone-recent", pid: 999, state: "busy", at: 9900),
            Self.state("pipe-idle-old", pid: 710, state: "idle", at: 9000),
            Self.state("pipe-idle-recent", pid: 710, state: "idle", at: 9800),
            Self.state("pipe-stuck", pid: 710, state: "busy", at: 5000),
            Self.state("app-idle", pid: 500, state: "idle", at: 5000),
            Self.state("app-waiting", pid: 500, state: "waiting", at: 5000),
            Self.state("tui-old", pid: 400, state: "idle", at: 100),
            Self.state("tui-new", pid: 400, state: "idle", at: 9000),
        ]
        let now = Date(timeIntervalSince1970: 10000)
        let rows = CodexSessions.list(states: states, procs: t, now: now) { _ in "/elsewhere" }
        let stale = CodexSessions.stale(states, rows: rows, procs: t, now: now).map(\.session_id)
        #expect(Set(stale) == ["gone", "pipe-idle-old", "pipe-stuck", "app-idle", "tui-old"])
    }
}

@Suite struct CodexDaemonTests {
    @Test func framesRoundTripAtEveryLengthEncoding() {
        for n in [0, 5, 125, 126, 65_535, 65_536] {
            let payload = (0..<n).map { UInt8($0 % 251) }
            var masked = UnixWebSocket.frame(opcode: 1, payload: payload, mask: [1, 2, 3, 4])
            #expect(masked[1] & 0x80 != 0) // a client's frames are masked
            let f = UnixWebSocket.parseFrame(&masked)
            #expect(f?.payload == payload)
            #expect(f?.opcode == 1 && f?.fin == true)
            #expect(masked.isEmpty)
        }
        var partial = Array(UnixWebSocket.frame(opcode: 1, payload: Array("hello".utf8), mask: nil).dropLast())
        #expect(UnixWebSocket.parseFrame(&partial) == nil) // waits for the rest
        #expect(partial.count == 6)
    }

    @Test func threadStatusBecomesASessionState() {
        func thread(_ status: [String: Any]) -> CodexDaemon.Thread? {
            CodexDaemon.parse(["thread": ["id": "t1", "cwd": "/w/b", "name": "Fix it", "status": status]])
        }
        #expect(thread(["type": "active", "activeFlags": ["waitingOnApproval"]])?.state == .waiting)
        #expect(thread(["type": "active", "activeFlags": ["waitingOnUserInput"]])?.state == .waiting)
        #expect(thread(["type": "active", "activeFlags": [String]()])?.state == .busy)
        #expect(thread(["type": "idle"])?.state == .idle)
        #expect(thread(["type": "notLoaded"]) == nil)
        #expect(thread(["type": "idle"])?.name == "Fix it")
    }

    @Test func aTabTakesItsThreadsStateByIdElseByFolder() {
        func row(_ id: String, _ cwd: String, _ state: SessionState, kind: String = "interactive") -> SessionRow {
            SessionRow(id: id.isEmpty ? "codex:1" : "codex:\(id)", agent: .codex, pid: 1, tty: "ttys001", sessionId: id,
                       name: "codex", cwd: cwd, kind: kind, state: state, since: Date(timeIntervalSince1970: 5))
        }
        let threads = [
            CodexDaemon.Thread(id: "t1", cwd: "/w/a", name: "Ask first", state: .waiting),
            CodexDaemon.Thread(id: "t2", cwd: "/w/b", name: "", state: .busy),
            CodexDaemon.Thread(id: "t3", cwd: "/w/c", name: "", state: .busy),
            CodexDaemon.Thread(id: "t4", cwd: "/w/c", name: "", state: .idle),
        ]
        let rows = [
            row("t1", "/w/a", .busy),                  // the hooks said busy; the daemon knows it waits
            row("", "/w/b", .running),                 // no hooks: the only thread in its folder
            row("", "/w/c", .running),                 // two threads in its folder: left alone
            row("t9", "/w/b", .busy, kind: "exec"),    // not a TUI
        ]
        let at = Date(timeIntervalSince1970: 99)
        let out = CodexDaemon.apply(threads, to: rows) { _ in at }
        #expect(out[0].state == .waiting && out[0].since == at && out[0].title == "Ask first")
        #expect(out[1].sessionId == "t2" && out[1].id == "codex:t2" && out[1].state == .busy)
        #expect(out[2].sessionId == "" && out[2].state == .running)
        #expect(out[3] == rows[3])
        let same = CodexDaemon.apply([CodexDaemon.Thread(id: "t1", cwd: "/w/a", name: "", state: .busy)], to: [rows[0]]) { _ in at }
        #expect(same[0].since == rows[0].since) // an unchanged state keeps the hook's time
    }

    @Test func aServerAnAppStartedIsTheAppsNotAScripts() {
        let t = ProcessTable.parse("""
              10     1 ??       /Applications/Other.app/Contents/MacOS/Other
              11    10 ??       /Applications/Other.app/Contents/Resources/codex app-server --listen stdio://
              20    11 ??       /Applications/Other.app/Contents/Resources/node_repl
              21    20 ??       /Applications/Other.app/Contents/Resources/codex app-server --listen stdio://
            """)
        #expect(CodexSessions.host(of: 11, procs: t) == .shared)
        #expect(CodexSessions.host(of: 21, procs: t) == .script) // a helper a tool started
    }
}
