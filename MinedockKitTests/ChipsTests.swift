import XCTest
@testable import MinedockKit

/// StatusChip / PriorityChip のトーン解決と表示テキスト契約を検証する。
final class ChipsTests: XCTestCase {

    func testStatusToneResolverClosedStatusTakesPrecedence() {
        let status = IssueStatus(id: 1, name: "Urgent", isClosed: true)

        XCTAssertEqual(ChipToneResolver.tone(for: status), .neutral)
    }

    func testStatusToneResolverFallsBackToNeutralForOpenCustomStatus() {
        let status = IssueStatus(id: 2, name: "In Progress", isClosed: false)

        XCTAssertEqual(ChipToneResolver.tone(for: status), .neutral)
    }

    func testPriorityToneResolverMapsLowNamesToSuccess() {
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "低"), .success)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "Low"), .success)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: " low "), .success)
    }

    func testPriorityToneResolverMapsNormalNamesToNeutral() {
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "通常"), .neutral)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "Normal"), .neutral)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "NORMAL"), .neutral)
    }

    func testPriorityToneResolverMapsHighNamesToWarning() {
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "高"), .warning)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "High"), .warning)
    }

    func testPriorityToneResolverMapsUrgentAndImmediateNamesToDanger() {
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "急いで"), .danger)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "Urgent"), .danger)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "今すぐ"), .danger)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "Immediate"), .danger)
    }

    func testPriorityToneResolverFallsBackToNeutralForUnknownName() {
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: "Blocker"), .neutral)
        XCTAssertEqual(ChipToneResolver.tone(forPriorityName: ""), .neutral)
    }

    @MainActor
    func testStatusChipForwardsStatusNameAndResolvedToneToChipView() {
        let status = IssueStatus(id: 3, name: "新規", isClosed: false)
        let chip = StatusChip(status: status)
        let body = chip.body

        XCTAssertEqual(body.text, "新規")
        XCTAssertNil(body.systemImage)
        XCTAssertEqual(body.tone, .neutral)
    }

    @MainActor
    func testPriorityChipForwardsPriorityNameAndResolvedToneToChipView() {
        let chip = PriorityChip(name: "High")
        let body = chip.body

        XCTAssertEqual(body.text, "High")
        XCTAssertNil(body.systemImage)
        XCTAssertEqual(body.tone, .warning)
    }

    func testChipViewStoresDisplayTextForTextRendering() {
        let chip = ChipView(text: "Alice", systemImage: "person", tone: .accent)

        XCTAssertEqual(chip.text, "Alice")
        XCTAssertEqual(chip.systemImage, "person")
        XCTAssertEqual(chip.tone, .accent)
    }
}
