import XCTest
@testable import MinedockKit

final class DuplicateWarningViewStateTests: XCTestCase {
    func testConfidencePresentationUsesWarningSeverity() {
        let candidate = IssueSearchCandidate(
            id: 7,
            title: "Existing",
            excerpt: "Excerpt",
            isClosed: false,
            updatedOn: nil
        )

        let high = DuplicateWarningState(
            finding: DuplicateFinding(id: 7, confidence: .high, reason: "same"),
            candidate: candidate
        )
        XCTAssertEqual(high.confidenceText, "High confidence")
        XCTAssertEqual(high.confidenceTone, .danger)

        let medium = DuplicateWarningState(
            finding: DuplicateFinding(id: 7, confidence: .medium, reason: "similar"),
            candidate: candidate
        )
        XCTAssertEqual(medium.confidenceTone, .warning)
    }
}
