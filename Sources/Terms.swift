import Foundation
import HaasCoreML

struct Terms {
    static let defaults: String = {
        let csv = Bundle.main.url(forResource:"engineering",withExtension:"csv")
            ?? URL(fileURLWithPath:"Examples/engineering.csv")
        guard let contents = try? String(contentsOf:csv,encoding:.utf8) else { return "" }
        return contents.split(whereSeparator: { $0.isNewline }).dropFirst()
            .map { $0.replacingOccurrences(of:",",with:"=") }.joined(separator:"\n")
    }()

    let vocabulary: Vocabulary
    init(_ entries: String) throws {
        let lines = entries.components(separatedBy:.newlines)
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard lines.count <= 500, lines.allSatisfy({ !$0.hasPrefix("=") && !$0.hasPrefix("＝") && $0.count <= 200 }) else {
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

    // This ambiguous homophone needs context from the same sentence. Never
    // rewrite provisional text, quoted terms, or an explicit dictionary entry.
    func prepareForEditing(_ text:String) -> String {
        guard text.contains("スイカ学習"), !vocabulary.words.isEmpty,
              !vocabulary.words.contains(where: { $0.written.contains("スイカ学習") }),
              text.range(of:"[`「『“\"]|://",options:.regularExpression) == nil else { return text }
        var result = text
        let sentences = text.matches(of:#/[^。！？!?\n]+/#)
        for sentence in sentences.reversed() {
            let part = String(sentence.output)
            guard part.contains("スイカ学習"),
                  part.range(of:"アプリ|モデル|ニューラルネット|機械学習|学習データ|生成AI|LLM",options:.regularExpression) != nil,
                  part.range(of:"果物|農業|栽培|収穫|野菜|教材|絵本|スイカ学習アプリ",options:.regularExpression) == nil else { continue }
            result.replaceSubrange(sentence.range,with:part.replacingOccurrences(of:"スイカ学習",with:"追加学習"))
        }
        return result
    }
}

// Keep these rewrites narrow: repeated words can be intentional, and
// technical examples such as inline code should be left alone.
enum SpeechCleanup {
    static func apply(_ input:String) -> String {
        guard !input.contains("`"), !input.contains("://") else { return input }
        return input.replacingOccurrences(
            of:"(こと|方法|設定|機能|仕組み|システム|チューニング)って[、 ]?って(?=何|なん|ど|どう|ある)",
            with:"$1って",options:.regularExpression)
            .replacingOccurrences(of:"できる、できる(?=こと|方法|機能)",with:"できる",options:.regularExpression)
    }
}
