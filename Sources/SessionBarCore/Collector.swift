import Foundation

/// Everything the menu shows, as of one poll.
public struct Snapshot: Sendable, Equatable {
    /// Top-level sessions in board order; Codex runs sit under the session that started them.
    public var rows: [SessionRow] = []
    public var claude: Usage?
    public var codex: Usage?
    public var errors: [String] = []
    public var at = Date.distantPast
    /// (code, folder) pairs for the footer, codes from overrides left out.
    public var legend: [(String, String)] = []

    public init() {}

    public static func == (a: Snapshot, b: Snapshot) -> Bool {
        a.rows == b.rows && a.claude == b.claude && a.codex == b.codex && a.errors == b.errors && a.at == b.at
            && a.legend.map { "\($0.0)=\($0.1)" } == b.legend.map { "\($0.0)=\($0.1)" }
    }

    /// Every session, children included.
    public var all: [SessionRow] {
        func walk(_ rs: [SessionRow]) -> [SessionRow] { rs.flatMap { [$0] + walk($0.children) } }
        return walk(rows)
    }
}

/// Polls the sources. `poll()` runs on the caller's queue; summaries and live Codex usage run on their own.
public final class Collector: @unchecked Sendable {
    public let paths: Paths
    private var _config = Config()
    /// The config as of the last poll.
    public var config: Config { locked { _config } }
    /// Off for one-shot runs like `--dump`, which exit before a summary could finish.
    public var allowSummaries = true
    /// Called on a background queue when a session's summary changes.
    public var onSummary: ((String, String) -> Void)?

    private let transcripts = TranscriptCache()
    private let threadNames = CodexThreadNames()
    private var cwdCache: [Int32: String] = [:]
    /// When each daemon thread's current state began, as far as this app has seen.
    private var daemonSince: [String: (state: SessionState, at: Date)] = [:]

    private let lock = NSLock()
    private var summaries: [String: (version: Int, at: Date, text: String)] = [:]
    private var talk: [String: (version: Int, seen: Seen)] = [:]
    private var queue: [String] = []
    private var isSummarizing = false
    private var summarizerPids = Set<Int32>()
    private let summaryQueue = DispatchQueue(label: "session-bar.summaries", qos: .utility)

    private var codexLogKey = ""
    private var codexLog: Usage?
    private var codexLive: Usage?
    private var codexLiveTried = Date.distantPast
    private var isReadingCodexLive = false
    private let liveQueue = DispatchQueue(label: "session-bar.codex-live", qos: .utility)

    /// A busy session's summary is rewritten at most this often; a finished turn rewrites it at once.
    public static let busySummaryInterval: TimeInterval = 180

    public init(paths: Paths = Paths()) {
        self.paths = paths
    }

    public func poll() -> Snapshot {
        var snap = Snapshot()
        let now = Date()
        let (cfg, cfgError) = Config.load(paths)
        locked { _config = cfg }
        if let cfgError { snap.errors.append(cfgError) }

        let procs = ProcessTable.snapshot()
        let excluded = locked { summarizerPids }
        var rows = ClaudeSessions.list(paths: paths, procs: procs, showAutomation: cfg.showAutomation, exclude: excluded)
        for i in rows.indices where !rows[i].sessionId.isEmpty {
            let path = paths.claudeTranscript(cwd: rows[i].cwd, sessionId: rows[i].sessionId)
            rows[i].transcriptPath = path
            if let t = transcripts.read(path, scan: Transcripts.scanClaude) { apply(t, to: &rows[i]) }
        }

        let states = CodexSessions.readStates(paths)
        cwdCache = cwdCache.filter { procs[$0.key] != nil }
        var codexRows = CodexSessions.list(states: states, procs: procs, now: now) { [self] pid in
            if let c = cwdCache[pid] { return c }
            let c = CodexSessions.cwd(of: pid)
            cwdCache[pid] = c ?? ""
            return c
        }
        CodexSessions.remove(CodexSessions.stale(states, rows: codexRows, procs: procs, now: now), paths: paths)
        // A TUI's session runs in Codex's shared daemon, whose thread status is the reliable "needs you".
        if codexRows.contains(where: { $0.kind == "interactive" }),
           let threads = CodexDaemon.threads(socket: CodexDaemon.socketPath(paths)) {
            daemonSince = Dictionary(threads.map { t in
                (t.id, daemonSince[t.id].flatMap { $0.state == t.state ? $0 : nil } ?? (t.state, now))
            }, uniquingKeysWith: { a, _ in a })
            codexRows = CodexDaemon.apply(threads, to: codexRows) { [daemonSince] t in daemonSince[t.id]?.at }
        }
        rows += codexRows
        if !cfg.showAutomation { rows = Nesting.withoutAutomation(rows, procs: procs) }
        for i in rows.indices where rows[i].agent == .codex {
            if let path = rows[i].transcriptPath, let t = transcripts.read(path, scan: Transcripts.scanCodex) {
                apply(t, to: &rows[i])
                if rows[i].cwd.isEmpty { rows[i].cwd = t.seen.cwd }
            }
            if !rows[i].sessionId.isEmpty, let n = threadNames.name(rows[i].sessionId, paths: paths) {
                rows[i].title = n
            }
        }
        transcripts.keepOnly(Set(rows.compactMap(\.transcriptPath)))

        let folders = rows.map { Codes.folder(of: $0.cwd, home: paths.home, workspaceRoot: cfg.workspaceRoot) }
        let codes = Codes.assign(folders, overrides: cfg.codeOverrides)
        for i in rows.indices {
            rows[i].folder = folders[i]
            rows[i].code = codes[folders[i]] ?? "???"
        }
        snap.legend = Dictionary(rows.map { ($0.code, $0.folder) }, uniquingKeysWith: { a, _ in a })
            .filter { Codes.overridden($0.value, cfg.codeOverrides) == nil }
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }

