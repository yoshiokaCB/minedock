import Foundation

protocol BedrockStreamingClient: Sendable {
    /// タスクをストリーミング実行する。SDK 型は境界外へ露出しない。
    func streamText(
        _ task: AITask,
        connection: BedrockConnection
    ) async throws -> AsyncThrowingStream<String, Error>

    /// 疎通確認（最小 Converse）。成功なら return、失敗は AIError を throw。
    func verify(connection: BedrockConnection) async throws
}

enum BedrockErrorMapper {
    static func map(_ error: Error, isCancellationRequested: Bool = false) -> AIError {
        if isCancellationRequested || error is CancellationError {
            return .cancelled
        }

        if let aiError = error as? AIError {
            return aiError
        }

        if let urlError = error as? URLError {
            return map(urlError)
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return map(URLError(URLError.Code(rawValue: nsError.code)))
        }

        return map(
            errorType: String(reflecting: type(of: error)),
            message: String(describing: error)
        )
    }

    static func map(errorType: String, message: String? = nil) -> AIError {
        let haystack = "\(errorType) \(message ?? "")"
        let normalized = haystack
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")

        if normalized.contains("accessdenied")
            || normalized.contains("unrecognizedclient")
            || normalized.contains("signaturedoesnotmatch")
            || normalized.contains("invalidsignature")
        {
            return .authenticationFailed
        }

        if normalized.contains("throttling") || normalized.contains("toomanyrequests") {
            return .rateLimited
        }

        if normalized.contains("modeltimeout")
            || normalized.contains("requesttimeout")
            || normalized.contains("timedout")
            || normalized.contains("timeout")
        {
            return .timeout
        }

        if normalized.contains("validation") || normalized.contains("resourcenotfound") {
            return .invalidRequest(detail(errorType: errorType, message: message))
        }

        if normalized.contains("serviceunavailable")
            || normalized.contains("internalserver")
            || normalized.contains("internalfailure")
        {
            return .server(detail(errorType: errorType, message: message))
        }

        if normalized.contains("notconnected")
            || normalized.contains("cannotconnect")
            || normalized.contains("couldnotconnect")
            || normalized.contains("cannotfindhost")
            || normalized.contains("dnserror")
            || normalized.contains("dnslookup")
            || normalized.contains("networkconnectionlost")
            || normalized.contains("connectionrefused")
            || normalized.contains("connectionreset")
            || normalized.contains("offline")
        {
            return .network(detail(errorType: errorType, message: message))
        }

        return .unknown(detail(errorType: errorType, message: message))
    }

    private static func map(_ urlError: URLError) -> AIError {
        switch urlError.code {
        case .timedOut:
            return .timeout
        case .notConnectedToInternet,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .networkConnectionLost,
             .internationalRoamingOff,
             .dataNotAllowed,
             .secureConnectionFailed:
            return .network(urlError.localizedDescription)
        default:
            return map(
                errorType: "URLError.\(urlError.code.rawValue)",
                message: urlError.localizedDescription
            )
        }
    }

    private static func detail(errorType: String, message: String?) -> String {
        let trimmedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedMessage, !trimmedMessage.isEmpty {
            return trimmedMessage
        }
        return errorType
    }
}
