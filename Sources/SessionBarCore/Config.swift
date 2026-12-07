import Foundation

/// A fixed code for folders whose name matches `pattern`; `$1` in `code` is the first capture.
public struct CodeOverride: Codable, Sendable, Equatable {
    public var pattern: String
    public var code: String

    public init(pattern: String, code: String) {
        self.pattern = pattern
        self.code = code
    }
}

/// `~/.local/share/session-bar/config.json`. Every key is optional.
public struct Config: Codable, Sendable, Equatable {
    /// The folder whose sub-folders name projects; default `~/workspaces`.
    public var workspaceRoot: String?
    public var codeOverrides: [CodeOverride] = []
    /// One-line "now:" summaries written by a small model.
    public var summaries: Bool = true
    public var summaryModel: String = "haiku"
    /// Also list sessions scripts started: `claude -p` and Agent SDK runs, Codex threads a script drives
    /// through its own `codex app-server`, and `codex exec` runs with no terminal. Under a session they always show.
    public var showAutomation: Bool = false
    public var pollSeconds: Double = 3
    /// How often to ask Codex for live usage; 0 turns it off.
    public var codexLiveUsageMinutes: Double = 5
    public var notify: Bool = true
    /// Show weekly usage in the menu bar title.
    public var usageInTitle: Bool = true
    public var claudePath: String?
    public var codexPath: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        let expand = { (p: String?) in p.map { ($0 as NSString).expandingTildeInPath } }
        workspaceRoot = expand(try c.decodeIfPresent(String.self, forKey: .workspaceRoot))
        codeOverrides = try c.decodeIfPresent([CodeOverride].self, forKey: .codeOverrides) ?? d.codeOverrides
        summaries = try c.decodeIfPresent(Bool.self, forKey: .summaries) ?? d.summaries
        summaryModel = try c.decodeIfPresent(String.self, forKey: .summaryModel) ?? d.summaryModel
        showAutomation = try c.decodeIfPresent(Bool.self, forKey: .showAutomation) ?? d.showAutomation
        pollSeconds = max(1, try c.decodeIfPresent(Double.self, forKey: .pollSeconds) ?? d.pollSeconds)
        codexLiveUsageMinutes = try c.decodeIfPresent(Double.self, forKey: .codexLiveUsageMinutes) ?? d.codexLiveUsageMinutes
        notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? d.notify
        usageInTitle = try c.decodeIfPresent(Bool.self, forKey: .usageInTitle) ?? d.usageInTitle
        claudePath = expand(try c.decodeIfPresent(String.self, forKey: .claudePath))
        codexPath = expand(try c.decodeIfPresent(String.self, forKey: .codexPath))
    }

    /// The config on disk, or the defaults when there is none. A broken file is reported, not ignored.
    public static func load(_ paths: Paths) -> (Config, String?) {
        guard let data = FileManager.default.contents(atPath: paths.configFile) else { return (Config(), nil) }
        do {
            return (try JSONDecoder().decode(Config.self, from: data), nil)
        } catch {
            return (Config(), "config.json: \(error.localizedDescription)")
        }
    }
}
