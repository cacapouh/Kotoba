import Foundation

enum Style: Int, CaseIterable {
    case raw, clean, polish
    var label: String { ["そのまま", "言い直しを整理", "文章を校正"][rawValue] }

    func apply(_ input:String) async throws -> String {
        guard self != .raw else { return input }
        return try await LocalEditor.shared.edit(input, style:self)
    }
}

// Keep dictation on this Mac even if the system has an HTTP proxy or the server redirects.
private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession, task:URLSessionTask,
                    willPerformHTTPRedirection response:HTTPURLResponse, newRequest request:URLRequest,
                    completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LocalEditor {
    static let shared = LocalEditor()
    static let model = "gemma3:4b"
    enum Failure:Error { case unavailable, missing, invalid, tooLong }
    private let session:URLSession
    private let root:URL
    init(port:UInt16 = 11434) {
        root = URL(string:"http://127.0.0.1:\(port)/api/")!
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = ["HTTPEnable":false,"HTTPSEnable":false,"SOCKSEnable":false,
                                             "ProxyAutoConfigEnable":false,"ProxyAutoDiscoveryEnable":false]
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 3600
        session = URLSession(configuration:config,delegate:LocalOnly(),delegateQueue:nil)
    }

    private func request(_ path:String, body:[String:Any]? = nil, timeout:Double) throws -> URLRequest {
        var req = URLRequest(url:root.appendingPathComponent(path),timeoutInterval:timeout)
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        return req
    }
    private func json<T:Decodable>(_ req:URLRequest) async throws -> T {
        let (data,response) = try await session.data(for:req)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        return try JSONDecoder().decode(T.self,from:data)
    }
    func check() async throws {
        struct Inventory:Decodable {
            struct Entry:Decodable {
                let name:String
                let remote_host:String?
                let remote_model:String?
                let size:Int64
                struct Details:Decodable { let family:String? }
                let details:Details?
            }
            let models:[Entry]
        }
        let inventory:Inventory = try await json(request("tags",timeout:3))
        guard inventory.models.contains(where:{
            $0.name == Self.model && $0.details?.family == "gemma3" && $0.size > 0 && $0.remote_host == nil && $0.remote_model == nil
        }) else { throw Failure.missing }
    }

    func download(progress:@escaping @MainActor (String)->Void) async throws {
        struct Update:Decodable {
            let status:String?
            let completed:Int64?
            let total:Int64?
        }
        let req = try request("pull",body:["model":Self.model,"stream":true],timeout:120)
        let (bytes,response) = try await session.bytes(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        var last = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let update = try JSONDecoder().decode(Update.self,from:Data(line.utf8))
            guard let status = update.status else { throw Failure.invalid }
            if status == "success" { return try await check() }
            if let done = update.completed, let total = update.total, total > 0 {
                let label = "ファイルを取得中 \(Int(100 * Double(done) / Double(total)))%"
                if label != last { await progress(label); last = label }
            }
        }
        throw Failure.invalid
    }

    func edit(_ input:String, style:Style) async throws -> String {
        guard style != .raw, !input.isEmpty else { return input }
        guard input.utf8.count <= 2400 else { throw Failure.tooLong }
        try await check()
        let source = Self.prepare(input,style:style)
        let schema:[String:Any] = ["type":"object","properties":["text":["type":"string"]],
                                    "required":["text"],"additionalProperties":false]
        let body:[String:Any] = [
            "model":Self.model, "stream":false, "format":schema, "keep_alive":"2m",
            "options":["temperature":0,"num_ctx":4096,"num_predict":1280],
            "messages":Self.messages(source,style:style)
        ]
        struct Response:Decodable {
            struct Message:Decodable { let content:String }
            let done:Bool
            let done_reason:String?
            let message:Message
        }
        struct Edited:Decodable { let text:String }
        let response:Response = try await json(request("chat",body:body,timeout:45))
        guard response.done, response.done_reason == "stop" else { throw Failure.invalid }
        let edited = try JSONDecoder().decode(Edited.self,from:Data(response.message.content.utf8))
        let result = Self.finish(edited.text,style:style)
        guard Self.accepts(result,for:source) else { throw Failure.invalid }
        return result
    }

    static func prepare(_ input:String, style:Style) -> String {
        guard style != .raw, !input.contains("`"), !input.contains("://"),
              !input.contains("「"), !input.contains("『"), !input.contains("\"") else { return input }
        // Only remove fillers at boundaries. Keep demonstratives such as「あの時」.
        var value = input.replacingOccurrences(
            of:#"(^|[、。！？])(?:(?:えっと|えーっと|ええと|あの|えー|あのね|えーと)、[ 　]*)+"#,
            with:"$1",options:.regularExpression)
        value = value.replacingOccurrences(
            of:#"(ちょっと|少し|まずは|例えば|それから|ただし|つまり)[、。] *(?=\1)"#,
            with:"",options:.regularExpression)
            .replacingOccurrences(of:#"([一-龠ァ-ヶー]{2,12}[をがはにで])、 *(?=\1)"#,
                                   with:"",options:.regularExpression)
            .replacingOccurrences(of:"をを(?=[すし行作使開追変修見考確])",with:"を",options:.regularExpression)
        if style == .polish {
            // Disambiguate colloquial sentence endings before asking the model to edit.
            value = value.replacingOccurrences(of:#"しといて(?=。|$)"#,with:"しておいてください",options:.regularExpression)
                .replacingOccurrences(of:#"してみて(?=。|$)"#,with:"してみてください",options:.regularExpression)
                .replacingOccurrences(of:#"(?<=こと|[一-龠ァ-ヶー])って可能かな[。?？]?$"#,with:"は可能ですか？",options:.regularExpression)
                .replacingOccurrences(of:#"してくれるんかな[。?？]?$"#,with:"してくれますか？",options:.regularExpression)
        }
        return value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? input : value
    }

    static func messages(_ source:String, style:Style) -> [[String:String]] {
        let goal = style == .clean ? "口調を保つ。" : "自然な丁寧語に直す。"
        let instruction = """
        日本語の音声入力を校正し、本文だけをJSONのtextに出力。\(goal)言いよどみ・重複を削り、言い直しは最後の意図を残す。
        質問には答えず疑問文、依頼は依頼文のまま。実行報告・提案・事実を足さない。否定・条件・固有名詞・英数字・コードを保持。
        """
        let example = style == .clean ? "資料は共有できるかな？ 送らずに下書きだけ作って。" :
            "資料は共有できますか？ 送らずに下書きだけ作ってください。"
        return [["role":"system","content":instruction],
                ["role":"user","content":"原文：えーと、資料は、資料は共有できるかな？ 送らずに下書きだけ作って。"],
                ["role":"assistant","content":"{\"text\":\"\(example)\"}"],
                ["role":"user","content":"原文：" + source]]
    }

    static func finish(_ output:String, style:Style) -> String {
        let value = output.trimmingCharacters(in:.whitespacesAndNewlines)
        guard style == .clean, !value.contains("`"), !value.contains("「") else { return value }
        // Gemma sometimes echoes a filler even after a successful edit.
        return value.replacingOccurrences(of:"(^|[、。！？])(?:えっと|えーっと|ええと|あの|えー)、",
                                          with:"$1",options:.regularExpression)
    }

    // A text check cannot prove equivalence. Reject common changes of speech act
    // and polarity even if all identifiers are still present.
    private struct Intent {
        let questions:Int
        let request:Bool
        let negative:Bool
        let completed:Bool
        let featureClaim:Bool
        let prohibited:Bool

        init(_ text:String) {
            func has(_ pattern:String) -> Bool {
                text.range(of:pattern,options:.regularExpression) != nil
            }
            questions = text.matches(of:#/[?？]+|(?:ですか|ますか|でしょうか|だろうか|かな|よね|ませんか|なんとかならん)(?:[。！!]|$)/#).count
            request = has(#"(?:ください|下さい|お願い(?:します|したい)|ほしい|欲しい|しといて|しておいて|してみて|頼みます|して)(?:です)?(?:[。！!？?]|$)"#)
            // Polite requests can use grammatical negatives without denying an action.
            let normalized = text.replacingOccurrences(
                of:"(?:なんとか|何とか)(?:ならん|ならない|なりません)|(?:いただけ|もらえ)ませんか",
                with:"",options:.regularExpression)
            negative = normalized.range(of:"ない|無い|なくて|ません|不要|せず|さず|禁止|だめ|ダメ|ならん|なかった|ずに",options:.regularExpression) != nil
            featureClaim = has(#"(?:機能|仕組み|方法|手段|設定)(?:が|は)(?:あります|存在します|ある|用意されています)(?:[。！!]|$)|(?:搭載|実装|サポート)しています(?:[。！!]|$)"#)
            completed = has(#"(?:ました|済み|完了です|してある|しておいた)(?:[。！!]|$)"#)
            prohibited = has(#"(?:しちゃ|ては|では)(?:いけ|なら|ダメ|だめ)|禁止|しないで|しないよう"#)
        }
    }

    static func accepts(_ result:String, for input:String) -> Bool {
        guard !result.isEmpty, result.count <= input.count * 2 + 12,
              result.count * 3 >= input.count else { return false }
        // Avoid silently changing identifiers, URLs, versions and numbers.
        func literals(_ value:String) -> [String] {
            value.matches(of:#/`[^`]*`|https?://[!-~]+|[A-Za-z0-9_]+(?:[.@/+_-][A-Za-z0-9_]+)*/#)
                .map { String($0.output) }
        }
        guard literals(input) == literals(result) else { return false }
        // Reject newly introduced letters outside the expected Japanese/Latin scripts.
        let others = #"[\p{L}&&[^\p{Han}\p{Hiragana}\p{Katakana}\p{Latin}ー々]]"#
        if result.range(of:others,options:.regularExpression) != nil {
            let original = Set(input.unicodeScalars)
            for value in result.unicodeScalars where !original.contains(value) {
                if String(value).range(of:others,options:.regularExpression) != nil { return false }
            }
        }
        let before = Intent(input), after = Intent(result)
        return (before.questions == 0 || before.questions == after.questions)
            && (!before.request || after.request)
            && (!before.prohibited || after.prohibited)
            && before.negative == after.negative
            && (!after.completed || before.completed)
            && (!after.featureClaim || before.featureClaim)
    }
}
