import Foundation

/// What a transcript says about its session so far.
public struct Seen: Sendable, Equatable {
    public var title = ""
    public var prompt = ""
    /// The latest typed messages and replies, oldest first, like "User: …" / "Claude: …".
    public var recent: [String] = []
    /// Codex only: a turn has started and not yet finished.
    public var isTurnOpen = false
    public var cwd = ""

    public init() {}
}

public enum Transcripts {
    public static let keep = 10
    public static let clipAt = 400

    public static func clip(_ text: String) -> String {
        let one = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return one.count > clipAt ? String(one.prefix(clipAt)) + "…" : one
    }

    static func json(_ line: Substring) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func texts(_ content: Any?) -> String {
        if let s = content as? String { return s }
        guard let blocks = content as? [[String: Any]] else { return "" }
        return blocks.compactMap { b -> String? in
            let t = b["type"] as? String
            guard t == nil || t == "text" || t == "input_text" || t == "output_text" else { return nil }
            return b["text"] as? String
        }.joined(separator: " ")
    }

    /// Claude Code transcript lines: the AI title, the last prompt, and typed turns.
    public static func scanClaude(_ text: String, old: Seen) -> Seen {
        var s = old
        for line in text.split(separator: "\n") {
            let isTitle = line.contains(#""type":"ai-title""#)
            let isPrompt = line.contains(#""type":"last-prompt""#)
            let isTurn = line.contains(#""type":"user""#) || line.contains(#""type":"assistant""#)
            guard isTitle || isPrompt || isTurn, let o = json(line) else { continue } // a cut line is skipped
            let type = o["type"] as? String
            if type == "ai-title", let t = o["aiTitle"] as? String { s.title = t }
            if type == "last-prompt", let p = o["lastPrompt"] as? String { s.prompt = p }
            guard type == "user" || type == "assistant" else { continue }
            if (o["isSidechain"] as? Bool) == true || (o["isMeta"] as? Bool) == true { continue }
            let said = texts((o["message"] as? [String: Any])?["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            // tool results carry no text block; "<…>" is a command, a reminder or a notice, not the person
            if said.isEmpty || said.hasPrefix("<") { continue }
            s.recent.append("\(type == "user" ? "User" : "Claude"): \(clip(said))")
        }
        s.recent = Array(s.recent.suffix(keep))
        return s
    }

    /// Codex rollout lines: session_meta, typed messages, and whether a turn is in progress.
    public static func scanCodex(_ text: String, old: Seen) -> Seen {
        var s = old
        for line in text.split(separator: "\n") {
            guard line.contains(#""type":"event_msg""#) || line.contains(#""type":"session_meta""#),
                  let o = json(line), let p = o["payload"] as? [String: Any] else { continue }
            if o["type"] as? String == "session_meta" {
                if let cwd = p["cwd"] as? String { s.cwd = cwd }
                continue
            }
            switch p["type"] as? String {
            case "task_started":
                s.isTurnOpen = true
            case "task_complete", "turn_aborted":
                s.isTurnOpen = false
            case "item_completed":
                let item = p["item"] as? [String: Any]
                let kind = item?["type"] as? String
                guard kind == "UserMessage" || kind == "AgentMessage" else { continue }
                add(&s, user: kind == "UserMessage", texts(item?["content"]))
            case "user_message": // older Codex versions
                add(&s, user: true, (p["message"] as? String) ?? "")
            case "agent_message":
                add(&s, user: false, (p["message"] as? String) ?? "")
            default:
                continue
            }
        }
        s.recent = Array(s.recent.suffix(keep))
        return s
    }

    private static func add(_ s: inout Seen, user: Bool, _ raw: String) {
        let said = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if said.isEmpty || said.hasPrefix("<") { return }
        if user { s.prompt = said }
        s.recent.append("\(user ? "User" : "Codex"): \(clip(said))")
    }
}

/// Reads only what a transcript gained since the last look; the first look reads the last 2 MiB.
public final class TranscriptCache: @unchecked Sendable {
    public struct Entry: Sendable {
        public var size: UInt64 = 0
        /// Bumped whenever the recent talk changes, so a summary knows it is out of date.
        public var version = 0
        public var seen = Seen()
    }

    public static let firstRead: UInt64 = 2 * 1024 * 1024
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    public init() {}

    public func read(_ path: String, scan: (String, Seen) -> Seen) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        let old = entries[path] ?? Entry()
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            return entries[path]
        }
        if size == old.size { return old }
        let isFresh = size < old.size || old.size == 0
        let offset = isFresh ? (size > Self.firstRead ? size - Self.firstRead : 0) : old.size
        guard let h = FileHandle(forReadingAtPath: path) else { return entries[path] }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        let data = (try? h.read(upToCount: Int(size - offset))) ?? Data()
        // Stop at the last whole line: the writer may be mid-line, and the next read picks it up whole.
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return entries[path] }
        let whole = data[data.startIndex...lastNewline]
        let found = scan(String(decoding: whole, as: UTF8.self), isFresh ? Seen() : old.seen)
        let isNewTalk = found.recent != old.seen.recent
        let consumed = offset + UInt64(whole.count)
        let entry = Entry(size: consumed, version: old.version + (isNewTalk ? 1 : 0), seen: found)
        entries[path] = entry
        return entry
    }

    /// Forget transcripts whose sessions are gone.
    public func keepOnly(_ paths: Set<String>) {
        lock.lock()
        entries = entries.filter { paths.contains($0.key) }
        lock.unlock()
    }
}
