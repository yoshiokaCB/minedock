import Combine
import Foundation

/// AI 設定画面のフィードバック表示種別。
enum AISettingsFeedbackSeverity: Equatable {
    case info
    case warning
    case error
}

/// Bedrock 疎通確認の表示状態。
enum AISettingsVerifyState: Equatable {
    case idle
    case verifying
    case succeeded(String)
    case failed(String)

    var isVerifying: Bool {
        if case .verifying = self { return true }
        return false
    }
}

/// AI 設定フォームの状態と操作を管理する ViewModel。
@MainActor
final class AISettingsViewModel: ObservableObject {
    @Published var modelIdInput: String
    @Published var regionInput: String
    @Published var accessKeyIdInput: String
    @Published var secretAccessKeyInput: String
    @Published var sessionTokenInput: String
    @Published private(set) var verifyState: AISettingsVerifyState = .idle
    @Published private(set) var feedbackMessage: String?
    @Published private(set) var feedbackSeverity: AISettingsFeedbackSeverity = .info
    @Published var isConsentDialogPresented: Bool = false
    @Published private(set) var isEnabled: Bool
    @Published private(set) var hasCredential: Bool

    private let settingsController: AISettingsController
    private let aiService: AIService
    private var controllerCancellables: Set<AnyCancellable> = []

    init(
        settingsController: AISettingsController,
        aiService: AIService
    ) {
        self.settingsController = settingsController
        self.aiService = aiService

        let configuration = settingsController.configuration
        self.modelIdInput = configuration.modelId
        self.regionInput = configuration.region
        self.accessKeyIdInput = ""
        self.secretAccessKeyInput = ""
        self.sessionTokenInput = ""
        self.isEnabled = configuration.isEnabled
        self.hasCredential = settingsController.hasCredential

        settingsController.$configuration
            .sink { [weak self] configuration in
                self?.apply(configuration: configuration)
            }
            .store(in: &controllerCancellables)

        settingsController.$hasCredential
            .sink { [weak self] hasCredential in
                self?.hasCredential = hasCredential
            }
            .store(in: &controllerCancellables)
    }

    var isCredentialSaveEnabled: Bool {
        !trimmed(accessKeyIdInput).isEmpty && !trimmed(secretAccessKeyInput).isEmpty
    }

    var isModelAndRegionSaveEnabled: Bool {
        !trimmed(modelIdInput).isEmpty && !trimmed(regionInput).isEmpty
    }

    /// トグル操作を controller へ委譲し、拒否理由や同意要求を View 状態へ変換する。
    func toggleEnabled(_ enabled: Bool) {
        let result = settingsController.setEnabled(enabled)
        switch result {
        case .success:
            syncFromController()
            setFeedback(
                enabled ? "AI 入力支援を有効にしました。" : "AI 入力支援を無効にしました。",
                severity: .info
            )
        case .failure(.credentialRequired):
            syncFromController()
            setFeedback("認証情報の設定が必要です。", severity: .warning)
        case .failure(.consentRequired):
            syncFromController()
            isConsentDialogPresented = true
            setFeedback("AI 入力支援を有効にするには外部送信への同意が必要です。", severity: .info)
        case .failure(.persistence(let message)):
            syncFromController()
            setFeedback("AI 設定の保存に失敗しました: \(message)", severity: .error)
        }
    }

    /// 外部送信同意の承諾後に、同意記録と有効化を一括で実行する。
    func confirmConsent() {
        isConsentDialogPresented = false
        let result = settingsController.recordConsentAndEnable()
        switch result {
        case .success:
            syncFromController()
            setFeedback("外部送信への同意を記録し、AI 入力支援を有効にしました。", severity: .info)
        case .failure(.credentialRequired):
            syncFromController()
            setFeedback("認証情報の設定が必要です。", severity: .warning)
        case .failure(.consentRequired):
            syncFromController()
            setFeedback("AI 入力支援を有効にするには外部送信への同意が必要です。", severity: .info)
        case .failure(.persistence(let message)):
            syncFromController()
            setFeedback("AI 設定の保存に失敗しました: \(message)", severity: .error)
        }
    }

