import Foundation

/// テスト用にネットワークを遮断し、登録したハンドラで応答を返す `URLProtocol`。
///
/// `URLSessionConfiguration.ephemeral` に `protocolClasses` として差し込み、
/// 実ネットワークを使わずにステータス/JSON を制御する。
/// 受信したリクエストを記録し、ヘッダー注入やリクエスト回数を検証できる。
final class MockURLProtocol: URLProtocol {
    /// リクエストごとに (status, body) を返すハンドラ。
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    /// 受信した全リクエスト（順序保持）。
    nonisolated(unsafe) static var recordedRequests: [URLRequest] = []

    static func reset() {
        handler = nil
        recordedRequests = []
    }

    /// テスト用 URLSession を生成する。
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MockURLProtocol.recordedRequests.append(request)

        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(
                url: request.url ?? URL(fileURLWithPath: "/"),
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
