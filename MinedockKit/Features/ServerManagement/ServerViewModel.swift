import Foundation
import Combine

/// サーバー登録フォームの入力値（値オブジェクト）。
///
/// View の入力を ViewModel へ渡すための DTO。API キーは保存成功時にのみ Keychain へ流す。
struct ServerDraft: Equatable {
    var name: String
    var urlString: String
    var apiKey: String
    var contentFormat: ContentFormat

    init(
        name: String = "",
        urlString: String = "",
        apiKey: String = "",
        contentFormat: ContentFormat = .markdown
    ) {
        self.name = name
        self.urlString = urlString
        self.apiKey = apiKey
        self.contentFormat = contentFormat
    }
}

/// サーバー登録・接続テスト・永続化・切替・削除の状態を管理する ViewModel（要件 1.1-1.6）。
///
/// View は表示専用とし、接続テスト → Keychain 保存 → ServerStore 永続化の調停は本型が担う。
/// 永続化は「接続テスト成功時のみ」実行し、Keychain 保存失敗時はロールバックして部分状態を残さない。
@MainActor
final class ServerViewModel: ObservableObject {
    /// 登録済みサーバー一覧（サイドバー表示用）。
    @Published private(set) var servers: [RedmineServer] = []
    /// 現在アクティブなサーバーの実行時コンテキスト（記法 + Keychain 由来 API キー）。
    @Published private(set) var activeContext: RedmineServerContext?
    /// 保存処理の進行状態（ローディング・エラー + 再試行を View へ集約）。
    @Published private(set) var saveState: LoadState<RedmineServer> = .idle
    /// 非 HTTPS URL などの非ブロッキング警告メッセージ。
    @Published private(set) var warning: String?

    private let redmineService: RedmineService
    private let keychainService: KeychainService
    private let serverStore: ServerStore
    private let cacheStore: CacheStore

    /// 再試行（`retrySave`）のために直近の保存対象ドラフトを保持する。
    private var pendingDraft: ServerDraft?

    init(
        redmineService: RedmineService,
        keychainService: KeychainService,
        serverStore: ServerStore,
        cacheStore: CacheStore
    ) {
        self.redmineService = redmineService
        self.keychainService = keychainService
        self.serverStore = serverStore
        self.cacheStore = cacheStore
        reloadServers()
    }

    // MARK: - 一覧

    /// ServerStore から最新のサーバー一覧を読み込み published 値へ反映する。
    func reloadServers() {
        servers = (try? serverStore.servers()) ?? []
    }

    // MARK: - 保存（要件 1.1, 1.2, 1.4, 1.5, 1.6）

    /// 入力ドラフトを保存する。接続テスト成功時のみ Keychain と ServerStore へ永続化する。
    func save(draft: ServerDraft) async {
        pendingDraft = draft
        saveState = .loading
        warning = nil

        // URL バリデーション。
        guard let url = URL(string: draft.urlString), url.scheme != nil, url.host != nil else {
            saveState = .error(.validation("URL の形式が正しくありません"))
            return
        }
        // 非 HTTPS は警告（保存はブロックしない）。
        if url.scheme?.lowercased() != "https" {
            warning = "HTTPS 以外の接続は安全ではありません: \(url.absoluteString)"
        }

        // 接続テストを保存前に必ず実行する。
        let result = await redmineService.testConnection(baseURL: url, apiKey: draft.apiKey)
        switch result {
        case .failure(let error):
            saveState = .error(error)
            return
        case .success:
            break
        }

        let server = RedmineServer(
            name: draft.name,
            baseURL: url,
            contentFormat: draft.contentFormat
        )

        // 先に ServerStore へ登録し、Keychain 保存失敗時はロールバックする。
        do {
            try serverStore.upsert(server)
        } catch {
            saveState = .error(normalize(error))
            return
        }

        do {
            try keychainService.storeAPIKey(draft.apiKey, for: server.id)
        } catch {
            // ロールバック: 部分状態（Keychain 無しの孤立サーバー）を残さない。
            try? serverStore.remove(server.id)
            reloadServers()
            saveState = .error(normalize(error))
            return
        }

        pendingDraft = nil
        reloadServers()
        saveState = .loaded(server)
    }

    /// 直近に失敗した保存を同じ入力で再試行する（要件 1.4）。
    func retrySave() async {
        guard let draft = pendingDraft else { return }
        await save(draft: draft)
    }

    // MARK: - 切替（要件 1.3, 1.5）

    /// 指定サーバーをアクティブにし、実行時コンテキストを構築・published する。
    func selectServer(_ serverId: ServerID) async {
        guard let server = servers.first(where: { $0.id == serverId }) else { return }
        let apiKey: String
        do {
            apiKey = try keychainService.apiKey(for: serverId) ?? ""
        } catch {
            saveState = .error(normalize(error))
            return
        }
        try? serverStore.setActive(serverId)
        activeContext = RedmineServerContext(server: server, apiKey: apiKey)
    }

    // MARK: - 削除（参照整合性: ServerStore・Keychain・CacheStore を連動削除）

    /// 指定サーバーを ServerStore・Keychain・キャッシュから連動削除する。
    func deleteServer(_ serverId: ServerID) async {
        try? serverStore.remove(serverId)
        try? keychainService.deleteAPIKey(for: serverId)
        await cacheStore.invalidateAll(serverId: serverId)

        if activeContext?.serverId == serverId {
            activeContext = nil
        }
        reloadServers()
    }

    // MARK: - 補助

    private func normalize(_ error: Error) -> AppError {
        if let appError = error as? AppError { return appError }
        return .unknown(error.localizedDescription)
    }
}
