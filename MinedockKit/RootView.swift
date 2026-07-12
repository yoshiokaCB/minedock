import SwiftUI

/// アプリのルートビュー（タスク 9.1）。
///
/// 実アプリの既定サービスから `AppCoordinator` を構築し、2 ペインシェルを表示する。
/// シェルは即時表示され、プロジェクト取得などの重い処理はサーバー選択を起点に
/// 非同期実行されるため、起動を 3 秒以内に保つ（要件 6.4）。
public struct RootView: View {
    @StateObject private var coordinator: AppCoordinator
    @ObservedObject private var aiSettingsController: AISettingsController

    @MainActor
    public init() {
        self.init(
            coordinator: AppCoordinator.makeDefault(),
            aiSettingsController: AIEnvironment.shared.settings
        )
    }

    init(
        coordinator: AppCoordinator,
        aiSettingsController: AISettingsController
    ) {
        _coordinator = StateObject(wrappedValue: coordinator)
        self.aiSettingsController = aiSettingsController
    }

    public var body: some View {
        AppShellView(coordinator: coordinator)
            .environmentObject(aiSettingsController)
            .background(WindowDiscardGateInstaller(coordinator: coordinator))
            .onAppear {
                ApplicationTerminationRegistry.shared.coordinator = coordinator
            }
    }
}
