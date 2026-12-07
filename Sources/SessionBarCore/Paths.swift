import Foundation

/// Where everything the app reads and writes lives.
public struct Paths: Sendable {
    public let home: String

    public init(home: String = NSHomeDirectory()) {
        self.home = home
    }

    public var claudeSessions: String { "\(home)/.claude/sessions" }
    public var claudeProjects: String { "\(home)/.claude/projects" }
    public var codexSessions: String { "\(home)/.codex/sessions" }
    public var codexSessionIndex: String { "\(home)/.codex/session_index.jsonl" }

    /// session-bar's own folder: installed hook scripts, state written by them, config.
    public var dataDir: String { "\(home)/.local/share/session-bar" }
    public var stateDir: String { "\(dataDir)/state" }
    public var claudeUsageFile: String { "\(stateDir)/claude-usage.json" }
    public var codexStateDir: String { "\(stateDir)/codex" }
    public var configFile: String { "\(dataDir)/config.json" }
    /// The working folder for summary calls, so they pick up no project's settings.
    public var summarizerDir: String { "\(dataDir)/summarizer" }

    /// Claude Code keeps a session's transcript under its cwd with every non-alphanumeric turned into '-'.
    public func claudeTranscript(cwd: String, sessionId: String) -> String {
        let slug = String(cwd.unicodeScalars.map { s -> Character in
            s.isASCII && (CharacterSet.alphanumerics.contains(s)) ? Character(s) : "-"
        })
        return "\(claudeProjects)/\(slug)/\(sessionId).jsonl"
    }
}
