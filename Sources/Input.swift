import Cocoa
import Carbon.HIToolbox

struct DoubleCommand {
    private var down: TimeInterval?
    private var released: TimeInterval?
    mutating func interrupt() { down = nil; released = nil }
    mutating func event(right: Bool, pressed: Bool, mixed: Bool, at time: TimeInterval) -> Bool {
        guard right, !mixed else { interrupt(); return false }
        if pressed {
            if down != nil { interrupt(); return false }
            down = time
            return false
        }
        guard let start = down, (0...0.32).contains(time-start) else { interrupt(); return false }
        down = nil
        if let first = released, (0...0.4).contains(start-first) {
            released = nil
            return true
        }
        released = time
        return false
    }
}

final class Keys {
    static let choices = ["⌃⌥Space", "⌃⇧Space", "⌘⇧Space", "⌃⌥D", "右⌘ 2回"]
    private var taps = DoubleCommand()
    private var global: Any?
    private var local: Any?
    private func observe(_ event: NSEvent) {
        guard event.type == .flagsChanged else { taps.interrupt(); return }
        let flags = event.modifierFlags
        let pressed = flags.contains(.command)
        let mixed = !flags.intersection([.option,.shift,.control,.function]).isEmpty || flags.rawValue & 0x08 != 0
        if taps.event(right:event.keyCode == 54, pressed:pressed, mixed:mixed, at:event.timestamp) {
            action(1)
        }
    }
    private var toggle: EventHotKeyRef?
    private var escape: EventHotKeyRef?
    var action: (UInt32)->Void = { _ in }
    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<Keys>.fromOpaque(context).takeUnretainedValue().action(id.id)
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
    func bind(_ index: Int) -> Bool {
        if let toggle { UnregisterEventHotKey(toggle) }
        toggle = nil
        if let global { NSEvent.removeMonitor(global); self.global = nil }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        taps.interrupt()
        if index == 4 {
            let mask: NSEvent.EventTypeMask = [.flagsChanged,.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown]
            global = NSEvent.addGlobalMonitorForEvents(matching:mask) { [weak self] event in self?.observe(event) }
            local = NSEvent.addLocalMonitorForEvents(matching:mask) { [weak self] event in
                self?.observe(event)
                return event
            }
            return global != nil
        }
        let mods = [controlKey|optionKey, controlKey|shiftKey, cmdKey|shiftKey, controlKey|optionKey]
        return RegisterEventHotKey(UInt32(index == 3 ? kVK_ANSI_D : kVK_Space), UInt32(mods[index]),
            EventHotKeyID(signature: 0x4B544241,id: 1), GetApplicationEventTarget(), 0, &toggle) == noErr
    }
    func cancelKey(_ enable: Bool) {
        if let escape { UnregisterEventHotKey(escape); self.escape = nil }
        if enable {
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x4B544241,id: 2), GetApplicationEventTarget(), 0, &escape)
        }
    }
}