    /// 入力された認証情報を保存する。保存済み秘密情報はフォームに残さない。
    func saveCredential() {
        guard isCredentialSaveEnabled else {
            setFeedback("アクセスキー ID とシークレットアクセスキーを入力してください。", severity: .warning)
            return
        }

        let wasCredentialConfigured = hasCredential
        let credential = BedrockCredential(
            accessKeyId: trimmed(accessKeyIdInput),
            secretAccessKey: trimmed(secretAccessKeyInput),
            sessionToken: optionalTrimmed(sessionTokenInput)
        )
        let result = settingsController.saveCredential(credential)
        switch result {
        case .success:
            accessKeyIdInput = ""
            secretAccessKeyInput = ""
            sessionTokenInput = ""
            syncFromController(updateModelInputs: false)
            setFeedback(
                wasCredentialConfigured ? "認証情報を更新しました。" : "認証情報を保存しました。",
                severity: .info
            )
        case .failure(.persistence(let message)):
            syncFromController()
            setFeedback("認証情報の保存に失敗しました: \(message)", severity: .error)
        case .failure(.credentialRequired), .failure(.consentRequired):
            syncFromController()
            setFeedback("認証情報の設定を確認してください。", severity: .warning)
        }
    }

    /// 保存済み認証情報を削除する。AI 有効中は controller が自動で OFF にする。
    func deleteCredential() {
        let wasEnabled = isEnabled
        let result = settingsController.deleteCredential()
        switch result {
        case .success:
            accessKeyIdInput = ""
            secretAccessKeyInput = ""
            sessionTokenInput = ""
            syncFromController()
            let message = wasEnabled
                ? "認証情報を削除しました。AI 入力支援は自動で無効になりました。"
                : "認証情報を削除しました。"
            setFeedback(message, severity: .info)
        case .failure(.persistence(let message)):
            syncFromController()
            setFeedback("認証情報の削除に失敗しました: \(message)", severity: .error)
        case .failure(.credentialRequired), .failure(.consentRequired):
            syncFromController()
            setFeedback("認証情報の状態を確認してください。", severity: .warning)
        }
    }

    /// モデル ID とリージョンを保存する。
    func saveModelAndRegion() {
        guard isModelAndRegionSaveEnabled else {
            setFeedback("モデル ID とリージョンを入力してください。", severity: .warning)
            return
        }

        let result = settingsController.update(
            modelId: trimmed(modelIdInput),
            region: trimmed(regionInput)
        )
        switch result {
        case .success:
            syncFromController()
            setFeedback("モデル ID とリージョンを保存しました。", severity: .info)
        case .failure(.persistence(let message)):
            syncFromController()
            setFeedback("AI 設定の保存に失敗しました: \(message)", severity: .error)
        case .failure(.credentialRequired), .failure(.consentRequired):
            syncFromController()
            setFeedback("AI 設定を確認してください。", severity: .warning)
        }
    }

    /// 保存前のフォーム入力値だけから BedrockConnection を作り、疎通確認する。
    func verifyConnection() async {
        verifyState = .verifying
        let connection = BedrockConnection(
            credential: BedrockCredential(
                accessKeyId: trimmed(accessKeyIdInput),
                secretAccessKey: trimmed(secretAccessKeyInput),
                sessionToken: optionalTrimmed(sessionTokenInput)
            ),
            region: trimmed(regionInput),
            modelId: trimmed(modelIdInput)
        )

        let result = await aiService.verifyConnection(connection)
        switch result {
        case .success:
            let message = "疎通確認に成功しました。"
            verifyState = .succeeded(message)
            setFeedback(message, severity: .info)
        case .failure(let error):
            let message = "疎通確認に失敗しました。\(AIErrorText.message(for: error))"
            verifyState = .failed(message)
            setFeedback(message, severity: .error)
        }
    }

    private func apply(configuration: AIConfiguration) {
        isEnabled = configuration.isEnabled
        modelIdInput = configuration.modelId
        regionInput = configuration.region
    }

    private func syncFromController(updateModelInputs: Bool = true) {
        isEnabled = settingsController.configuration.isEnabled
        hasCredential = settingsController.hasCredential
        if updateModelInputs {
            modelIdInput = settingsController.configuration.modelId
            regionInput = settingsController.configuration.region
        }
    }

    private func setFeedback(_ message: String, severity: AISettingsFeedbackSeverity) {
        feedbackMessage = message
        feedbackSeverity = severity
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func optionalTrimmed(_ value: String) -> String? {
        let value = trimmed(value)
        return value.isEmpty ? nil : value
    }
}
