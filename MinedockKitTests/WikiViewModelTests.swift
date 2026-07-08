import XCTest
@testable import MinedockKit

/// タスク 8.1-8.2: Wiki ページ表示/メタ情報・記法レンダリング・内部リンクナビゲーションの検証
/// （要件 4.1-4.4）。
///
/// すべて注入したスタブ `RedmineService` と記録用 `ContentRenderer` で副作用を分離する。
@MainActor
final class WikiViewModelTests: XCTestCase {

    private func makeViewModel(
        service: StubWikiRedmineService = StubWikiRedmineService(),
        renderer: RecordingContentRenderer = RecordingContentRenderer(),
        theme: AppTheme = .light,
        context: RedmineServerContext = .stub()
    ) -> WikiViewModel {
        let vm = WikiViewModel(redmineService: service, contentRenderer: renderer, theme: theme)
        vm.activate(context: context)
        return vm
    }

    private func page(_ title: String, text: String = "Body") -> WikiPage {
        WikiPage(
            title: title,
            text: text,
            updatedOn: Date(timeIntervalSince1970: 1_700_000_000),
            author: "Alice"
        )
    }

    // MARK: - 4.1 / 4.3 ページ表示と本文レンダリング + メタ情報

    func testLoadWikiPageRendersBodyAndExposesMetadata() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home", text: "Hello"))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(
            service: service,
            renderer: renderer,
            theme: .dark,
            context: .stub(contentFormat: .markdown)
        )

        await vm.load(projectId: "proj", title: "Home")

        XCTAssertEqual(service.loadWikiPageArguments.map(\.title), ["Home"])
        XCTAssertEqual(service.loadWikiPageArguments.first?.projectId, "proj")

        let loaded = vm.state.value
        XCTAssertEqual(loaded?.page.title, "Home")
        XCTAssertEqual(loaded?.page.author, "Alice")
        XCTAssertEqual(loaded?.page.updatedOn, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNotNil(loaded?.renderedBody)

        // 本文はサーバーの記法種別 + テーマでレンダリングされる。
        XCTAssertEqual(renderer.calls, [.init(raw: "Hello", format: .markdown, theme: .dark)])
    }

    func testLoadWikiPageUsesTextileForTextileServer() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home"))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(
            service: service,
            renderer: renderer,
            context: .stub(contentFormat: .textile)
        )

        await vm.load(projectId: "proj", title: "Home")

        XCTAssertTrue(renderer.calls.allSatisfy { $0.format == .textile })
        if case .html = vm.state.value?.renderedBody.content {} else {
            XCTFail("textile は html 描画になるべき")
        }
    }

    // MARK: - 4.4 取得失敗 → エラー + 再読み込み

    func testLoadFailureSetsErrorState() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .failure(.network("timeout"))
        let vm = makeViewModel(service: service)

        await vm.load(projectId: "proj", title: "Home")

        XCTAssertEqual(vm.state.error, .network("timeout"))
        XCTAssertNil(vm.state.value)
    }

    func testReloadRecoversAfterFailure() async {
        let service = StubWikiRedmineService()
        service.queuedResults["Home"] = [
            .failure(.network("timeout")),
            .success(page("Home", text: "Recovered"))
        ]
        let vm = makeViewModel(service: service)
        await vm.load(projectId: "proj", title: "Home")
        XCTAssertNotNil(vm.state.error)

        await vm.reload()

        XCTAssertEqual(vm.state.value?.page.text, "Recovered")
        XCTAssertEqual(service.loadWikiPageArguments.map(\.title), ["Home", "Home"])
    }

    // MARK: - 4.2 内部リンクナビゲーション

    func testNavigateToInternalWikiLinkLoadsTargetPage() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home"))
        service.wikiPageResults["Installation_Guide"] = .success(page("Installation_Guide", text: "Steps"))
        let vm = makeViewModel(
            service: service,
            context: .stub(baseURL: URL(string: "https://redmine.example.com")!)
        )
        await vm.load(projectId: "proj", title: "Home")

        let link = TextileLinkNavigation(
            url: URL(string: "https://redmine.example.com/projects/proj/wiki/Installation_Guide")!
        )
        vm.navigate(to: link)
        await vm.waitForPendingNavigation()

        XCTAssertEqual(service.loadWikiPageArguments.map(\.title), ["Home", "Installation_Guide"])
        XCTAssertEqual(vm.state.value?.page.title, "Installation_Guide")
        XCTAssertEqual(vm.state.value?.page.text, "Steps")
    }

    func testNavigateIgnoresExternalLink() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home"))
        let vm = makeViewModel(service: service)
        await vm.load(projectId: "proj", title: "Home")

        let external = TextileLinkNavigation(url: URL(string: "https://example.org/external")!)
        vm.navigate(to: external)
        await vm.waitForPendingNavigation()

        // 外部リンクは Wiki ページ取得を発生させない。
        XCTAssertEqual(service.loadWikiPageArguments.map(\.title), ["Home"])
    }

    // MARK: - 5.3 テーマ変更で再描画

    func testUpdateThemeReRendersLoadedPage() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home", text: "Hello"))
        let renderer = RecordingContentRenderer()
        let vm = makeViewModel(
            service: service,
            renderer: renderer,
            theme: .light,
            context: .stub(contentFormat: .markdown)
        )
        await vm.load(projectId: "proj", title: "Home")
        XCTAssertEqual(renderer.calls.last?.theme, .light)

        vm.updateTheme(.dark)

        XCTAssertEqual(renderer.calls.count, 2)
        XCTAssertEqual(renderer.calls.last, .init(raw: "Hello", format: .markdown, theme: .dark))
    }

    func testUpdateThemeReRendersTextileHTMLWithDarkPalette() async {
        let service = StubWikiRedmineService()
        service.wikiPageResults["Home"] = .success(page("Home", text: "h1. Hello\n\n\"Link\":https://example.com"))
        let vm = WikiViewModel(redmineService: service, contentRenderer: TextileRenderer(), theme: .light)
        vm.activate(context: .stub(contentFormat: .textile))

        await vm.load(projectId: "proj", title: "Home")
        vm.updateTheme(.dark)

        guard case let .html(html)? = vm.state.value?.renderedBody.content else {
            return XCTFail("textile は html 描画になるべき")
        }

        let palette = DesignTokens.webPalette(for: .dark)
        XCTAssertTrue(html.contains(palette.text), "テーマ切替後の本文色はダークパレットを含むべき")
        XCTAssertTrue(html.contains(palette.heading), "テーマ切替後の見出し色はダークパレットを含むべき")
        XCTAssertTrue(html.contains(palette.link), "テーマ切替後のリンク色はダークパレットを含むべき")
    }
}
