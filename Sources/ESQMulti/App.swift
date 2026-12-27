import SwiftUI
import AppKit
import ESQCore

@main
struct ESQMultiApp: App {
    @StateObject private var model = AppModel()

    init() { NSApplication.shared.setActivationPolicy(.regular) }

    var body: some Scene {
        WindowGroup("ESQ-1 Editor") {
            MainView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.device)
                .frame(minWidth: 940, minHeight: 640)
                .background(ClearTitleBar())
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .defaultSize(width: 1180, height: 748)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Restart Connection") { model.restart() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("All Notes Off") { model.panic() }.keyboardShortcut(".", modifiers: .command)
            }
        }
    }
}

