import Foundation

/// Short project codes, ported from the session-board mod: one 3-letter code per folder.
public enum Codes {
    /// The folder a session runs in: the top folder under the workspace root, else the cwd's own name.
    public static func folder(of cwd: String, home: String, workspaceRoot: String? = nil) -> String {
        let root = workspaceRoot ?? "\(home)/workspaces"
        if cwd == root { return (root as NSString).lastPathComponent }
        if cwd.hasPrefix(root + "/") {
            return String(cwd.dropFirst(root.count + 1).split(separator: "/").first ?? Substring(cwd))
        }
        if cwd == home { return "home" }
        return cwd.split(separator: "/").last.map(String.init) ?? cwd
    }

    /// "MyLLDPractise" -> My, LLD, Practise; "llm-inference-optimisation" -> llm, inference, optimisation
    public static func words(_ name: String) -> [String] {
        let a = replace(name, #"([a-z0-9])([A-Z])"#, "$1 $2")
        let b = replace(a, #"([A-Z]+)([A-Z][a-z])"#, "$1 $2")
        return b.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
    }

    /// Codes for a folder, best first: initials, filled from the last word's consonants, then digits.
    public static func candidates(_ name: String) -> [String] {
        let ws = words(name)
        guard let last = ws.last else { return ["???"] }
        let initials = ws.compactMap { $0.first }.map(String.init).joined()
        let tail = Array(last.dropFirst())
        let isConsonant: (Character) -> Bool = { "bcdfghjklmnpqrstvwxz".contains($0.lowercased()) }
        let pool = String(tail.filter(isConsonant) + tail.filter { !isConsonant($0) })
        let seq = Array((initials + pool).uppercased())
        let head = pad(String(seq.prefix(2)), 2)
        var out = [pad(String(seq.prefix(3)), 3)]
        for c in seq.dropFirst(3) { out.append(head + String(c)) }
        for d in 2...9 { out.append(head + String(d)) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// One code per folder among the folders present now. Overrides are placed first;
    /// then folders in name order, a later one stepping aside for an earlier one.
    public static func assign(_ folders: [String], overrides: [CodeOverride] = []) -> [String: String] {
        var codes: [String: String] = [:]
        var used = Set<String>()
        let unique = Array(Set(folders)).sorted()
        for f in unique {
            if let code = overridden(f, overrides) {
                codes[f] = code
                used.insert(code)
            }
        }
        for f in unique where codes[f] == nil {
            let all = candidates(f)
            let code = all.first { !used.contains($0) } ?? all.first ?? "???"
            used.insert(code)
            codes[f] = code
        }
        return codes
    }

    public static func overridden(_ folder: String, _ overrides: [CodeOverride]) -> String? {
        for o in overrides {
            guard let re = try? NSRegularExpression(pattern: o.pattern) else { continue }
            let range = NSRange(folder.startIndex..., in: folder)
            guard let m = re.firstMatch(in: folder, range: range) else { continue }
            var code = o.code
            if m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: folder) {
                code = code.replacingOccurrences(of: "$1", with: String(folder[r]))
            } else {
                code = code.replacingOccurrences(of: "$1", with: "")
            }
            return code
        }
        return nil
    }

    private static func pad(_ s: String, _ n: Int) -> String {
        s.count >= n ? s : s + String(repeating: "X", count: n - s.count)
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}
