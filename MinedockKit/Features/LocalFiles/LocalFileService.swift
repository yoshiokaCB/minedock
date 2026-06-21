import Foundation

/// ローカルファイルツリーの 1 ノード（ファイルまたはディレクトリ）。
///
/// 閲覧専用。`url` の実体と `isDirectory` を保持し、ツリーの遅延展開に用いる。
struct LocalFileNode: Identifiable, Equatable {
    let url: URL
    let isDirectory: Bool

    /// ファイルシステムパスを安定識別子とする。
    var id: String { url.standardizedFileURL.path }

    /// 表示名（最終パスコンポーネント）。
    var name: String { url.lastPathComponent }

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }
}

/// ローカルファイルシステムをブラウズする Service（要件 2.4）。
///
/// 閲覧専用・ディレクトリ単位の遅延列挙。テスト容易性のため root と `FileManager` を注入する。
protocol LocalFileService {
    /// ブラウズの起点ノード。
    var root: LocalFileNode { get }
    /// 指定ディレクトリノード直下のファイル/フォルダを列挙する（フォルダ優先・名前順）。
    func contents(of node: LocalFileNode) throws -> [LocalFileNode]
}

/// `FileManager` ベースの既定実装。
struct DefaultLocalFileService: LocalFileService {
    let root: LocalFileNode
    private let fileManager: FileManager

    init(rootURL: URL, fileManager: FileManager = .default) {
        self.root = LocalFileNode(url: rootURL, isDirectory: true)
        self.fileManager = fileManager
    }

    /// ユーザーのホームディレクトリを起点に構築する簡易イニシャライザ。
    init(fileManager: FileManager = .default) {
        self.init(rootURL: fileManager.homeDirectoryForCurrentUser, fileManager: fileManager)
    }

    func contents(of node: LocalFileNode) throws -> [LocalFileNode] {
        // ファイルノードに対する列挙はクラッシュさせず空を返す（閲覧専用の安全側）。
        guard node.isDirectory else { return [] }

        let urls = try fileManager.contentsOfDirectory(
            at: node.url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let nodes = urls.map { url -> LocalFileNode in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            return LocalFileNode(url: url, isDirectory: isDirectory)
        }

        // フォルダを先に、その中を名前順（大文字小文字無視）に並べる。
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
