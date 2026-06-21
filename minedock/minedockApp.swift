import SwiftUI
import MinedockKit

@main
struct MinedockApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .windowStyle(.titleBar)
        .commands {
            ShellCommands()
        }
    }
}
