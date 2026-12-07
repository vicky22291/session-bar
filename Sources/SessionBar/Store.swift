import AppKit
import Foundation
import SessionBarCore

@MainActor
final class Store: ObservableObject {
    @Published private(set) var snap = Snapshot()
    @Published var message: String?

    let collector = Collector()
    private let notifier = Notifier()
    private let pollQueue = DispatchQueue(label: "session-bar.poll", qos: .userInitiated)
    private var timer: Timer?
    private var interval: Double = 0
    private var isPolling = false
    private var isFirstPoll = true
    private var previous: [String: SessionState] = [:]

    /// A still store showing one snapshot, for `--render`.
    init(snapshot: Snapshot) {
        snap = snapshot
    }

    init() {
        collector.onSummary = { [weak self] id, text in
            DispatchQueue.main.async { self?.setSummary(id, text) }
        }
        notifier.onOpen = { [weak self] id in
            Task { @MainActor in self?.jump(id: id) }
        }
        notifier.setUp()
        poll()
    }

    // MARK: polling

    func poll() {
        guard !isPolling else { return }
        isPolling = true
        let collector = self.collector
        pollQueue.async { [weak self] in
            let s = collector.poll()
            DispatchQueue.main.async { [weak self] in self?.apply(s) }
        }
    }

    /// The menu was opened: poll now and freshen Codex usage if it is more than a minute old.
    func opened() {
        poll()
        collector.refreshCodexLive()
    }

    private func apply(_ s: Snapshot) {
        isPolling = false
        let all = s.all
        if !isFirstPoll && collector.config.notify {
            for r in all where r.state.needsYou {
                if let was = previous[r.id], !was.needsYou {
                    notifier.post(id: r.id, title: "\(r.code) · \(r.displayTitle)", body: r.now.isEmpty ? "needs you" : "needs you — \(r.now)")
                }
            }
        }
        isFirstPoll = false
        previous = Dictionary(all.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        if s != snap { snap = s }
        let wanted = collector.config.pollSeconds
        if timer == nil || wanted != interval {
            interval = wanted
            timer?.invalidate()
            let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.poll() }
            }
            RunLoop.main.add(t, forMode: .common) // keep polling while the menu is open
            timer = t
        }
    }

    private func setSummary(_ id: String, _ text: String) {
        func update(_ rows: [SessionRow]) -> [SessionRow] {
            rows.map { r in
                var r = r
                if r.id == id { r.now = text }
                r.children = update(r.children)
                return r
            }
        }
        snap.rows = update(snap.rows)
    }

    // MARK: menu bar title

    var title: String {
        let all = snap.all
        let waiting = all.filter { $0.state.needsYou }.count
        let busy = all.filter { $0.state == .busy || $0.state == .running }.count
        var parts: [String] = []
        if waiting > 0 { parts.append("⚠\(waiting)") }
        parts.append(busy > 0 ? "▶\(busy)" : (all.isEmpty ? "◦" : "◦\(all.count)"))
        if collector.config.usageInTitle {
            let now = Date()
            var usage: [String] = []
            if let w = snap.claude?.weekly { usage.append("C\(Int(w.percent(at: now).rounded()))") }
            if let w = snap.codex?.weekly { usage.append("X\(Int(w.percent(at: now).rounded()))") }
            if !usage.isEmpty { parts.append("· " + usage.joined(separator: " ")) }
        }
        return parts.joined(separator: " ")
    }

    // MARK: actions

    func jump(id: String) {
        guard let r = snap.all.first(where: { $0.id == id }) else {
            message = "That session has ended."
            return
        }
        jump(r)
    }

    func jump(_ r: SessionRow) {
        message = nil
        guard let tty = r.tty else {
            if let parent = r.parentId, let p = snap.all.first(where: { $0.id == parent }), p.tty != nil {
                return jump(p)
            }
            message = r.kind == "app" ? "\(r.displayTitle) runs in the Codex app." : "\(r.displayTitle) runs in the background: it has no terminal tab."
            return
        }
        switch ITerm.focus(tty: tty) {
        case .focused:
            break
        case .notFound:
            message = "No iTerm tab found for \(r.displayTitle) (\(tty))."
        case let .failed(why):
            message = "Could not switch tab: \(why)"
        }
    }

    func openConfig() {
        let paths = collector.paths
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.configFile) {
            try? fm.createDirectory(atPath: paths.dataDir, withIntermediateDirectories: true)
            let example = """
            {
              "codeOverrides": [],
              "summaries": true,
              "summaryModel": "haiku",
              "showAutomation": false,
              "pollSeconds": 3,
              "codexLiveUsageMinutes": 5,
              "notify": true,
              "usageInTitle": true
            }

            """
            fm.createFile(atPath: paths.configFile, contents: Data(example.utf8))
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: paths.configFile))
    }
}
