import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.4: 下書き出力パーサの検証。
final class IssueDraftProposalParserTests: XCTestCase {
    func testParsesSubjectSeparatorAndDescription() {
        let text = """
        件名: ログインできない
        ---
        背景:
        一部ユーザーがログインできない。

        やること:
        認証ログを確認する。
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "ログインできない")
        XCTAssertEqual(
            proposal.description,
            """
            背景:
            一部ユーザーがログインできない。

            やること:
            認証ログを確認する。
            """
        )
    }

    func testFallsBackWhenSubjectPrefixIsMissing() {
        let text = """
        ログインできない
        ---
        本文
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "")
        XCTAssertEqual(proposal.description, text)
    }

    func testFallsBackWhenSubjectValueIsEmpty() {
        let text = """
        件名:
        ---
        本文
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "")
        XCTAssertEqual(proposal.description, text)
    }

    func testFallsBackWhenSeparatorIsMissing() {
        let text = """
        件名: ログインできない
        本文
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "")
        XCTAssertEqual(proposal.description, text)
    }

    func testFallsBackWhenSeparatorAppearsMultipleTimes() {
        let text = """
        件名: ログインできない
        ---
        本文
        ---
        追加本文
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "")
        XCTAssertEqual(proposal.description, text)
    }

    func testFallsBackWhenSeparatorIsNotSecondLine() {
        let text = """
        件名: ログインできない

        ---
        本文
        """

        let proposal = IssueDraftProposalParser.parse(text)

        XCTAssertEqual(proposal.subject, "")
        XCTAssertEqual(proposal.description, text)
    }
}
