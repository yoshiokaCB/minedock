import XCTest
@testable import MinedockKit

/// タスク 10.3（パフォーマンス）: 大量チケット一覧のスループット検証（要件 6.1, 6.3）。
///
/// UI（仮想スクロール）自体は XCUITest 側で扱うが、ヘッドレス環境でも実行可能な
/// ロジック層のスループット（DTO→ドメイン変換 + ページ集約 + サービス取得）を
/// `measure {}` でベンチマークし、大量データ経路が破綻しないことを担保する。
final class IssueListPerformanceTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - マッパーのスループット（大量 DTO → ドメイン変換）

    /// 5,000 件規模の DTO ページをドメインへ変換するコストを測定する。
    func testLargeIssuePageMappingThroughput() {
        let dtos = (0..<5_000).map { id in
            IssueDTO(
                id: id,
                subject: "Issue \(id)",
                description: "Body \(id)",
                status: RedmineNamedReferenceDTO(id: 1, name: "New"),
                assignedTo: RedmineNamedReferenceDTO(id: 7, name: "Alice"),
                priority: RedmineNamedReferenceDTO(id: 4, name: "High"),
                dueDate: nil,
                journals: nil
            )
        }
        let page = Page(items: dtos, offset: 0, limit: 5_000, totalCount: 5_000)

        measure {
            let domain = RedmineMapper.issues(from: page)
            XCTAssertEqual(domain.items.count, 5_000)
        }
    }

    // MARK: - サービス経由のページ取得スループット

    /// MockURLProtocol で 100 件ページを返し、サービス取得→変換→（キャッシュ格納）の
    /// 一連のスループットを測定する。ネットワーク経路を含めても破綻しないことを確認する。
    func testServiceIssueFetchThroughput() {
        // 100 件のチケットを 1 ページで返す。
        let items = (0..<100).map { #"{"id":\#($0),"subject":"S\#($0)"}"# }.joined(separator: ",")
        let body = #"{"issues":[\#(items)],"total_count":100,"offset":0,"limit":100}"#

        measure {
            MockURLProtocol.reset()
            MockURLProtocol.handler = { _ in (200, Data(body.utf8)) }
            let factory = DefaultRedmineAPIClientFactory(session: MockURLProtocol.makeSession())
            // キャッシュヒットでスキップされないよう、毎回新規サービス + 新規 serverId を使う。
            let service = DefaultRedmineService(clientFactory: factory, cache: InMemoryCacheStore())
            let ctx = RedmineServerContext.stub(serverId: ServerID())

            let expectation = expectation(description: "fetch")
            Task {
                let result = await service.loadIssues(ctx, filter: IssueFilter(), page: PageRequest(offset: 0, limit: 100))
                if case .success(let page) = result {
                    XCTAssertEqual(page.items.count, 100)
                } else {
                    XCTFail("success を期待")
                }
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 5)
        }
    }
}
