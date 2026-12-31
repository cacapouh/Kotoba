import Foundation

typealias Object = [String:Any]
let versions = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
let schema: Object = [
    "type":"object","additionalProperties":false,"required":["terms"],
    "properties":["terms":["type":"array","minItems":1,"maxItems":100,
        "items":["type":"object","additionalProperties":false,"required":["written"],
            "properties":["written":["type":"string","minLength":1,"maxLength":200],
                          "readings":["type":"array","maxItems":10,"items":["type":"string","minLength":1,"maxLength":100]]]]]]
]
let tool: Object = ["name":"propose_terms","description":"Kotobaに用語候補を送ります。writtenは表記、readingsは読みの配列。個人情報・秘密情報を含めないでください。登録はユーザーがアプリ内で承認します。","inputSchema":schema]
func result(_ message:String, error:Bool = false) -> Object {
    ["content":[["type":"text","text":message]],"isError":error]
}
func valid(_ s:String, _ maxLength:Int) -> Bool {
    !s.isEmpty && s.count <= maxLength && s == s.trimmingCharacters(in:.whitespacesAndNewlines)
        && s.rangeOfCharacter(from:CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn:"=＝、"))) == nil
}
func quote(_ s:String) -> String { "\"" + s.replacingOccurrences(of:"\"",with:"\"\"") + "\"" }
func propose(_ params:Object) -> Object {
    let invalid = result("1〜100語を指定してください。表記と読みは合計200文字以内、改行・等号・読点は使えません。",error:true)
    guard let args = params["arguments"] as? Object, args.count == 1,
          let rows = args["terms"] as? [Object], (1...100).contains(rows.count) else { return invalid }
    var csv = "表記,読み\n"
    for row in rows {
        guard Set(row.keys).isSubset(of:["written","readings"]),
              let word = row["written"] as? String, valid(word,200),
              let readings = (row["readings"] ?? [String]()) as? [String],
              readings.count <= 10, readings.allSatisfy({valid($0,100)}) else { return invalid }
        let joined = readings.joined(separator:"、")
        guard word.count + joined.count + (joined.isEmpty ? 0 : 1) <= 200 else { return invalid }
        csv += quote(word)+","+quote(joined)+"\n"
    }
    do {
        try Proposals.submit(csv)
        return result("\(rows.count)語を提案しました。未登録です。Kotobaの設定 → 辞書を編集 → MCPの候補 から確認して保存してください。")
    } catch Proposals.Failure.busy {
        return result("先にKotobaの辞書編集で未処理のMCP候補を保存または破棄してください。",error:true)
    } catch { return result("候補を保存できません。",error:true) }
}

func send(_ id:Any, _ value:Object? = nil, error:Int = -32600, message:String = "Invalid Request") {
    var reply:Object = ["jsonrpc":"2.0","id":id]
    if let value { reply["result"] = value }
    else { reply["error"] = ["code":error,"message":message] as Object }
    if var data = try? JSONSerialization.data(withJSONObject:reply) {
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}
var initialized = false
while let line = readLine() {
    guard line.utf8.count <= 1_048_576,
          let json = try? JSONSerialization.jsonObject(with:Data(line.utf8)) else {
        send(NSNull(),error:-32700,message:"Invalid JSON or request too large"); continue
    }
    guard let req = json as? Object, req["jsonrpc"] as? String == "2.0",
          let method = req["method"] as? String else { send(NSNull()); continue }
    guard let id = req["id"] else { continue }
    let params = req["params"] as? Object ?? [:]
    switch method {
    case "initialize":
        let version = params["protocolVersion"] as? String ?? ""
        initialized = true
        send(id,["protocolVersion":versions.contains(version) ? version : versions[0],
                 "capabilities":["tools":["listChanged":false]],
                 "serverInfo":["name":"kotoba","version":"0.7.0"]])
    case "ping": send(id,[:])
    case _ where !initialized: send(id,error:-32002,message:"Not initialized")
    case "tools/list": send(id,["tools":[tool]])
    case "tools/call":
        guard params["name"] as? String == "propose_terms" else {
            send(id,error:-32602,message:"Unknown tool"); continue
        }
        send(id,propose(params))
    default: send(id,error:-32601,message:"Method not found")
    }
}
