import Foundation

struct TermImport: Identifiable {
    struct Problem: LocalizedError {
        let message: String
        init(_ message:String) { self.message = message }
        var errorDescription:String? { message }
    }
    let id = UUID()
    let merged: String
    let created: Int
    let updated: Int
    let skipped: Int
    let conflicts: [String]
    let changes: [String]

    static func read(_ url:URL) throws -> String {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        let data = try file.read(upToCount:1_048_577) ?? Data()
        guard data.count <= 1_048_576 else { throw Problem("1 MB以内のCSVを選んでください。") }
        guard let string = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.shiftJIS) else {
            throw Problem("UTF-8またはShift JISで保存してください。")
        }
        return string
    }

    // One record per line. Newlines cannot be represented in the editable word list.
    static func fields(_ line:String, row:Int) throws -> [String] {
        var cells = [String](), field = ""
        var quoted = false, closed = false
        var tail = line[...]
        let error = Problem("\(row)行目の引用符を確認してください。")
        while let ch = tail.popFirst() {
            if quoted {
                if ch != "\"" { field.append(ch) }
                else if tail.first == "\"" { field.append(ch); tail.removeFirst() }
                else { quoted = false; closed = true }
            } else if ch == "," {
                cells.append(field.trimmingCharacters(in:.whitespaces))
                field = ""; closed = false
            } else if ch == "\"" {
                guard !closed, field.trimmingCharacters(in:.whitespaces).isEmpty else { throw error }
                field = ""; quoted = true
            } else if closed {
                if !ch.isWhitespace { throw error }
            } else { field.append(ch) }
        }
        guard !quoted else { throw error }
        cells.append(field.trimmingCharacters(in:.whitespaces))
        return cells
    }

    static func key(_ name:String) -> String {
        name.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"ja_JP"))
            .applyingTransform(.hiraganaToKatakana,reverse:false) ?? name
    }

    init(csv:String, draft:String) throws {
        guard let terms = try? Terms(draft) else { throw Problem("編集欄の辞書を確認してください。") }
        var words = terms.vocabulary.words
        var indices = [String:Int](), owners = [String:String]()
        for (n,w) in words.enumerated() {
            indices[Self.key(w.written)] = n
            for r in w.readings + [w.written] { owners[Self.key(r)] = w.written }
        }
        let oldCount = words.count
        var duplicates = 0, encountered = 0
        var clashes = [String](), edited = Set<Int>()
        var first = true
        let content = csv.trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}"))
        for (index,line) in content.split(omittingEmptySubsequences:false,whereSeparator: { $0.isNewline }).enumerated() {
            let row = index + 1
            if line.allSatisfy({ $0.isWhitespace }) { continue }
            let cells = try Self.fields(String(line),row:row)
            guard cells.count <= 2 else { throw Problem("\(row)行目の列が多すぎます。複数の読みは「、」で区切ってください。") }
            let title = cells[0]
            if first {
                first = false
                if ["表記","単語","用語","word","term","written"].contains(title.lowercased()) &&
                    (cells.count == 1 || ["読み","読み方","よみ","よみがな","フリガナ","reading","readings"].contains(cells[1].lowercased())) { continue }
            }
            encountered += 1
            guard encountered <= 2000 else { throw Problem("CSVは2,000行以内にしてください。") }
            guard !title.isEmpty, !cells.contains(where:{ $0.contains("=") || $0.contains("＝") || $0.count > 200 || $0.contains("\0") }) else {
                throw Problem("\(row)行目の表記・読みを確認してください。空の表記や「=」は使えません。")
            }
            let key = Self.key(title)
            let existing = indices[key]
            let written = existing.map { words[$0].written } ?? title
            if existing == nil, let other = owners[key] {
                clashes.append("\(row)行目　\(title) は \(other) の読みです")
                continue
            }
            let readings = cells.count == 1 ? [] : cells[1].components(separatedBy:CharacterSet(charactersIn:",、，"))
            var additional = [String]()
            for reading in readings {
                let r = reading.trimmingCharacters(in:.whitespaces)
                if r.isEmpty { continue }
                let k = Self.key(r)
                if k == key { continue }
                if let other = owners[k] {
                    if other != written { clashes.append("\(row)行目　\(r) は \(other) に登録済み") }
                    continue
                }
                additional.append(r)
                owners[k] = written
            }
            if let i = existing {
                if additional.isEmpty { duplicates += 1; continue }
                words[i].readings += additional
                edited.insert(i)
            } else {
                if readings.contains(where: { !$0.isEmpty }) && additional.isEmpty && !readings.contains(where: { Self.key($0) == key }) { continue }
                indices[key] = words.count
                owners[key] = written
                edited.insert(words.count)
                words.append((written,additional))
                guard words.count <= 500 else { throw Problem("既存の辞書と合わせて500語以内にしてください。") }
            }
        }
        guard encountered > 0 else { throw Problem("単語が見つかりません。表記と読みを1行ずつ記入してください。") }
        let lines = words.map { w in w.written + (w.readings.isEmpty ? "" : "=" + w.readings.joined(separator:"、")) }
        guard lines.allSatisfy({ $0.count <= 200 }) else { throw Problem("読みをまとめた後の1語が200文字を超えています。") }
        merged = lines.joined(separator:"\n")
        created = words.count-oldCount
        updated = edited.filter { $0 < oldCount }.count
        skipped = duplicates
        conflicts = clashes
        changes = edited.sorted().map { lines[$0] }
    }
}
