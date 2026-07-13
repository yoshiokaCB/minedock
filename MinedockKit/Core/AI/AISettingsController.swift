import Combine
import Foundation

enum AISettingsError: Error, Equatable {
    case credentialRequired
    case consentRequired
    case persistence(String)
}

@MainActor
final class AISettingsController: ObservableObject {
    @Published private(set) var configuration: AIConfiguration
    @Published private(set) var hasCredential: Bool

    private let configurationStore: AIConfigurationStore
    private let credentialStore: AICredentialStore
    private let aiService: AIService

    var isEnabled: Bool { configuration.isEnabled }

    init(
        configurationStore: AIConfigurationStore,
        credentialStore: AICredentialStore,
        aiService: AIService
    ) {
        self.configurationStore = configurationStore
        self.credentialStore = credentialStore
        self.aiService = aiService

        let credentialExists = Self.credentialExists(in: credentialStore)
        var loadedConfiguration = configurationStore.load()
        if loadedConfiguration.isEnabled && !credentialExists {
            loadedConfiguration.isEnabled = false
            try? configurationStore.save(loadedConfiguration)
        }

        self.configuration = loadedConfiguration
        self.hasCredential = credentialExists
    }

    /// ON は認証情報と外部送信同意を必須にする。OFF は進行中リクエストを中断する。
    func setEnabled(_ enabled: Bool) -> Result<Void, AISettingsError> {
        if enabled {
            return enableWithExistingConsent()
        }

        Task { await aiService.cancelAll() }
        guard configuration.isEnabled else {
            return .success(())
        }

        var updated = configuration
        updated.isEnabled = false
        return saveAndPublish(updated)
    }

    /// 初回同意ダイアログの承諾後に、同意状態を保存して有効化する。
    func recordConsentAndEnable() -> Result<Void, AISettingsError> {
        switch refreshCredentialState() {
        case .success(true):
            var updated = configuration
            updated.hasConsentedToExternalTransfer = true
            updated.isEnabled = true
            return saveAndPublish(updated)
        case .success(false):
            return .failure(.credentialRequired)
        case .failure(let error):
            return .failure(error)
        }
    }

    func saveCredential(_ credential: BedrockCredential) -> Result<Void, AISettingsError> {
        do {
            try credentialStore.store(credential)
            hasCredential = true
            return .success(())
        } catch {
            return .failure(.persistence(Self.persistenceMessage(error)))
        }
    }

    /// 認証情報削除後は、保存に失敗しても公開状態の `isEnabled ⇒ hasCredential` を維持する。
    func deleteCredential() -> Result<Void, AISettingsError> {
        do {
            try credentialStore.delete()
        } catch {
            return .failure(.persistence(Self.persistenceMessage(error)))
        }

        hasCredential = false
        Task { await aiService.cancelAll() }

        guard configuration.isEnabled else {
            return .success(())
        }

        var updated = configuration
        updated.isEnabled = false
        do {
            try configurationStore.save(updated)
            configuration = updated
            return .success(())
        } catch {
            configuration = updated
            return .failure(.persistence(Self.persistenceMessage(error)))
        }
    }

    func update(modelId: String, region: String) -> Result<Void, AISettingsError> {
        var updated = configuration
        updated.modelId = modelId
        updated.region = region
        return saveAndPublish(updated)
    }

    /// 保存済み認証情報の読み出し。疎通確認がフォーム未入力時に
    /// 保存済み値へフォールバックするための経路で、UI へ再表示してはならない。
    func storedCredential() -> Result<BedrockCredential?, AISettingsError> {
        do {
            return .success(try credentialStore.credential())
        } catch {
            return .failure(.persistence(Self.persistenceMessage(error)))
        }
    }

    private func enableWithExistingConsent() -> Result<Void, AISettingsError> {
        switch refreshCredentialState() {
        case .success(true):
            guard configuration.hasConsentedToExternalTransfer else {
                return .failure(.consentRequired)
            }

            guard !configuration.isEnabled else {
                return .success(())
            }

            var updated = configuration
            updated.isEnabled = true
            return saveAndPublish(updated)
        case .success(false):
            return .failure(.credentialRequired)
        case .failure(let error):
            return .failure(error)
        }
    }

    private func refreshCredentialState() -> Result<Bool, AISettingsError> {
        do {
            let exists = try credentialStore.credential() != nil
            hasCredential = exists
            if configuration.isEnabled && !exists {
                var updated = configuration
                updated.isEnabled = false
                configuration = updated
                try? configurationStore.save(updated)
            }
            return .success(exists)
        } catch {
            return .failure(.persistence(Self.persistenceMessage(error)))
        }
    }

    private func saveAndPublish(_ updatedConfiguration: AIConfiguration) -> Result<Void, AISettingsError> {
        var safeConfiguration = updatedConfiguration
        if safeConfiguration.isEnabled && !hasCredential {
            safeConfiguration.isEnabled = false
        }

        do {
            try configurationStore.save(safeConfiguration)
            configuration = safeConfiguration
            return .success(())
        } catch {
            return .failure(.persistence(Self.persistenceMessage(error)))
        }
    }

    private static func credentialExists(in credentialStore: AICredentialStore) -> Bool {
        (try? credentialStore.credential()) != nil
    }

    private static func persistenceMessage(_ error: Error) -> String {
        String(describing: error)
    }
}
