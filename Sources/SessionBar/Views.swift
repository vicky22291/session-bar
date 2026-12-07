import AppKit
import Combine
import SessionBarCore
import SwiftUI

struct MenuView: View {
    @ObservedObject var store: Store
    /// Off for offscreen rendering, which cannot draw a scroll view's content.
    var scrolls = true
    @State private var now = Date()
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        let rows = store.snap.rows
        let all = store.snap.all
        VStack(alignment: .leading, spacing: 10) {
            header(all)
            UsageSection(claude: store.snap.claude, codex: store.snap.codex, now: now)
            Divider()
            if rows.isEmpty {
                Text(store.snap.at == .distantPast ? "Reading sessions…" : "No sessions.")
                    .foregroundStyle(.secondary)
            } else if all.count <= 6 || !scrolls {
                list(rows)
            } else {
                ScrollView { list(rows) }.frame(height: 520)
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 500)
        .onAppear {
            now = Date()
            store.opened()
        }
        .onReceive(tick) { now = $0 }
    }

    private func header(_ all: [SessionRow]) -> some View {
        let waiting = all.filter { $0.state.needsYou }.count
        let busy = all.filter { $0.state == .busy || $0.state == .running }.count
        let idle = all.filter { $0.state == .idle }.count
        return HStack(spacing: 4) {
            Text("\(waiting) need you").bold().foregroundStyle(waiting > 0 ? Color.orange : Color.secondary)
            Text("·").foregroundStyle(.secondary)
            Text("\(busy) working").foregroundStyle(busy > 0 ? Color.accentColor : Color.secondary)
            Text("· \(idle) idle").foregroundStyle(.secondary)
            Spacer()
            Text("click a row or press 1–9").font(.caption).foregroundStyle(.tertiary)
        }
    }

    private func list(_ rows: [SessionRow]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                SessionRowView(row: r, index: i, now: now) { store.jump($0) }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.snap.legend.isEmpty {
                Text(store.snap.legend.map { "\($0.0) \($0.1)" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let m = store.message {
                Text(m).font(.caption).foregroundStyle(.orange)
            }
            ForEach(store.snap.errors, id: \.self) { e in
                Text(e).font(.caption).foregroundStyle(.red).lineLimit(2)
            }
            HStack {
                Button("Refresh") { store.opened() }
                Button("Config…") { store.openConfig() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
    }
}

struct SessionRowView: View {
    let row: SessionRow
    let index: Int
    let now: Date
    let onJump: (SessionRow) -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { onJump(row) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(index < 9 ? "\(index + 1)" : " ").font(.caption.monospaced()).foregroundStyle(.tertiary)
                        StateBadge(state: row.state)
                        Text(row.code).font(.body.monospaced()).bold()
                        AgentTag(agent: row.agent)
                        Text(row.displayTitle).bold(!isStale).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Group {
                        Text("now: ").foregroundStyle(.secondary) + Text(row.now.isEmpty ? "…" : row.now)
                    }
                    .font(.caption).lineLimit(1).padding(.leading, 22)
                    if !row.prompt.isEmpty {
                        Text("› \(row.prompt)").font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 22)
                    }
                }
                .opacity(isStale ? 0.6 : 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(Hotkey(index: index))

            ForEach(row.children) { child in
                ChildRowView(row: child, now: now, onJump: onJump).padding(.leading, 22)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Color.primary.opacity(0.07) : .clear))
        .onHover { isHovered = $0 }
        .help(row.cwd)
    }

    /// Idle for over an hour.
    private var isStale: Bool {
        row.state == .idle && (row.since.map { now.timeIntervalSince($0) > 3600 } ?? false)
    }

    private var details: String {
        var parts = [Board.ago(row.since, now: now)]
        parts.append(row.name)
        if row.kind == "bg" { parts.append("bg") }
        if row.kind == "sdk" { parts.append("script") }
        if row.tty == nil && row.kind != "bg" { parts.append("no tab") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ChildRowView: View {
    let row: SessionRow
    let now: Date
    let onJump: (SessionRow) -> Void

    var body: some View {
        Button { onJump(row) } label: {
            HStack(spacing: 6) {
                Text("↳").foregroundStyle(.tertiary)
                StateBadge(state: row.state)
                AgentTag(agent: row.agent)
                Text(row.title.isEmpty ? row.name : row.title).lineLimit(1)
                Text(row.now.isEmpty ? row.prompt : row.now).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                Text(Board.ago(row.since, now: now)).foregroundStyle(.secondary)
            }
            .font(.caption)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        ForEach(row.children) { c in
            ChildRowView(row: c, now: now, onJump: onJump).padding(.leading, 16)
        }
    }
}

struct StateBadge: View {
    let state: SessionState

    var body: some View {
        Text(state.label)
            .font(.caption2.monospaced()).bold(state.needsYou)
            .foregroundStyle(color)
            .frame(width: 64, alignment: .leading)
    }

    private var color: Color {
        switch state {
        case .waiting, .blocked: return .orange
        case .busy, .running: return .accentColor
        case .idle: return .green
        case .shell, .unknown: return .secondary
        }
    }
}

struct AgentTag: View {
    let agent: Agent

    var body: some View {
        Text(agent == .claude ? "C" : "X")
            .font(.caption2.monospaced()).bold()
            .foregroundStyle(.white)
            .frame(width: 14, height: 14)
            .background(RoundedRectangle(cornerRadius: 3).fill(agent == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.gray))
            .help(agent == .claude ? "Claude Code" : "Codex")
    }
}

/// 1–9 jump to the first nine rows while the menu is open.
struct Hotkey: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9, let c = "\(index + 1)".first {
            content.keyboardShortcut(KeyEquivalent(c), modifiers: [])
        } else {
            content
        }
    }
}

struct UsageSection: View {
    let claude: Usage?
    let codex: Usage?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            line("Claude", claude, missing: "No data yet: the status line saves it after Claude's next reply.")
            line("Codex", codex, missing: "No Codex usage found.")
        }
    }

    @ViewBuilder
    private func line(_ name: String, _ u: Usage?, missing: String) -> some View {
        HStack(spacing: 8) {
            Text(name).frame(width: 48, alignment: .leading)
            if let u {
                if let w = u.weekly {
                    let pct = w.percent(at: now)
                    Meter(fraction: pct / 100, color: tint(pct)).frame(width: 110, height: 6)
                    Text("\(Int(pct.rounded()))% week").monospacedDigit()
                } else {
                    Text("no weekly limit").foregroundStyle(.secondary)
                }
                if let f = u.fiveHour {
                    Text("· 5h \(Int(f.percent(at: now).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let r = u.weekly?.resetsAt, r > now {
                    Text("resets \(Self.when(r, now: now))").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(missing).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .help(u.map { "\($0.source), as of \(Board.ago($0.asOf, now: now)) ago" } ?? "")
    }

    private func tint(_ pct: Double) -> Color {
        pct >= 90 ? .red : pct >= 70 ? .orange : .accentColor
    }

    static func when(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = d.timeIntervalSince(now) < 20 * 3600 ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }
}

/// A thin usage bar.
struct Meter: View {
    let fraction: Double
    let color: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.12))
            Capsule().fill(color).frame(width: 110 * min(max(fraction, 0), 1))
        }
    }
}
