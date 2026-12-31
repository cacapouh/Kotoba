import Foundation

@main struct EditorTest {
    static func main() async throws {
        let editor = LocalEditor(port:UInt16(CommandLine.arguments[1])!)
        precondition(!LocalEditor.accepts("どうしましたか？ 同期できますか？",for:"同期できますか？"))
        precondition(LocalEditor.accepts("同期できますか？ 保存できますか？",for:"同期できるかな。保存できますか。"))
        let duplicate = "えっと、あの、日程を、日程を確認しといて。"
        precondition(LocalEditor.prepare(duplicate,style:.polish) == "日程を確認しておいてください。")
        precondition(LocalEditor.prepare(duplicate,style:.clean) == "日程を確認しといて。")
        precondition(LocalEditor.prepare(duplicate,style:.raw) == duplicate)
        precondition(LocalEditor.prepare("あの時は、とても、とても困った。",style:.polish) == "あの時は、とても、とても困った。")
        for literal in ["「えっと、こんにちは」", "https://example.org の資料を、資料を送る", "`x` をを表示"] {
            precondition(LocalEditor.prepare(literal,style:.polish) == literal)
        }
        precondition(!LocalEditor.accepts("修正しておきました。",for:"修正しておいてください。"))
        precondition(!LocalEditor.accepts("同期できます。",for:"同期できるかな？"))
        precondition(!LocalEditor.accepts("削除してください。",for:"削除しないでください。"))
        precondition(!LocalEditor.accepts("送信してください。",for:"送信してはいけません。"))
        precondition(LocalEditor.accepts("解決策はありますか？",for:"なんとかならん？"))
        precondition(LocalEditor.accepts("設定を変更してください。",for:"設定を変更して。"))
        precondition(LocalEditor.accepts("更新しました。",for:"更新しました。"))
        precondition(!LocalEditor.accepts("予定は 언제 ですか？",for:"予定はいつですか？"))
        precondition(LocalEditor.accepts("予定は 언제 ですか？",for:"予定は 언제 ですか？"))
        precondition(LocalEditor.accepts("データを確認できますか？",for:"データを確認することは可能ですか？"))
        precondition(LocalEditor.prepare("変換することって可能かな。",style:.polish) == "変換することは可能ですか？")
        precondition(!LocalEditor.accepts("保存する機能があります。確認してください。",for:"保存できるようにしてください。"))
        precondition(LocalEditor.accepts("保存する機能があります。",for:"保存する機能がある。"))
        print("OK: filler boundaries, repetition, intent, negation and completion checks")
        let source = "えっと、GitHubを開いて"
        let raw = try await editor.edit(source,style:.raw)
        precondition(raw == source)
        let echoed = "えっと、GitHubの、あの、リポジトリを確認して。"
        precondition(LocalEditor.finish(echoed,style:.clean) == "GitHubの、リポジトリを確認して。")
        precondition(LocalEditor.finish("あの時の話。",style:.clean) == "あの時の話。")
        precondition(LocalEditor.finish("「えっと、」と言った。",style:.clean) == "「えっと、」と言った。")
        precondition(!LocalEditor.accepts("v1.4に更新",for:"v1.3に更新"))
        precondition(!LocalEditor.accepts("GitLabを開く",for:"GitHubを開く"))
        precondition(!LocalEditor.accepts("https://example.org",for:"https://example.com"))
        precondition(!LocalEditor.accepts("",for:source))
        do {
            _ = try await editor.edit(String(repeating:"あ",count:801),style:.clean)
            fatalError("oversize input was sent")
        } catch LocalEditor.Failure.tooLong {}
        do {
            try await editor.check()
            fatalError("remote model accepted")
        } catch LocalEditor.Failure.missing {}
        var progress = ""
        try await editor.download { progress = $0 }
        precondition(progress.contains("50%"))
        let text = try await editor.edit(source,style:.clean)
        precondition(text == "GitHubを開いて。")
        for _ in 0..<2 {
            do {
                _ = try await editor.edit(source,style:.polish)
                fatalError("invalid or incomplete edit accepted")
            } catch LocalEditor.Failure.invalid {}
        }
        do {
            _ = try await editor.edit(source,style:.polish)
            fatalError("redirect accepted")
        } catch LocalEditor.Failure.unavailable {}
        print("OK: local Gemma setup, raw mode, edits, limits, identifiers, truncation and redirects")
    }
}
