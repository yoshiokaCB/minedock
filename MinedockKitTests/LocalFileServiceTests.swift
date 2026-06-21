import XCTest
@testable import MinedockKit

/// タスク 6.2: ローカルファイルツリー閲覧（要件 2.4）。
///
/// 一時ディレクトリを root に注入し、ディレクトリ列挙・ファイル/フォルダ判別・
/// 遅延サブディレクトリ列挙・存在しないパスの安全な扱いを検証する。
final class LocalFileServiceTests: XCTestCase {

    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory
            .appendingPathComponent("LocalFileServiceTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root, fm.fileExists(atPath: root.path) {
            try fm.removeItem(at: root)
        }
    }

    private func makeService() -> LocalFileService {
        DefaultLocalFileService(rootURL: root, fileManager: fm)
    }

    private func createFile(_ name: String, in directory: URL) throws {
        try "content".write(
            to: directory.appendingPathComponent(name),
            atomically: true,
            encoding: .utf8
        )
    }

    private func createDir(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - 2.4 ルート列挙 + ファイル/フォルダ判別

    func testListRootReturnsFilesAndFolders() throws {
        try createFile("readme.txt", in: root)
        _ = try createDir("docs", in: root)
        let service = makeService()

        let entries = try service.contents(of: service.root)

        let names = entries.map(\.name).sorted()
        XCTAssertEqual(names, ["docs", "readme.txt"])
        let docs = try XCTUnwrap(entries.first { $0.name == "docs" })
        XCTAssertTrue(docs.isDirectory)
        let readme = try XCTUnwrap(entries.first { $0.name == "readme.txt" })
        XCTAssertFalse(readme.isDirectory)
    }

    func testRootNodeReflectsInjectedRoot() {
        let service = makeService()
        XCTAssertTrue(service.root.isDirectory)
        XCTAssertEqual(service.root.url.standardizedFileURL, root.standardizedFileURL)
    }

    // MARK: - 2.4 サブディレクトリの遅延列挙

    func testListSubdirectoryLazily() throws {
        let docs = try createDir("docs", in: root)
        try createFile("guide.md", in: docs)
        _ = try createDir("images", in: docs)
        let service = makeService()

        let rootEntries = try service.contents(of: service.root)
        let docsNode = try XCTUnwrap(rootEntries.first { $0.name == "docs" })
        let docsEntries = try service.contents(of: docsNode)

        XCTAssertEqual(docsEntries.map(\.name).sorted(), ["guide.md", "images"])
    }

    // MARK: - 存在しない / ファイルを列挙しようとした場合

    func testListNonexistentDirectoryThrows() {
        let service = makeService()
        let ghost = LocalFileNode(
            url: root.appendingPathComponent("nope", isDirectory: true),
            isDirectory: true
        )

        XCTAssertThrowsError(try service.contents(of: ghost))
    }

    func testListFileNodeReturnsEmptyOrThrowsWithoutCrash() throws {
        try createFile("file.txt", in: root)
        let service = makeService()
        let entries = try service.contents(of: service.root)
        let fileNode = try XCTUnwrap(entries.first { $0.name == "file.txt" })

        // ファイルノードに対する列挙はクラッシュせず空を返す。
        let result = try service.contents(of: fileNode)
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - エントリは名前順（フォルダ優先）にソートされる

    func testEntriesAreSortedDirectoriesFirst() throws {
        try createFile("b.txt", in: root)
        try createFile("a.txt", in: root)
        _ = try createDir("zeta", in: root)
        let service = makeService()

        let entries = try service.contents(of: service.root)

        XCTAssertEqual(entries.map(\.name), ["zeta", "a.txt", "b.txt"])
    }
}
