import XCTest
@testable import MinedockKit

/// ai-input-assist タスク 1.2: AI 共通値型・エラー分類の検証。
final class AICommonTypesTests: XCTestCase {

    func testDefaultConfigurationIsOptInOff() {
        let configuration = AIConfiguration.default

        XCTAssertFalse(configuration.isEnabled)
        XCTAssertEqual(configuration.modelId, "")
        XCTAssertEqual(configuration.region, "ap-northeast-1")
        XCTAssertFalse(configuration.hasConsentedToExternalTransfer)
    }

    func testBedrockCredentialDescriptionMasksSecrets() {
        let credential = BedrockCredential(
            accessKeyId: "AKIAEXAMPLEACCESS",
            secretAccessKey: "very-secret-access-key",
            sessionToken: "temporary-session-token"
        )

        let descriptions = [credential.description, "\(credential)"]
        for description in descriptions {
            XCTAssertFalse(description.contains("AKIAEXAMPLEACCESS"))
            XCTAssertFalse(description.contains("very-secret-access-key"))
            XCTAssertFalse(description.contains("temporary-session-token"))
            XCTAssertTrue(description.contains("***"))
        }
    }

    func testAIErrorMessagesAreNonEmptyAndDistinctByCategory() {
        let messages = sampleErrors.map { AIErrorText.message(for: $0) }

        XCTAssertTrue(messages.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(messages).count, sampleErrors.count)
    }

    func testAIErrorRetryableClassificationMatchesSpecification() {
        let retryable: [AIError] = [
            .rateLimited,
            .timeout,
            .network("offline"),
            .server("service unavailable")
        ]
        let nonRetryable = sampleErrors.filter { error in
            !retryable.contains(error)
        }

        XCTAssertTrue(retryable.allSatisfy(AIErrorText.isRetryable))
        XCTAssertTrue(nonRetryable.allSatisfy { !AIErrorText.isRetryable($0) })
    }

    private var sampleErrors: [AIError] {
        [
            .disabled,
            .notConfigured,
            .authenticationFailed,
            .rateLimited,
            .timeout,
            .network("offline"),
            .invalidRequest("model not found"),
            .server("service unavailable"),
            .cancelled,
            .unknown("unexpected")
        ]
    }
}
