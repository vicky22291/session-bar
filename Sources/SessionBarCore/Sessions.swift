import Foundation

/// Claude Code writes one `~/.claude/sessions/<pid>.json` per live session.
struct ClaudeSessionFile: Decodable {
    let pid: Int32?
    let sessionId: String?
    let cwd: String?
    let kind: String?
    let entrypoint: String?
    let name: String?
    let status: String?
    let statusUpdatedAt: Double?
}

/// The codex hook writes one `state/codex/<session_id>.json` per Codex session.
public struct CodexHookState: Codable, Sendable, Equatable {
    public var session_id: String
    public var cwd: String?
    public var transcript_path: String?
    public var event: String?
    public var state: String
    public var pid: Int32?
    public var at: Double
}

public enum ClaudeSessions {
    public static func list(paths: Paths, procs: ProcessTable, showAutomation: Bool, exclude: Set<Int32>) -> [SessionRow] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: paths.claudeSessions)) ?? []
        var rows: [SessionRow] = []
        for f in files where f.hasSuffix(".json") {
            guard let data = fm.contents(atPath: "\(paths.claudeSessions)/\(f)"),
                  let s = try? JSONDecoder().decode(ClaudeSessionFile.self, from: data),
                  let pid = s.pid, let proc = procs[pid],
                  proc.command.contains("claude"), // the pid was not reused by something else
                  !exclude.contains(pid) else { continue }
            if s.entrypoint == "sdk-cli" && !showAutomation { continue }
            let sessionId = s.sessionId ?? ""
            let kind = s.kind ?? "interactive"
            var row = SessionRow(
                id: "claude:\(sessionId.isEmpty ? String(pid) : sessionId)",
                agent: .claude, pid: pid, tty: kind == "bg" ? nil : proc.tty,
                sessionId: sessionId, name: s.name ?? String(pid), cwd: s.cwd ?? "",
                kind: kind, state: SessionState(raw: s.status),
                since: s.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) })
            if s.entrypoint == "sdk-cli" { row.kind = "sdk" }
            rows.append(row)
        }
        return rows
    }
}

public enum CodexSessions {
    /// Subcommands that are not a session of their own.
    static let notSessions: Set<String> = [
        "app-server", "exec-server", "mcp", "mcp-server", "login", "logout", "completion", "features", "doctor",
        "debug", "sandbox", "update", "remote-control", "app", "cloud", "apply", "a", "archive", "delete",
        "unarchive", "migrate-rollouts", "migrate-nfs-db", "plugin", "help", "queue", "agents",
    ]
    static let execLike: Set<String> = ["exec", "e", "review"]
    /// Options whose value is the next word.
    static let takesValue: Set<String> = [
        "-c", "--config", "-m", "--model", "-p", "--profile", "-s", "--sandbox", "-a", "--ask-for-approval",
        "-C", "--cd", "--enable", "--disable", "-i", "--image", "--remote", "--remote-auth-token-env", "--add-dir",
    ]

    /// "interactive" for the TUI, "exec" for `codex exec`/`review`, nil for anything else.
    public static func kind(of proc: ProcInfo) -> String? {
        guard proc.program == "codex" else { return nil }
        var skipNext = false
        for a in proc.args {
            if skipNext { skipNext = false; continue }
            if a.hasPrefix("-") {
                skipNext = takesValue.contains(a)
                continue
            }
            if notSessions.contains(a) { return nil }
            return execLike.contains(a) ? "exec" : "interactive"
        }
        return "interactive"
    }

    public static func readStates(_ paths: Paths) -> [CodexHookState] {
        let fm = FileManager.default
        let dir = paths.codexStateDir
        let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.compactMap {
            guard let data = fm.contents(atPath: "\(dir)/\($0)") else { return nil }
            return try? JSONDecoder().decode(CodexHookState.self, from: data)
        }
    }

