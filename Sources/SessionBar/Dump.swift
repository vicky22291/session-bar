import AppKit
import Foundation
import SessionBarCore
import SwiftUI

/// `SessionBar --dump [--live]`: one poll printed as text, for checking the sources without the menu.
enum Dump {
    static func run(live: Bool) {
        let c = Collector()
        c.allowSummaries = false
        if live { c.refreshCodexLive(force: true) }
        var snap = c.poll()
        if live {
            // the live read runs in the background; give it time, then poll again to pick it up
            for _ in 0..<30 where snap.codex?.source != "Codex live" {
                Thread.sleep(forTimeInterval: 1)
                snap = c.poll()
            }
        }
        let now = Date()
        func usage(_ name: String, _ u: Usage?) -> String {
            guard let u else { return "\(name): no data" }
            let w = u.weekly.map { "week \(Int($0.percent(at: now).rounded()))%" } ?? "no weekly"
            let f = u.fiveHour.map { " · 5h \(Int($0.percent(at: now).rounded()))%" } ?? ""
            return "\(name): \(w)\(f) (\(u.source), \(Board.ago(u.asOf, now: now)) ago)"
        }
        print(usage("Claude", snap.claude))
        print(usage("Codex ", snap.codex))
        func show(_ rows: [SessionRow], depth: Int) {
            for r in rows {
                let pad = String(repeating: "    ", count: depth)
                let where_ = r.tty ?? (r.kind == "bg" ? "bg" : "no tab")
                print("\(pad)\(r.state.label.padding(toLength: 9, withPad: " ", startingAt: 0)) \(r.code.padding(toLength: 4, withPad: " ", startingAt: 0)) [\(r.agent.rawValue)] \(r.displayTitle) · \(Board.ago(r.since, now: now)) · \(r.name) · \(where_)")
                if !r.prompt.isEmpty { print("\(pad)    › \(r.prompt.prefix(100))") }
                show(r.children, depth: depth + 1)
            }
        }
        show(snap.rows, depth: 0)
        if !snap.legend.isEmpty { print(snap.legend.map { "\($0.0) \($0.1)" }.joined(separator: " · ")) }
        for e in snap.errors { print("error: \(e)") }
    }

    /// `SessionBar --render out.png`: the menu panel drawn offscreen from one poll, to check the layout.
    @MainActor
    static func render(to path: String) {
        _ = NSApplication.shared
        let c = Collector()
        c.allowSummaries = false
        let store = Store(snapshot: c.poll())
        let renderer = ImageRenderer(content: MenuView(store: store, scrolls: false).background(Color(nsColor: .windowBackgroundColor)))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            print("render failed")
            return
        }
        try? png.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }
}
