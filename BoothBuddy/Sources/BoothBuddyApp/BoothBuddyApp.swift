#if os(macOS)
import AppKit
import SwiftUI

@main
struct BoothBuddyApp: App {
    @State private var model = AppModel()

    init() {
        // Run from Swift Package Manager, the app needs this to get a Dock icon and menu bar.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("Booth Buddy") {
            RootView()
                .tint(CobaltTheme.cobalt)
                .environment(model)
                .frame(minWidth: 960, minHeight: 620)
                .task { await model.start() }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Gigs") { Task { await model.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(!model.isConnected)
            }
        }
        Settings {
            SettingsView().tint(CobaltTheme.cobalt).environment(model).frame(width: 460)
        }
    }
}
#endif
