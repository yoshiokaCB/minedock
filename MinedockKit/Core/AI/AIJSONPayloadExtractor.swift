import Foundation

/// AI 応答に混入した前後説明やコードフェンスを無視し、最初の JSON オブジェクトを抽出する。
enum AIJSONPayloadExtractor {
    static func extract(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }

        var depth = 0
        var isInsideString = false
        var isEscaped = false
        var index = start

        while index < text.endIndex {
            let character = text[index]
            if isInsideString {
                if isEscaped {
                    isEscaped = false
                } else if character == "\\" {
                    isEscaped = true
                } else if character == "\"" {
                    isInsideString = false
                }
            } else {
                switch character {
                case "\"":
                    isInsideString = true
                case "{":
                    depth += 1
                case "}":
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...index])
                    }
                    if depth < 0 { return nil }
                default:
                    break
                }
            }
            index = text.index(after: index)
        }
        return nil
    }
}
