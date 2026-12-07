import AppKit
import SwiftUI

@main
struct SessionBarApp: App {
    @StateObject private var store = Store()

    init() {
        // A child we talk to over a pipe may exit first; a write to it must not kill the app.
        signal(SIGPIPE, SIG_IGN)
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            Dump.render(to: CommandLine.arguments[i + 1])
            exit(0)
        }
        if CommandLine.arguments.contains("--dump") {
            Dump.run(live: CommandLine.arguments.contains("--live"))
            exit(0)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: store)
        } label: {
            Text(store.title).monospacedDigit()
        }
        .menuBarExtraStyle(.window)
    }
}