struct Target {
    let pid: pid_t
    let field: AXUIElement?
    let selection: CFTypeRef?
    let name: String
    let window: AXUIElement?
    let role: String?
    static func element(_ root: AXUIElement?, _ key: String) -> AXUIElement? {
        guard let value = read(root,key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    static func read(_ element: AXUIElement?, _ key: String) -> CFTypeRef? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    init() {
        let app = NSWorkspace.shared.frontmostApplication
        name = app?.localizedName ?? "入力先"
        pid = app?.processIdentifier ?? -1
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let trusted = AXIsProcessTrusted()
        window = trusted ? Self.element(root,kAXFocusedWindowAttribute) : nil
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.3)
        let focus = trusted ? (Self.element(system,kAXFocusedUIElementAttribute) ?? Self.element(root,kAXFocusedUIElementAttribute)) : nil
        var owner: pid_t = 0
        if let focus, AXUIElementGetPid(focus,&owner) == .success, owner == pid { field = focus }
        else { field = nil }
        role = Self.read(field,kAXRoleAttribute) as? String
        selection = Self.read(field, kAXSelectedTextRangeAttribute)
    }
    var secure: Bool { Self.read(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole }
    static func acceptsPaste(role:String?, hasSelection:Bool, editable:Bool) -> Bool {
        hasSelection || editable || ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role ?? "")
    }
    private var canPaste:Bool {
        guard let field, !secure else { return false }
        return Self.acceptsPaste(role:role, hasSelection:selection != nil,
                                 editable:Self.read(field,"AXEditable") as? Bool == true)
    }
    func matches(_ other: Target, uninterrupted: Bool = false) -> Bool {
        guard pid == other.pid, pid > 0, pid != getpid(), canPaste, other.canPaste else { return false }
        let sameWindow = window != nil && other.window != nil && CFEqual(window,other.window)
        if window != nil && !sameWindow { return false }
        if let field, let current = other.field, CFEqual(field,current) {
            if let selection, let now = other.selection {
                var a = CFRange(), b = CFRange()
                if CFGetTypeID(selection) == AXValueGetTypeID(), CFGetTypeID(now) == AXValueGetTypeID(),
                   AXValueGetValue(selection as! AXValue,.cfRange,&a), AXValueGetValue(now as! AXValue,.cfRange,&b) {
                    return a.location == b.location && a.length == b.length
                }
                return CFEqual(selection,now)
            }
            return selection == nil || uninterrupted
        }
        // Some web editors recreate their accessibility node during dictation.
        guard uninterrupted, sameWindow, selection == nil, other.selection == nil, role == other.role else { return false }
        return role == nil || ["AXWebArea","AXGroup","AXTextArea","AXTextField"].contains(role!)
    }
}

@MainActor enum Paste {
    static func copy(_ text: String, to board: NSPasteboard = .general) -> Bool {
        guard !text.isEmpty else { return false }
        _ = board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(text, forType: .string) && board.string(forType: .string) == text
    }

    // A successful AX write may leave web editors' internal documents unchanged.
    // Send a single native paste action and check the resulting text after the UI settles.
    static func confirmed(_ text: String, previous: String?, after: String?, caret: Int?) -> Bool {
        guard !text.isEmpty, let after, previous != after else { return false }
        if let caret {
            let value = after as NSString
            let count = (text as NSString).length
            guard caret >= count, caret <= value.length else { return false }
            return value.substring(with:NSRange(location:caret-count,length:count)) == text
        }
        return after.contains(text) && previous?.contains(text) != true
    }

    static func caret(_ field: AXUIElement?) -> Int? {
        guard let value = Target.read(field,kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue,.cfRange,&range), range.length == 0 else { return nil }
        return range.location
    }

    static func insert(_ text: String, into target: Target, uninterrupted: Bool = false) async -> Bool {
        guard AXIsProcessTrusted(), target.matches(Target(),uninterrupted:uninterrupted),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        let board = NSPasteboard.general
        let before = board.changeCount
        var saved = [NSPasteboardItem]()
        for item in board.pasteboardItems ?? [] {
            let clone = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), clone.setData(data, forType: type) else { return false }
            }
            saved.append(clone)
        }
        guard before == board.changeCount, target.matches(Target(),uninterrupted:uninterrupted) else { return false }
        let previous = Target.read(target.field, kAXValueAttribute) as? String
        _ = board.prepareForNewContents(with: .currentHostOnly)
        let temporary = NSPasteboardItem()
        temporary.setString(text, forType: .string)
        temporary.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let written = board.writeObjects([temporary])
        let stamp = board.changeCount
        defer {
            if board.changeCount == stamp {
                _ = board.prepareForNewContents(with: .currentHostOnly)
                if !saved.isEmpty { board.writeObjects(saved) }
            }
        }
        guard written, board.string(forType: .string) == text else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        guard target.matches(Target(),uninterrupted:uninterrupted) else { return false }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              board.changeCount == stamp else { return false }
        down.post(tap:.cghidEventTap)
        up.post(tap:.cghidEventTap)
        for delay in [350,300,450] {
            try? await Task.sleep(for:.milliseconds(delay))
            let current = Target()
            guard current.pid == target.pid, !current.secure, board.changeCount == stamp else { return false }
            let after = Target.read(current.field,kAXValueAttribute) as? String
            if confirmed(text,previous:previous,after:after,caret:caret(current.field)) { return true }
        }
        return false
    }
}