        rows = queueSummaries(rows, now: now, enabled: cfg.summaries && allowSummaries)
        snap.rows = Board.order(Nesting.nest(rows, procs: procs))

        snap.claude = ClaudeUsage.read(paths)
        let fromLog = codexUsageFromLogs()
        let live = locked { codexLive }
        snap.codex = [fromLog, live].compactMap { $0 }.max { $0.asOf < $1.asOf }
        refreshCodexLiveIfDue(now: now, minutes: cfg.codexLiveUsageMinutes)
        snap.at = now
        return snap
    }

    /// Read Codex usage live now, unless a read is running or one ran in the last minute.
    public func refreshCodexLive(force: Bool = false) {
        let now = Date()
        let go: Bool = locked {
            guard !isReadingCodexLive, force || now.timeIntervalSince(codexLiveTried) > 60 else { return false }
            isReadingCodexLive = true
            codexLiveTried = now
            return true
        }
        guard go else { return }
        let path = config.codexPath ?? "codex"
        liveQueue.async { [self] in
            let u = CodexUsage.live(codexPath: path)
            locked {
                if let u { codexLive = u }
                isReadingCodexLive = false
            }
        }
    }

    private func refreshCodexLiveIfDue(now: Date, minutes: Double) {
        guard minutes > 0 else { return }
        let due = locked { now.timeIntervalSince(codexLiveTried) > minutes * 60 }
        if due { refreshCodexLive(force: true) }
    }

    /// Re-read the rollout logs only when the newest ones changed.
    private func codexUsageFromLogs() -> Usage? {
        let newest = CodexUsage.newestRollouts(paths)
        let key = newest.map { p in
            "\(p):\(((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.int64Value ?? 0)"
        }.joined(separator: "|")
        if key != codexLogKey {
            codexLogKey = key
            codexLog = CodexUsage.fromRollouts(paths)
        }
        return codexLog
    }

    private func apply(_ t: TranscriptCache.Entry, to row: inout SessionRow) {
        if !t.seen.title.isEmpty { row.title = t.seen.title }
        row.prompt = t.seen.prompt.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        locked { talk[row.id] = (t.version, t.seen) }
    }

    private func queueSummaries(_ rows: [SessionRow], now: Date, enabled: Bool) -> [SessionRow] {
        let live = Set(rows.map(\.id))
        var out = rows
        locked {
            summaries = summaries.filter { live.contains($0.key) }
            talk = talk.filter { live.contains($0.key) }
            for i in out.indices {
                let id = out[i].id
                out[i].now = summaries[id]?.text ?? ""
                guard enabled, let t = talk[id], !t.seen.recent.isEmpty else { continue }
                let sum = summaries[id]
                let isStale = sum?.version != t.version
                let isDue = out[i].state != .busy || sum == nil || now.timeIntervalSince(sum!.at) > Self.busySummaryInterval
                if isStale && isDue && !queue.contains(id) { queue.append(id) }
            }
        }
        if enabled { summaryQueue.async { [self] in drainSummaries() } }
        return out
    }

    /// One summary at a time, behind the poll: the board never waits on the model.
    private func drainSummaries() {
        let go: Bool = locked {
            if isSummarizing { return false }
            isSummarizing = true
            return true
        }
        guard go else { return }
        defer { locked { isSummarizing = false } }
        let claude = config.claudePath ?? "claude"
        let model = config.summaryModel
        while let (id, version, seen) = nextJob() {
            var child: Int32 = 0
            let text = Summarizer.summarize(claude: claude, model: model, title: seen.title, recent: seen.recent,
                                            cwd: paths.summarizerDir) { [self] pid in
                child = pid
                locked { _ = summarizerPids.insert(pid) }
            }
            locked {
                summarizerPids.remove(child)
                let old = summaries[id]?.text ?? ""
                summaries[id] = (version, Date(), text ?? old)
            }
            if let text { onSummary?(id, text) }
        }
    }

    private func nextJob() -> (String, Int, Seen)? {
        locked {
            while !queue.isEmpty {
                let id = queue.removeFirst()
                if let t = talk[id], !t.seen.recent.isEmpty { return (id, t.version, t.seen) }
            }
            return nil
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
