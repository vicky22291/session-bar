import Foundation

public struct UsageWindow: Sendable, Equatable {
    public var usedPercent: Double
    public var resetsAt: Date?
    public var minutes: Int?

    public init(usedPercent: Double, resetsAt: Date?, minutes: Int?) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.minutes = minutes
    }

    /// A window whose reset time has passed starts again from zero.
    public func percent(at now: Date) -> Double {
        if let r = resetsAt, r <= now { return 0 }
        return usedPercent
    }
}

public struct Usage: Sendable, Equatable {
    public var fiveHour: UsageWindow?
    public var weekly: UsageWindow?
    public var asOf: Date
    /// Where the numbers came from, for the menu: "status line", "Codex log", "Codex live".
    public var source: String

    public init(fiveHour: UsageWindow?, weekly: UsageWindow?, asOf: Date, source: String) {
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.asOf = asOf
        self.source = source
    }
}

private func number(_ v: Any?) -> Double? {
    (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init)
}

/// Claude's limits as the session-bar status line saved them:
/// `{"at": <epoch s>, "rate_limits": {"five_hour": {"used_percentage", "resets_at"}, "seven_day": {…}}}`
public enum ClaudeUsage {
    public static func read(_ paths: Paths) -> Usage? {
        FileManager.default.contents(atPath: paths.claudeUsageFile).flatMap(parse)
    }

    public static func parse(_ data: Data) -> Usage? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let limits = o["rate_limits"] as? [String: Any] else { return nil }
        func window(_ key: String, _ minutes: Int) -> UsageWindow? {
            guard let w = limits[key] as? [String: Any], let used = number(w["used_percentage"]) else { return nil }
            return UsageWindow(usedPercent: used, resetsAt: number(w["resets_at"]).map { Date(timeIntervalSince1970: $0) },
                               minutes: minutes)
        }
        let at = number(o["at"]).map { Date(timeIntervalSince1970: $0) } ?? Date.distantPast
        let u = Usage(fiveHour: window("five_hour", 300), weekly: window("seven_day", 10080), asOf: at, source: "status line")
        return u.fiveHour == nil && u.weekly == nil ? nil : u
    }
}

public enum CodexUsage {
    /// Which window is which goes by its length, not its slot: a plan may have only the weekly one, in `primary`.
    public static func classify(primary: UsageWindow?, secondary: UsageWindow?) -> (fiveHour: UsageWindow?, weekly: UsageWindow?) {
        var five: UsageWindow?, week: UsageWindow?
        for (w, slotIsWeekly) in [(primary, false), (secondary, true)] {
            guard let w else { continue }
            let isWeekly = w.minutes.map { $0 >= 7 * 24 * 60 - 60 } ?? slotIsWeekly
            if isWeekly { week = week ?? w } else { five = five ?? w }
        }
        return (five, week)
    }

    /// The last `rate_limits` in a slice of a rollout file.
    public static func parseRollout(_ text: String) -> Usage? {
        for line in text.split(separator: "\n").reversed() {
            guard line.contains(#""rate_limits":{"#), let data = line.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let p = o["payload"] as? [String: Any], let rl = p["rate_limits"] as? [String: Any] else { continue }
            func window(_ key: String) -> UsageWindow? {
                guard let w = rl[key] as? [String: Any], let used = number(w["used_percent"]) else { return nil }
                return UsageWindow(usedPercent: used, resetsAt: number(w["resets_at"]).map { Date(timeIntervalSince1970: $0) },
                                   minutes: number(w["window_minutes"]).map { Int($0) })
            }
            let (five, week) = classify(primary: window("primary"), secondary: window("secondary"))
            if five == nil && week == nil { continue }
            let at = (o["timestamp"] as? String).flatMap(parseTime) ?? Date.distantPast
            return Usage(fiveHour: five, weekly: week, asOf: at, source: "Codex log")
        }
        return nil
    }

    /// The newest rollout files, newest first, from `sessions/YYYY/MM/DD/`.
    public static func newestRollouts(_ paths: Paths, limit: Int = 8) -> [String] {
        let fm = FileManager.default
        func dirs(_ p: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: p)) ?? []).filter { Int($0) != nil }.sorted(by: >).map { "\(p)/\($0)" }
        }
        var out: [String] = []
        for y in dirs(paths.codexSessions) {
            for m in dirs(y) {
                for d in dirs(m) {
                    let files = ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".jsonl") }
                        .map { "\(d)/\($0)" }
                        .sorted { mtime($0) > mtime($1) }
                    out += files
                    if out.count >= limit { return Array(out.prefix(limit)) }
                }
            }
        }
        return out
    }

    /// The freshest limits any recent rollout recorded.
    public static func fromRollouts(_ paths: Paths) -> Usage? {
        for path in newestRollouts(paths) {
            if let u = tail(path, bytes: 512 * 1024).flatMap(parseRollout) { return u }
        }
        return nil
    }

    /// `account/rateLimits/read` result from a Codex app-server.
    public static func parseLive(_ result: [String: Any], at: Date) -> Usage? {
        guard let rl = result["rateLimits"] as? [String: Any] else { return nil }
        func window(_ key: String) -> UsageWindow? {
            guard let w = rl[key] as? [String: Any], let used = number(w["usedPercent"]) else { return nil }
            return UsageWindow(usedPercent: used, resetsAt: number(w["resetsAt"]).map { Date(timeIntervalSince1970: $0) },
                               minutes: number(w["windowDurationMins"]).map { Int($0) })
        }
        let (five, week) = classify(primary: window("primary"), secondary: window("secondary"))
        if five == nil && week == nil { return nil }
        return Usage(fiveHour: five, weekly: week, asOf: at, source: "Codex live")
    }

    /// Ask a short-lived `codex app-server` for the account's limits (about 2 s).
    public static func live(codexPath: String, timeout: TimeInterval = 25) -> Usage? {
        guard let rpc = JSONLProcess(args: [codexPath, "-c", "features.plugins=false", "app-server"]) else { return nil }
        defer { rpc.stop() }
        let deadline = Date().addingTimeInterval(timeout)
        rpc.send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "session-bar", "version": "0.1.0"]]])
        guard rpc.wait(id: 1, until: deadline)?["result"] != nil else { return nil }
        rpc.send(["method": "initialized"])
        rpc.send(["id": 2, "method": "account/rateLimits/read"])
        guard let result = rpc.wait(id: 2, until: deadline)?["result"] as? [String: Any] else { return nil }
        return parseLive(result, at: Date())
    }

    static func parseTime(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func mtime(_ path: String) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
    }

    static func tail(_ path: String, bytes: UInt64) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        return (try? h.readToEnd()).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// A child process spoken to in newline-delimited JSON over stdin/stdout.
final class JSONLProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()

    init?(args: [String]) {
        guard let exe = args.first.flatMap(Shell.which) else { return nil }
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = Array(args.dropFirst())
        process.environment = Shell.environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
    }

    func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    /// The response with this id, skipping notifications; nil on timeout or exit.
    func wait(id: Int, until deadline: Date) -> [String: Any]? {
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                if let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                   (o["id"] as? NSNumber)?.intValue == id {
                    return o
                }
            }
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, Int32(min(left, 0.5) * 1000))
            if ready > 0 {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { return nil } // the process exited
                buffer.append(chunk)
            }
        }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}
