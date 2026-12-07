import Foundation

public struct ProcInfo: Sendable, Equatable {
    public let pid: Int32
    public let ppid: Int32
    /// "ttys001", or nil when the process has no terminal.
    public let tty: String?
    public let command: String

    /// The program's file name, like "claude" or "codex".
    public var program: String {
        let first = command.split(separator: " ", maxSplits: 1).first.map(String.init) ?? command
        return (first as NSString).lastPathComponent
    }

    /// The words after the program.
    public var args: [String] {
        Array(command.split(separator: " ").dropFirst().map(String.init))
    }
}

/// A snapshot of `ps`, for liveness checks, terminals and parent chains.
public struct ProcessTable: Sendable {
    public let byPid: [Int32: ProcInfo]

    public init(_ procs: [ProcInfo]) {
        byPid = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public static func snapshot() -> ProcessTable {
        let r = Shell.run(["/bin/ps", "-axww", "-o", "pid=,ppid=,tty=,command="], timeout: 10)
        return parse(r.stdout)
    }

    public static func parse(_ text: String) -> ProcessTable {
        var procs: [ProcInfo] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            let tty = parts[2] == "??" || parts[2] == "-" ? nil : String(parts[2])
            procs.append(ProcInfo(pid: pid, ppid: ppid, tty: tty.map { $0.hasPrefix("tty") ? $0 : "tty\($0)" },
                                  command: String(parts[3])))
        }
        return ProcessTable(procs)
    }

    public subscript(pid: Int32) -> ProcInfo? { byPid[pid] }

    /// Parent, grandparent, … up to (not including) launchd.
    public func ancestors(of pid: Int32) -> [ProcInfo] {
        var out: [ProcInfo] = []
        var seen = Set<Int32>()
        var cur = byPid[pid]?.ppid
        while let p = cur, p > 1, seen.insert(p).inserted, let info = byPid[p] {
            out.append(info)
            cur = info.ppid
        }
        return out
    }
}