    /// The process that ran a session's hooks.
    public enum Host: Equatable {
        /// A TUI or `codex exec`, which runs its own hooks.
        case session(Int32)
        /// A server with no program of its own behind it: the CLI's shared daemon, or one a desktop app runs.
        case shared
        /// A server a script started to drive Codex, like an SDK client.
        case script
        case gone
    }

    public static func host(of pid: Int32?, procs: ProcessTable) -> Host {
        guard let pid, let p = procs[pid] else { return .gone }
        if kind(of: p) != nil { return .session(pid) }
        // An app's own program (…/X.app/Contents/MacOS/X) started it: a desktop app, not a script.
        let byApp = procs[p.ppid]?.command.contains(".app/Contents/MacOS/") ?? false
        if p.ppid <= 1 || p.command.contains("--managed-daemon") || byApp { return .shared }
        return .script
    }

    /// How long a thread a script runs stays listed once idle; such a server can start one every few seconds.
    static let scriptIdleShown: TimeInterval = 120

    /// One row per running Codex session. A hook state belongs to the process that ran the hook:
    /// a shared server's is matched to a session process by working folder; a script's gets a row of its own.
    public static func list(states: [CodexHookState], procs: ProcessTable, now: Date = Date(),
                            cwdOf: (Int32) -> String?) -> [SessionRow] {
        let sessionProcs = procs.byPid.values.compactMap { p in kind(of: p).map { (p, $0) } }
            .sorted { $0.0.pid < $1.0.pid }
        var byPid: [Int32: CodexHookState] = [:]
        var shared: [CodexHookState] = []
        var script: [CodexHookState] = []
        for s in states.sorted(by: { $0.at > $1.at }) { // newest first: a process keeps its latest session
            switch host(of: s.pid, procs: procs) {
            case .session(let pid): if byPid[pid] == nil { byPid[pid] = s }
            case .shared: shared.append(s)
            case .script: script.append(s)
            case .gone: break
            }
        }
        var cwds: [Int32: String] = [:]
        var placed = Set(byPid.values.map(\.session_id))
        for s in shared {
            guard let cwd = s.cwd else { continue }
            let match = sessionProcs.first { p, _ in
                guard byPid[p.pid] == nil else { return false }
                if cwds[p.pid] == nil { cwds[p.pid] = cwdOf(p.pid) ?? "" }
                return cwds[p.pid] == cwd
            }
            if let (p, _) = match {
                byPid[p.pid] = s
                placed.insert(s.session_id)
            }
        }

        var rows: [SessionRow] = []
        for (p, kind) in sessionProcs {
            let s = byPid[p.pid]
            let sessionId = s?.session_id ?? ""
            var row = SessionRow(
                id: "codex:\(sessionId.isEmpty ? String(p.pid) : sessionId)",
                agent: .codex, pid: p.pid, tty: p.tty, sessionId: sessionId,
                name: kind == "exec" ? "codex exec" : "codex",
                cwd: s?.cwd ?? cwds[p.pid] ?? cwdOf(p.pid) ?? "",
                kind: kind, state: s.map { SessionState(raw: $0.state) } ?? .running,
                since: s.map { Date(timeIntervalSince1970: $0.at) })
            row.transcriptPath = s?.transcript_path
            rows.append(row)
        }
        func serverRow(_ s: CodexHookState, kind: String, name: String) -> SessionRow {
            var row = SessionRow(
                id: "codex:\(s.session_id)", agent: .codex, pid: s.pid, tty: nil, sessionId: s.session_id,
                name: name, cwd: s.cwd ?? "", kind: kind, state: SessionState(raw: s.state),
                since: Date(timeIntervalSince1970: s.at))
            row.transcriptPath = s.transcript_path
            return row
        }
        // Threads with no terminal process of their own, like the desktop app's.
        // A long-running app keeps old threads' files; an idle one an hour old is left out.
        for s in shared where !placed.contains(s.session_id) {
            if SessionState(raw: s.state) == .idle && now.timeIntervalSince1970 - s.at > 3600 { continue }
            rows.append(serverRow(s, kind: "app", name: "codex app"))
        }
        for s in script {
            if SessionState(raw: s.state) == .idle && now.timeIntervalSince1970 - s.at > scriptIdleShown { continue }
            rows.append(serverRow(s, kind: "sdk", name: "codex script"))
        }
        return rows
    }

