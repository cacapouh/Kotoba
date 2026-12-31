import Foundation

@main struct EditorTest {
    static func main() async throws {
        let editor = LocalEditor(port:UInt16(CommandLine.arguments[1])!)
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
