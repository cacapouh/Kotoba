import Foundation
import HaasCoreML

struct Terms {
    static let defaults = """
    GitHub=ギットハブ、ギットハヴ、ギッドハブ
    GitLab=ギットラブ
    GitHub Actions=ギットハブアクションズ
    GitHub Copilot=ギットハブコパイロット
    GitHubリポジトリ=ギットハブリポジトリ、ギットハブリポジトリー、ギットハブレポジトリ
    Git=ギット
    ChatGPT=チャットジーピーティー、チャットGPT
    OpenAI=オープンエーアイ、オープンAI
    Codex=コーデックス
    VS Code=ブイエスコード、ビジュアルスタジオコード、VSコード
    Copilot=コパイロット
    TypeScript=タイプスクリプト
    JavaScript=ジャバスクリプト
    Python=パイソン
    SwiftUI=スイフトユーアイ
    Xcode=エックスコード
    macOS=マックオーエス
    Docker=ドッカー
    API=エーピーアイ
    """

    let vocabulary: Vocabulary
    init(_ entries: String) throws {
        let lines = entries.components(separatedBy:.newlines)
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard lines.count <= 200, lines.allSatisfy({ !$0.hasPrefix("=") && !$0.hasPrefix("＝") && $0.count <= 200 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        vocabulary = try Vocabulary.parse(lines)
    }

    // Avoid recasing URL paths, identifiers and literal code in the final pass.
    private static let literals = try! NSRegularExpression(
        pattern: #"(?i)`[^`\n]+`|(?:https?://|www\.)[a-z0-9_./?=%#&+~:@-]+|[a-z0-9_-]+(?:[./_@-][a-z0-9_-]+)+|\bgit[ \t]+(?:status|push|pull|clone|add|checkout|switch|commit|merge|diff|log|reset|rebase|fetch)\b"#)

    func format(_ input: String) -> String {
        let ns = input as NSString
        var cursor = 0
        var output = ""
        for match in Self.literals.matches(in:input,range:NSRange(location:0,length:ns.length)) {
            output += formatWords(ns.substring(with:NSRange(location:cursor,length:match.range.location-cursor)))
            output += ns.substring(with:match.range)
            cursor = NSMaxRange(match.range)
        }
        return output + formatWords(ns.substring(from:cursor))
    }

    private func formatWords(_ input: String) -> String {
        // A weak phonetic match alone is ambiguous. Require the adjacent repository term.
        var result = input
        if vocabulary.words.contains(where: { $0.written == "GitHub" }) {
            result = result.replacingOccurrences(
                of: #"(?i)(?<![a-z0-9_])gith(?=を開|にプッシュ|にコミット|で公開|のリリース|のイシュー|のプルリク)"#,
                with: "GitHub", options: .regularExpression)
            result = result.replacingOccurrences(
                of: #"(?i)(?<![a-z0-9_ァ-ヿ])(?:ギッ?[トド]ハ[ブヴ]|ギターブ|ギッタブ|ギトブ|git[ 　]*h(?:ub)?)[ 　]*(の?)[ 　]*(?:リ|レ)ポ(?:ジトリ|ストリ|ジストリ|シトリ)ー?(?![ァ-ヿ])"#,
                with: "GitHub$1リポジトリ", options: .regularExpression)
        }
        return vocabulary.format(result)
    }
}
