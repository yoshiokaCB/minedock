import Foundation
import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 2.6: Bedrock エラー分類の検証。
final class BedrockErrorMapperTests: XCTestCase {
    func testMapsAuthenticationFailures() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "AccessDeniedException", message: "denied"),
            .authenticationFailed
        )
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "UnrecognizedClientException", message: "bad token"),
            .authenticationFailed
        )
    }

    func testMapsRateLimit() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "ThrottlingException", message: "slow down"),
            .rateLimited
        )
    }

    func testMapsTimeouts() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "ModelTimeoutException", message: "model timed out"),
            .timeout
        )
        XCTAssertEqual(BedrockErrorMapper.map(URLError(.timedOut)), .timeout)
    }

    func testMapsInvalidRequests() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "ValidationException", message: "bad model"),
            .invalidRequest("bad model")
        )
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "ResourceNotFoundException", message: "missing model"),
            .invalidRequest("missing model")
        )
    }

    func testMapsServerFailures() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "ServiceUnavailableException", message: "down"),
            .server("down")
        )
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "InternalServerException", message: "failed"),
            .server("failed")
        )
    }

    func testMapsNetworkFailures() {
        let mapped = BedrockErrorMapper.map(URLError(.cannotFindHost))

        guard case .network(let detail) = mapped else {
            XCTFail("Expected network, got \(mapped)")
            return
        }
        XCTAssertFalse(detail.isEmpty)

        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "NetworkingError", message: "connection refused"),
            .network("connection refused")
        )
    }

    func testMapsCancellation() {
        XCTAssertEqual(BedrockErrorMapper.map(CancellationError()), .cancelled)
        XCTAssertEqual(
            BedrockErrorMapper.map(
                NSError(domain: "Example", code: 1),
                isCancellationRequested: true
            ),
            .cancelled
        )
    }

    func testMapsUnknownErrors() {
        XCTAssertEqual(
            BedrockErrorMapper.map(errorType: "UnexpectedError", message: "mystery"),
            .unknown("mystery")
        )
    }
}
