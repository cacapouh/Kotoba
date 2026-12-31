import AppKit
import SwiftUI
import AVFoundation
import HaasCoreML

@main struct Kotoba {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Controller()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class Floating: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
}

struct TranscriptionProgress {
    var total = 0
    var completed = 0
    var current = 0
    var started = Date()
    var estimate = 1.8

    mutating func begin(_ count:Int) {
        current = count
        started = Date()
    }
    mutating func finish() {
        let elapsed = Date().timeIntervalSince(started)
        if elapsed > 0 { estimate = 0.35 * estimate + 0.65 * elapsed }
        completed += current
        current = 0
    }
    func fraction(at now:Date) -> Double {
        guard total > 0 else { return 0 }
        if completed >= total { return 1 }
        // Smooth only the current inference. No progress beyond its real sample range.
        let elapsed = max(0,now.timeIntervalSince(started))
        let partial = 0.94 * (1 - exp(-1.9 * elapsed / max(0.01,estimate)))
        return min(0.99,(Double(completed) + Double(current)*partial) / Double(total))
    }
}

@MainActor final class Controller: NSObject, NSApplicationDelegate, ObservableObject {
    enum Phase { case loading, idle, starting, capturing, decoding, formatting, pasting, failed }
    @Published var phase = Phase.loading
    @Published var note = "音声モデルを準備中…"
    @Published var text = ""
    @Published var progress = TranscriptionProgress()
    @Published var seconds = 0
    @Published var bars = Array(repeating: Float(0), count: 36)
    @Published var shortcut = min(4,max(0,UserDefaults.standard.object(forKey:"shortcutV2") as? Int ?? 4))
    @Published var style = Style(rawValue: UserDefaults.standard.integer(forKey:"gemmaStyle")) ?? .raw {
        didSet {
            UserDefaults.standard.set(style.rawValue,forKey:"gemmaStyle")
            if style == .raw { stopSetup() }
            else if setupTask == nil { checkEditor() }
        }
    }
    @Published var useTerms = UserDefaults.standard.object(forKey:"useTerms") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useTerms, forKey:"useTerms") }
    }
    @Published var termsList = UserDefaults.standard.string(forKey:"termsList") ?? Terms.defaults {
        didSet { UserDefaults.standard.set(termsList, forKey:"termsList") }
    }
    @Published var playStartSound = UserDefaults.standard.object(forKey:"playStartSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playStartSound,forKey:"playStartSound") }
    }
    private let startSound: NSSound? = {
        let sound = NSSound(named:NSSound.Name("Tink")) ?? NSSound(named:NSSound.Name("Pop"))
        sound?.volume = 0.32
        return sound
    }()
    @Published var requestingMic = false
    @Published var requestedAccess = false
    private var waitingForMicSettings = false
    @Published var meeting = UserDefaults.standard.bool(forKey:"meeting") {
        didSet {
            UserDefaults.standard.set(meeting,forKey:"meeting")
            meetingItem.state = meeting ? .on : .off
        }
    }
    @Published var inputID = UserDefaults.standard.string(forKey:"inputID") ?? "" {
        didSet { UserDefaults.standard.set(inputID,forKey:"inputID") }
    }
    @Published var devices = [MicChoice]()
    let meetingItem = NSMenuItem(title:"会議モード",action:#selector(toggleMeeting),keyEquivalent:"")
    @objc func toggleMeeting() { if canChangeInput { meeting.toggle() } }
    var canChangeInput:Bool { phase != .starting && phase != .capturing }
    @Published private(set) var systemInputID: String?
    var automaticInputLabel: String {
        let name = MicChoice.resolve(devices,selected:"",system:systemInputID,meeting:meeting)?.name
        return "自動（" + (name ?? "利用できるマイクなし") + "）"
    }
    func refreshDevices() {
        let choices = MicChoice.devices()
        if choices != devices { devices = choices }
        let current = AVCaptureDevice.default(for:.audio)?.uniqueID
        if current != systemInputID { systemInputID = current }
    }
    @Published var micOK = false
    @Published var access = false
    enum EditorState:Equatable {
        case unchecked, checking, offline, missing, downloading(String), failed, ready, original(String)
    }
    @Published var editorState = EditorState.unchecked
    private var setupTask:Task<Void,Never>?
    func stopSetup() {
        setupTask?.cancel()
        setupTask = nil
        editorState = .unchecked
    }
    func checkEditor(download:Bool = false) {
        guard style != .raw, setupTask == nil else { return }
        editorState = download ? .downloading("取得を開始しています…") : .checking
        setupTask = Task {
            do {
                if download {
                    try await LocalEditor.shared.download { status in
                        if !Task.isCancelled { self.editorState = .downloading(status) }
                    }
                } else { try await LocalEditor.shared.check() }
                guard !Task.isCancelled else { return }
                editorState = .ready
            } catch {
                guard !Task.isCancelled else { return }
                if case LocalEditor.Failure.missing = error { editorState = .missing }
                else { editorState = download ? .failed : .offline }
            }
            setupTask = nil
        }
    }
    @Published var bound = false
    var target: Target?
    private var live: LiveInput?
    @Published var proposal: URL?
    private var lastSync = Date.distantPast
    private func updateDraft(_ candidate:String, terms:Terms?) {
        guard phase == .capturing, let live, !live.stopped, uninterrupted,
              Date().timeIntervalSince(lastSync) >= 0.32 else { return }
        let value = Self.singleLine(SpeechCleanup.apply(terms?.format(candidate) ?? candidate))
        guard !value.isEmpty, value != live.range.written else { return }
        lastSync = Date()
        _ = live.sync(value)
    }
    private func rollbackDraft() {
        if let live, uninterrupted, live.attempted { _ = live.sync("") }
        live = nil
    }
    var interaction: Any?
    var activation: NSObjectProtocol?
    var uninterrupted = false
    var dismissal: Task<Void,Never>?
    @Published var message = ""
    var pending = ""
    func watch() {
        unwatch()
        interaction = NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] _ in
            self?.uninterrupted = false
        }
        uninterrupted = interaction != nil
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.uninterrupted = false }
        }
    }
    func unwatch() {
        if let interaction { NSEvent.removeMonitor(interaction); self.interaction = nil }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation); self.activation = nil }
        uninterrupted = false
    }
    @objc func recover() {
        guard phase == .idle, !pending.isEmpty else { return }
        guard Paste.copy(pending) else {
            toast("コピーできませんでした", extended:true)
            return
        }
        pending = ""
        menu.items[1].isHidden = true
        toast("コピーしました")
    }
    func copyFallback(partial:Bool = false, copy:@MainActor (String) -> Bool = { Paste.copy($0) }) {
        let result = Self.singleLine(text)
        guard !result.isEmpty else {
            toast(partial ? "認識を中断しました" : "音声を認識できませんでした")
            return
        }
        pending = result
        menu.items[1].isHidden = false
        if copy(result) {
            toast(partial ? "途中の結果をコピーしました" : "コピーしました")
        } else {
            toast("コピーできませんでした。波形メニューから再試行", extended:true)
        }
    }
    func toast(_ value:String, extended:Bool = false) {
        reset()
        message = value
        display()
        dismissal = Task {
            try? await Task.sleep(for:.milliseconds(extended ? 4200 : 1500))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            panel.contentView = nil
            message = ""
        }
    }
    var model: HaasTranscriber?
    var mic: LiveMicrophone?
    var task: Task<Void,Never>?
    var previousTask: Task<Void,Never>?
    var started = Date()
    let keys = Keys()
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let settings = NSWindow(contentRect: .zero, styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
    let panel = Floating(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        refreshDevices()
        settings.isReleasedWhenClosed = false
        settings.title = "Kotoba"
        settings.titlebarAppearsTransparent = true
        settings.contentView = NSHostingView(rootView: SettingsView(c:self))
        settings.setContentSize(NSSize(width:500,height:680))
        settings.center()
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let item = menu.addItem(withTitle:"録音を開始", action:#selector(toggle), keyEquivalent:"")
        item.target = self
        let recovery = menu.addItem(withTitle:"直前の文字起こしをコピー",action:#selector(recover),keyEquivalent:"")
        recovery.target = self
        recovery.isHidden = true
        meetingItem.target = self
        meetingItem.state = meeting ? .on : .off
        menu.addItem(meetingItem)
        menu.addItem(withTitle:"設定…", action:#selector(showSettings), keyEquivalent:",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"Kotobaを終了", action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        status.menu = menu
        keys.action = { [weak self] id in
            if id == 1 { self?.toggle() } else { self?.cancel() }
        }
        bind(shortcut)
        refresh()
        if !micOK || !access || !bound || !UserDefaults.standard.bool(forKey:"opened") { showSettings() }
        UserDefaults.standard.set(true,forKey:"opened")
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats:true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.isVisible { self.refresh() }
                if self.phase == .capturing { self.seconds = max(0,Int(Date().timeIntervalSince(self.started))) }
            }
        }
        Timer.scheduledTimer(withTimeInterval:2, repeats:true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.isVisible, self.canChangeInput else { return }
                self.refreshDevices()
            }
        }
        load()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }
    func refresh() {
        let next = Proposals.pending()
        if proposal != next { proposal = next }
        micOK = AVCaptureDevice.authorizationStatus(for:.audio) == .authorized
        if waitingForMicSettings && micOK {
            waitingForMicSettings = false
            if settings.isVisible { presentSettings() }
        }
        let trusted = AXIsProcessTrusted()
        if trusted && !access && shortcut == 4 { bound = keys.bind(4) }
        access = trusted
    }
    func bind(_ index: Int) {
        bound = keys.bind(index)
        shortcut = index
        UserDefaults.standard.set(index,forKey:"shortcutV2")
        updateMenu()
    }
    func updateMenu() {
        let active = phase == .capturing
        status.button?.image = NSImage(systemSymbolName:active ? "record.circle.fill" : "waveform",accessibilityDescription:"Kotoba")
        status.button?.contentTintColor = active ? .systemRed : nil
        menu.items.first?.title = (active ? "録音を終了" : "録音を開始") + "    " + Keys.choices[shortcut]
    }
    private func presentSettings() {
        NSApp.activate(ignoringOtherApps:true)
        settings.makeKeyAndOrderFront(nil)
        settings.orderFrontRegardless()
    }
    @objc func showSettings() {
        refreshDevices()
        refresh()
        if editorState == .unchecked { checkEditor() }
        presentSettings()
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if settings.isVisible { refreshDevices() }
    }
    func permission(_ microphone: Bool) {
        guard !requestingMic else { return }
        if microphone && AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            requestingMic = true
            presentSettings()
            AVCaptureDevice.requestAccess(for:.audio) { [weak self] _ in
                Task { @MainActor in
                    try? await Task.sleep(for:.milliseconds(180))
                    guard let self else { return }
                    self.requestingMic = false
                    self.refresh()
                    if self.settings.isVisible { self.presentSettings() }
                }
            }
            return
        }
        waitingForMicSettings = microphone
        // Open just one system surface. Never raise our window above the privacy prompt.
        let key = microphone ? "Microphone" : "Accessibility"
        if !microphone && !requestedAccess {
            requestedAccess = true
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
            return
        }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_"+key)!)
    }
    func load() {
        phase = .loading
        note = "音声モデルを準備中…"
        Task {
            do {
                let dir = Bundle.main.resourceURL!.appendingPathComponent("Model")
                #if arch(x86_64)
                let asr = try await HaasTranscriber.load(directory:dir, computeUnits:.cpuOnly)
                try await asr.prepare(windows:[512])
                #else
                let asr = try await HaasTranscriber.load(directory:dir, computeUnits:.cpuAndNeuralEngine)
                try await asr.prepare(streaming:true)
                #endif
                model = asr
                phase = .idle
                note = "音声モデルの準備完了"
            } catch {
                phase = .failed
                note = "読み込み失敗  \(error)"
                showSettings()
            }
        }
    }
    func display() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let f = screen.visibleFrame
        panel.ignoresMouseEvents = true
        let size = NSSize(width:message.isEmpty ? 166 : 325,height:38)
        panel.contentView = NSHostingView(rootView:StatusToast(c:self).frame(width:size.width,height:size.height))
        panel.setFrame(NSRect(x:f.midX-size.width/2,y:f.minY+30,width:size.width,height:size.height),display:true)
        panel.orderFrontRegardless()
    }
    @objc func toggle() {
        if phase == .starting { cancel(); return }
        if phase == .capturing {
            progress.total = mic?.stop().count ?? 0
            phase = .decoding
            updateMenu()
            return
        }
        guard phase == .idle, let model else {
            if phase == .loading || phase == .failed { showSettings() }
            return
        }
        dismissal?.cancel()
        panel.orderOut(nil)
        message = ""
        let dest = Target()
        refresh()
        guard micOK else { showSettings(); return }
        if dest.secure { note = "パスワード欄では録音できません"; showSettings(); return }
        target = dest
        live = LiveInput(dest)
        lastSync = .distantPast
        watch()
        let recorder = LiveMicrophone()
        recorder.onLevel = { [weak self, weak recorder] level in
            DispatchQueue.main.async {
                guard let self, let recorder, self.mic === recorder else { return }
                self.bars.removeFirst()
                self.bars.append(level)
            }
        }
        refreshDevices()
        guard let choice = MicChoice.resolve(devices,selected:inputID,
                system:systemInputID,meeting:meeting) else {
            toast("使えるマイクがありません。設定で選択してください")
            return
        }
        mic = recorder
        phase = .starting
        keys.cancelKey(true)
        display()
        recorder.onFailure = { [weak self, weak recorder] in
            DispatchQueue.main.async {
                guard let self, let recorder, self.mic === recorder, self.phase == .capturing else { return }
                self.cancel()
                self.toast("マイクが切断または中断されました")
            }
        }
        Task {
            do {
                try await Task.detached(priority:.userInitiated) {
                    try recorder.start(sampleRate:16000,deviceID:choice.id)
                }.value
            } catch {
                if self.mic === recorder { toast("マイクを開始できません。設定をご確認ください") }
                return
            }
            guard self.mic === recorder, self.phase == .starting else { _ = recorder.stop(); return }
            beginRecording(model,recorder,dest)
        }
    }
    private func beginRecording(_ model:HaasTranscriber,_ recorder:LiveMicrophone,_ dest:Target) {
        // Keep the prior result available if the new microphone failed to open.
        pending = ""
        menu.items[1].isHidden = true
        progress = TranscriptionProgress(estimate:progress.estimate)
        seconds = 0
        started = Date()
        bars = Array(repeating:0,count:36)
        text = ""
        phase = .capturing
        if playStartSound && !meeting {
            if let startSound {
                if startSound.isPlaying { startSound.stop() }
                startSound.play()
            } else {
                NSSound.beep()
            }
        }
        updateMenu()
        let mode = style
        let terms = useTerms ? try? Terms(termsList) : nil
        let previous = previousTask
        previousTask = nil
        task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let raw = try await recognize(model,recorder,terms:terms).trimmingCharacters(in:.whitespacesAndNewlines)
                try Task.checkCancellation()
                mic = nil
                text = SpeechCleanup.apply(terms?.format(raw) ?? raw)
                guard !raw.isEmpty else { rollbackDraft(); toast("音声を認識できませんでした"); return }
                if mode != .raw {
                    phase = .formatting
                    do {
                        let source = terms?.prepareForEditing(text) ?? text
                        let result = try await mode.apply(source)
                        try Task.checkCancellation()
                        editorState = .ready
                        text = terms?.format(result) ?? result
                    } catch {
                        guard !Task.isCancelled else { return }
                        if setupTask == nil {
                            switch error {
                            case LocalEditor.Failure.missing: editorState = .missing
                            case LocalEditor.Failure.tooLong: editorState = .original("長文のため原文を使用しました。")
                            case LocalEditor.Failure.invalid: editorState = .original("整形結果を確認できず原文を使用しました。")
                            case let e as URLError where e.code == .cannotConnectToHost: editorState = .offline
                            default: editorState = .original("整形できず原文を使用しました。")
                            }
                        }
                    }
                }
                guard AXIsProcessTrusted() else {
                    copyFallback()
                    return
                }
                if let live, live.attempted {
                    let value = Self.singleLine(text)
                    if live.stopped {
                        // Let asynchronous AX updates settle before deciding whether paste is safe.
                        try await Task.sleep(for:.milliseconds(250))
                        try Task.checkCancellation()
                        if live.reconcile(uninterrupted:uninterrupted) == .pasteOnce {
                            try await Task.sleep(for:.milliseconds(150))
                            try Task.checkCancellation()
                            if live.reconcile(uninterrupted:uninterrupted) == .pasteOnce {
                                await insert()
                                return
                            }
                        }
                    }
                    guard uninterrupted, live.sync(value) else {
                        copyFallback()
                        return
                    }
                    pending = value
                    menu.items[1].isHidden = false
                    reset()
                    return
                }
                guard live?.stopped != true, dest.matches(Target(),uninterrupted:uninterrupted) else {
                    copyFallback(); return
                }
                await insert()
            } catch {
                if Task.isCancelled { return }
                if phase == .capturing { _ = recorder.stop() }
                mic = nil
                rollbackDraft()
                copyFallback(partial:true)
            }
        }
    }
    // Use the shortest offline window on Intel. Leave some future context
    // when cutting continuous speech, and choose the quietest nearby boundary.
    static func nextBlock(_ audio:[Float], final:Bool) -> Int {
        if audio.count <= 80_000 { return final ? audio.count : 0 }
        let prefix = Array(audio.prefix(80_000))
        return splitAtQuietPoints(prefix,chunk:70_400,search:9_000,window:640)[0].count
    }

    func recognize(_ model:HaasTranscriber,_ recorder:LiveMicrophone,terms:Terms?) async throws -> String {
        let vocabulary = model.supportsVocabulary ? terms?.vocabulary : nil
        let recognitionMode = model.modes.contains("intended") ? "intended" : "verbatim"
        var offset = 0
        #if arch(x86_64)
        // One speculative pass per block. Never advance the audio cursor for a draft.
        var draftedAt = -1
        while true {
            try Task.checkCancellation()
            let last = phase != .capturing
            let audio = recorder.audioSoFar()
            let available = audio.count - offset
            if available > 80_000 || last {
                let data = Array(audio[offset..<min(offset+80_001,audio.count)])
                let count = Self.nextBlock(data,final:last)
                if count == 0 { break }
                progress.begin(count)
                let part = try await model.transcribe(Array(data.prefix(count)),mode:recognitionMode,vocabulary:vocabulary)
                try Task.checkCancellation()
                progress.finish()
                text += part
                updateDraft(text,terms:terms)
                offset += count
                if last && offset >= audio.count { break }
            } else if available >= 24_000, available < 56_000, offset != draftedAt,
                      let live, !live.stopped, uninterrupted {
                draftedAt = offset
                let draft = try await model.transcribe(Array(audio[offset...]),mode:recognitionMode,vocabulary:vocabulary)
                try Task.checkCancellation()
                updateDraft(text + draft,terms:terms)
            } else {
                try await Task.sleep(for:.milliseconds(40))
            }
        }
        return text
        #else
        let stream = try model.makeStreamSession(mode:recognitionMode,vocabulary:vocabulary)
        let chunk = stream.chunkFrames * stream.samplesPerFrame
        while true {
            try Task.checkCancellation()
            let last = phase != .capturing
            let samples = recorder.audioSince(offset)
            offset += samples.count
            try stream.push(samples)
            while stream.ready {
                progress.begin(chunk)
                _ = try await stream.step()
                try Task.checkCancellation()
                progress.finish()
                text = stream.text
                updateDraft(text,terms:terms)
            }
            if last { break }
            try await Task.sleep(for:.milliseconds(40))
        }
        progress.begin(max(0,offset-progress.completed))
        let result = try await stream.flush()
        try Task.checkCancellation()
        progress.finish()
        return result
        #endif
    }
    // Avoid injecting line breaks into terminals and chat fields.
    static func singleLine(_ value:String) -> String {
        value.split(whereSeparator: { $0.isNewline }).joined(separator:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func insert() async {
        guard phase != .pasting else { return }
        guard let target else { copyFallback(); return }
        text = Self.singleLine(text)
        guard !text.isEmpty else { toast("音声を認識できませんでした"); return }
        phase = .pasting
        keys.cancelKey(false)
        guard target.matches(Target(),uninterrupted:uninterrupted) else {
            copyFallback()
            return
        }
        if await Paste.insert(text,into:target,uninterrupted:uninterrupted) {
            pending = text
            menu.items[1].isHidden = false
            reset()
        }
        else {
            copyFallback()
        }
    }
    func cancel() {
        guard phase != .pasting else { return }
        if phase == .capturing { _ = mic?.stop() }
        rollbackDraft()
        // A cancelled decoder can still be using the shared Core ML model.
        // Cancelling a subsequent microphone startup must preserve that wait.
        if let task {
            previousTask = task
            task.cancel()
        }
        reset()
    }
    func reset() {
        unwatch()
        dismissal?.cancel()
        message = ""
        keys.cancelKey(false)
        panel.orderOut(nil)
        panel.contentView = nil
        task = nil
        mic = nil
        live = nil
        target = nil
        text = ""
        note = "音声モデルの準備完了"
        phase = .idle
        updateMenu()
    }
}
