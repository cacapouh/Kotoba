import Cocoa

// AX ranges are UTF-16 offsets. Only replace the changed suffix of our own text.
struct DictationRange {
    let prefix: String
    let suffix: String
    var written = ""
    init?(_ source:String, caret:Int) {
        guard caret >= 0, caret <= source.utf16.count,
              let index = String.Index(source.utf16.index(source.utf16.startIndex,offsetBy:caret),within:source)
        else { return nil }
        prefix = String(source[..<index])
        suffix = String(source[index...])
    }
    var caret:Int { prefix.utf16.count + written.utf16.count }
    func matches(_ source:String, _ offset:Int) -> Bool {
        caret == offset && source.utf8.elementsEqual((prefix + written + suffix).utf8)
    }
    func change(to next:String) -> (CFRange,String) {
        var units = 0
        for (a,b) in zip(written,next) {
            guard String(a).utf8.elementsEqual(String(b).utf8) else { break }
            units += String(a).utf16.count
        }
        return (CFRange(location:prefix.utf16.count+units,length:written.utf16.count-units),
                (next as NSString).substring(from:units))
    }
}

@MainActor final class LiveInput {
    let origin:Target
    let field:AXUIElement
    private(set) var range:DictationRange
    private(set) var attempted = false
    private(set) var stopped = false
    init?(_ dest:Target) {
        guard dest.pid > 0, dest.pid != getpid(), dest.window != nil, !dest.secure,
              let field = dest.field, ["AXTextArea","AXTextField","AXComboBox"].contains(dest.role ?? ""),
              let caret = Paste.caret(field) else { return nil }
        for attribute in [kAXSelectedTextAttribute,kAXSelectedTextRangeAttribute] {
            var allowed:DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(field,attribute as CFString,&allowed) == .success, allowed.boolValue else { return nil }
        }
        guard let value = Target.read(field,kAXValueAttribute) as? String, value.utf16.count <= 200_000,
              let range = DictationRange(value,caret:caret) else { return nil }
        self.origin = dest
        self.field = field
        self.range = range
    }
    private func focused() -> Bool {
        let now = Target()
        return now.pid == origin.pid && !now.secure && now.field != nil && CFEqual(field,now.field)
            && now.window != nil && CFEqual(origin.window,now.window)
    }
    private func verified() -> Bool {
        guard focused(), let caret = Paste.caret(field),
              let value = Target.read(field,kAXValueAttribute) as? String else { return false }
        return range.matches(value,caret)
    }
    func sync(_ next:String) -> Bool {
        guard !stopped else { return false }
        stopped = true // fail closed if an edit or a read is ambiguous
        guard verified() else { return false }
        if range.written.utf8.elementsEqual(next.utf8) { stopped = false; return true }
        let (span,replacement) = range.change(to:next)
        var change = span
        if change.length > 0 {
            guard let selection = AXValueCreate(.cfRange,&change),
                  AXUIElementSetAttributeValue(field,kAXSelectedTextRangeAttribute as CFString,selection) == .success,
                  focused(), let selected = Target.read(field,kAXSelectedTextAttribute) as? String,
                  let actual = Target.read(field,kAXSelectedTextRangeAttribute), CFEqual(actual,selection),
                  let value = Target.read(field,kAXValueAttribute) as? String,
                  range.matches(value,range.caret),
                  selected.utf8.elementsEqual((range.written as NSString).substring(from:change.location-range.prefix.utf16.count).utf8)
            else { return false }
        }
        attempted = true
        guard AXUIElementSetAttributeValue(field,kAXSelectedTextAttribute as CFString,replacement as CFString) == .success else { return false }
        range.written = next
        guard verified() else { return false }
        stopped = false
        return true
    }
}