    /// Hook states no longer worth keeping: their process is gone, a newer session took their process,
    /// or a server's thread has sat idle (or, for a script's, stuck) long past being listed.
    /// `rows` is what `list` made of `states`.
    public static func stale(_ states: [CodexHookState], rows: [SessionRow], procs: ProcessTable,
                             now: Date) -> [CodexHookState] {
        let inUse = Set(rows.filter { $0.kind == "interactive" || $0.kind == "exec" }.map(\.sessionId))
        return states.filter { s in
            if inUse.contains(s.session_id) { return false }
            let age = now.timeIntervalSince1970 - s.at
            let isIdle = SessionState(raw: s.state) == .idle
            switch host(of: s.pid, procs: procs) {
            case .gone, .session: return age > 300
            case .shared: return age > 86400 || (isIdle && age > 3600)
            case .script: return age > 3600 || (isIdle && age > 600)
            }
        }
    }

    public static func remove(_ states: [CodexHookState], paths: Paths) {
        for s in states {
            try? FileManager.default.removeItem(atPath: "\(paths.codexStateDir)/\(s.session_id).json")
        }
    }

    /// A process's working folder, from lsof.
    public static func cwd(of pid: Int32) -> String? {
        let r = Shell.run(["/usr/sbin/lsof", "-a", "-p", String(pid), "-d", "cwd", "-Fn"], timeout: 5)
        return r.stdout.split(separator: "\n").first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }
}

/// Codex thread names, from `~/.codex/session_index.jsonl` (the last entry for an id wins).
public final class CodexThreadNames: @unchecked Sendable {
    private var size: UInt64 = 0
    private var names: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func name(_ id: String, paths: Paths) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let path = paths.codexSessionIndex
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        if size != self.size, let data = FileManager.default.contents(atPath: path) {
            self.size = size
            names = [:]
            for line in data.split(separator: 0x0A) {
                guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                      let id = o["id"] as? String, let n = o["thread_name"] as? String else { continue }
                names[id] = n
            }
        }
        return names[id]
    }
}

/// Puts each Codex run under the session it was started from (a Claude session or a Codex one).
/// A script's server thread goes under a session when the script was started from one.
public enum Nesting {
    public static func nest(_ rows: [SessionRow], procs: ProcessTable) -> [SessionRow] {
        var byPid: [Int32: String] = [:]
        for r in rows { if let pid = r.pid, r.kind != "app" && r.kind != "sdk" { byPid[pid] = r.id } }
        var parentOf: [String: String] = [:]
        for r in rows where r.agent == .codex {
            guard let pid = r.pid, r.kind != "app" else { continue }
            if let parent = procs.ancestors(of: pid).lazy.compactMap({ byPid[$0.pid] }).first, parent != r.id {
                parentOf[r.id] = parent
            }
        }
        func children(of id: String) -> [SessionRow] {
            Board.order(rows.filter { parentOf[$0.id] == id }.map { child in
                var c = child
                c.parentId = id
                c.children = children(of: c.id)
                return c
            })
        }
        return rows.filter { parentOf[$0.id] == nil }.map { r in
            var r = r
            r.children = children(of: r.id)
            return r
        }
    }

    /// `rows` without what scripts started (`isAutomation`), except where it runs under a session that stays.
    public static func withoutAutomation(_ rows: [SessionRow], procs: ProcessTable) -> [SessionRow] {
        func ids(_ rs: [SessionRow]) -> [String] { rs.flatMap { [$0.id] + ids($0.children) } }
        let kept = Set(ids(nest(rows, procs: procs).filter { !$0.isAutomation }))
        return rows.filter { kept.contains($0.id) }
    }
}
