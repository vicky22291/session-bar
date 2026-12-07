import Foundation

public enum Agent: String, Sendable, Codable {
    case claude, codex
}

public enum SessionState: String, Sendable, Codable {
    case waiting, blocked, busy, shell, idle, running, unknown

    /// Claude Code's statuses and the codex hook's states, by name.
    public init(raw: String?) {
        switch raw?.lowercased() {
        case "waiting", "waitingonapproval", "waitingonuserinput": self = .waiting
        case "blocked": self = .blocked
        case "busy", "working", "active": self = .busy
        case "shell": self = .shell
        case "idle": self = .idle
        case "running": self = .running
        default: self = .unknown
        }
    }

    public var needsYou: Bool { self == .waiting || self == .blocked }

    var rank: Int {
        switch self {
        case .waiting, .blocked: return 0
        case .busy, .running: return 1
        case .shell: return 2
        case .idle: return 3
        case .unknown: return 4
        }
    }

    public var label: String {
        switch self {
        case .waiting: return "NEEDS YOU"
        case .blocked: return "BLOCKED"
        case .busy: return "working"
        case .running: return "running"
        case .shell: return "shell"
        case .idle: return "idle"
        case .unknown: return "?"
        }
    }
}

/// One session on the board. Codex runs started from inside a session are its `children`.
public struct SessionRow: Identifiable, Sendable, Equatable {
    public var id: String
    public var agent: Agent
    public var pid: Int32?
    /// The terminal it runs in, like "ttys001"; nil for a background session.
    public var tty: String?
    public var sessionId: String
    public var name: String
    public var cwd: String
    public var folder: String = ""
    public var code: String = ""
    /// interactive, bg, exec, app (a shared Codex server's thread), sdk (a script's)
    public var kind: String
    public var state: SessionState
    public var since: Date?
    public var title: String = ""
    public var prompt: String = ""
    public var now: String = ""
    /// Where the conversation is logged, when known.
    public var transcriptPath: String?
    /// The id of the session this one was started from, when it was started from one.
    public var parentId: String?
    public var children: [SessionRow] = []

    /// Started by a script, not from a terminal or a session: a Codex server thread a script drives,
    /// a `codex exec` with no terminal, a `claude -p` run. Hidden unless `showAutomation`.
    public var isAutomation: Bool { kind == "sdk" || (kind == "exec" && tty == nil) }

    public init(id: String, agent: Agent, pid: Int32?, tty: String?, sessionId: String, name: String, cwd: String,
                kind: String, state: SessionState, since: Date?) {
        self.id = id
        self.agent = agent
        self.pid = pid
        self.tty = tty
        self.sessionId = sessionId
        self.name = name
        self.cwd = cwd
        self.kind = kind
        self.state = state
        self.since = since
    }

    public var displayTitle: String { title.isEmpty ? name : title }
}

public enum Board {
    /// Needs-you first, longest wait on top; everything else newest change first.
    public static func order(_ rows: [SessionRow]) -> [SessionRow] {
        rows.sorted { a, b in
            if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
            let sa = a.since?.timeIntervalSince1970 ?? 0
            let sb = b.since?.timeIntervalSince1970 ?? 0
            if sa != sb { return a.state.needsYou ? sa < sb : sa > sb }
            return a.id < b.id
        }
    }

    /// "42s", "7m", "3h5m", "2d"
    public static func ago(_ since: Date?, now: Date) -> String {
        guard let since else { return "" }
        let s = max(0, Int((now.timeIntervalSince(since)).rounded()))
        if s < 60 { return "\(s)s" }
        let m = Int((Double(s) / 60).rounded())
        if m < 60 { return "\(m)m" }
        let h = m / 60
        if h < 48 { return m % 60 == 0 ? "\(h)h" : "\(h)h\(m % 60)m" }
        return "\(h / 24)d"
    }
}
