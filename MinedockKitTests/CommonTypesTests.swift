import XCTest
@testable import MinedockKit

/// タスク 1.2: 共通エラー型・ロード状態の検証。
final class CommonTypesTests: XCTestCase {

    // MARK: - AppError equality

    func testAppErrorSimpleCasesAreEqual() {
        XCTAssertEqual(AppError.unauthorized, AppError.unauthorized)
        XCTAssertEqual(AppError.notFound, AppError.notFound)
    }

    func testAppErrorAssociatedValuesParticipateInEquality() {
        XCTAssertEqual(AppError.validation("bad"), AppError.validation("bad"))
        XCTAssertNotEqual(AppError.validation("bad"), AppError.validation("other"))
        XCTAssertEqual(AppError.unsupported("old server"), AppError.unsupported("old server"))
        XCTAssertNotEqual(AppError.unsupported("old server"), AppError.unsupported("other"))
        XCTAssertEqual(AppError.server(500), AppError.server(500))
        XCTAssertNotEqual(AppError.server(500), AppError.server(503))
    }

    func testAppErrorDifferentCasesAreNotEqual() {
        XCTAssertNotEqual(AppError.unauthorized, AppError.notFound)
        XCTAssertNotEqual(AppError.network("x"), AppError.decoding("x"))
    }

    // MARK: - LoadState

    func testLoadStateLoadedHoldsValue() {
        let state = LoadState<Int>.loaded(42)
        if case let .loaded(value) = state {
            XCTAssertEqual(value, 42)
        } else {
            XCTFail("expected .loaded")
        }
    }

    func testLoadStateConvenienceFlags() {
        XCTAssertTrue(LoadState<Int>.idle.isIdle)
        XCTAssertTrue(LoadState<Int>.loading.isLoading)
        XCTAssertEqual(LoadState<Int>.loaded(7).value, 7)
        XCTAssertNil(LoadState<Int>.loading.value)
        XCTAssertEqual(LoadState<Int>.error(.unauthorized).error, .unauthorized)
        XCTAssertNil(LoadState<Int>.loaded(7).error)
    }

    func testLoadStateEquatableWhenValueEquatable() {
        XCTAssertEqual(LoadState<Int>.loaded(1), LoadState<Int>.loaded(1))
        XCTAssertNotEqual(LoadState<Int>.loaded(1), LoadState<Int>.loaded(2))
        XCTAssertEqual(LoadState<Int>.error(.notFound), LoadState<Int>.error(.notFound))
        XCTAssertNotEqual(LoadState<Int>.idle, LoadState<Int>.loading)
    }

    // MARK: - SaveState

    func testSaveStateSavingTransitionRejectsReentry() {
        var state = SaveState.idle

        XCTAssertTrue(state.beginSaving())
        XCTAssertEqual(state, .saving)
        XCTAssertTrue(state.isSaving)
        XCTAssertFalse(state.beginSaving())
        XCTAssertEqual(state, .saving)
    }

    func testSaveStateCanRecoverFromFailureByRetrying() {
        var state = SaveState.saving

        state.fail(.network("timeout"))

        XCTAssertEqual(state.error, .network("timeout"))
        XCTAssertFalse(state.isSaving)
        XCTAssertTrue(state.beginSaving())
        XCTAssertEqual(state, .saving)
    }

    func testSaveStateFinishReturnsToIdle() {
        var state = SaveState.saving

        state.finishSaving()

        XCTAssertEqual(state, .idle)
        XCTAssertNil(state.error)
    }
}
