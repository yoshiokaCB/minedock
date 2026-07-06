import AppKit

@MainActor
final class ApplicationTerminationRegistry {
    static let shared = ApplicationTerminationRegistry()

    weak var coordinator: AppCoordinator?

    private init() {}
}

@MainActor
public final class MinedockApplicationDelegate: NSObject, NSApplicationDelegate {
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator = ApplicationTerminationRegistry.shared.coordinator else {
            return .terminateNow
        }

        guard coordinator.requestApplicationTerminationConfirmation(
            onConfirmed: { sender.terminate(nil) }
        ) else {
            return .terminateCancel
        }

        return .terminateNow
    }
}
