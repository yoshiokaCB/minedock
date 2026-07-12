import Foundation

/// AWS Bedrock 静的認証情報（秘密）。Keychain のみに保存する。
struct BedrockCredential: Equatable, Codable, CustomStringConvertible {
    var accessKeyId: String
    var secretAccessKey: String
    var sessionToken: String?

    var description: String { "BedrockCredential(accessKeyId: ***)" }
}

/// 1 リクエスト分の接続情報（Service が Store から組み立てる）。
struct BedrockConnection: Equatable {
    let credential: BedrockCredential
    let region: String
    let modelId: String
}
