import SwiftUI
import MinedockKit

@main
struct MinedockApp: App {
    @NSApplicationDelegateAdaptor(MinedockApplicationDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            ShellCommands()
        }

        Settings {
            AppSettingsView()
        }
    }
}
