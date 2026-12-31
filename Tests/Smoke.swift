import AVFoundation
import CoreAudio
import AppKit
import SwiftUI
@main struct Smoke {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let bt = MicChoice(id:"bt",name:"headset",transport:kAudioDeviceTransportTypeBluetooth)
        let internalMic = MicChoice(id:"in",name:"built-in",transport:kAudioDeviceTransportTypeBuiltIn)
        let usb = MicChoice(id:"usb",name:"external",transport:kAudioDeviceTransportTypeUSB)
        let devices = [bt,internalMic,usb]
        for meeting in [false, true] {
            for mic in devices {
                precondition(MicChoice.resolve(devices,selected:mic.id,system:"usb",meeting:meeting) == mic)
            }
            precondition(MicChoice.resolve(devices,selected:"missing",system:"bt",meeting:meeting) == nil)
            precondition(MicChoice.resolve(devices,selected:"",system:"bt",meeting:meeting) == internalMic)
            precondition(MicChoice.resolve([bt],selected:"",system:"bt",meeting:meeting) == bt)
            precondition(MicChoice.resolve([],selected:"",system:nil,meeting:meeting) == nil)
        }
        precondition(MicChoice.resolve(devices,selected:"",system:"usb",meeting:false) == usb)
        precondition(MicChoice.resolve(devices,selected:"",system:"usb",meeting:true) == internalMic)
        print("OK: explicit microphone selection, automatic routing and disconnected devices")
        let stereo = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let pcm = AVAudioPCMBuffer(pcmFormat:stereo,frameCapacity:4800)!
        pcm.frameLength = 4800
        for channel in 0..<2 {
            for i in 0..<4800 { pcm.floatChannelData![channel][i] = sin(Float(i)*0.1) }
        }
        var sample: CMSampleBuffer?
        precondition(CMAudioSampleBufferCreateWithPacketDescriptions(allocator:kCFAllocatorDefault,
            dataBuffer:nil,dataReady:false,makeDataReadyCallback:nil,refcon:nil,
            formatDescription:stereo.formatDescription,sampleCount:4800,presentationTimeStamp:.zero,
            packetDescriptions:nil,sampleBufferOut:&sample) == noErr)
        precondition(CMSampleBufferSetDataBufferFromAudioBufferList(sample!,blockBufferAllocator:kCFAllocatorDefault,
            blockBufferMemoryAllocator:kCFAllocatorDefault,flags:0,bufferList:pcm.audioBufferList) == noErr)
        precondition(CMSampleBufferSetDataReady(sample!) == noErr)
        let recorder = LiveMicrophone()
        // The resampler buffers some frames internally, especially at startup.
        for _ in 0..<10 { recorder.consume(sample!) }
        let mono = recorder.audioSoFar()
        precondition((15500...16000).contains(mono.count) && mono.contains { $0 > 0.5 })
        print("OK: 48 kHz stereo to 16 kHz mono")
        let editor = NSTextView(frame:NSRect(x:0,y:0,width:600,height:100))
        editor.string = "前🍏後"
        editor.setSelectedRange(NSRange(location:3,length:0))
        var range = DictationRange("前🍏後",caret:3)!
        precondition(DictationRange("🍏",caret:1) == nil)
        precondition(range.matches("前🍏後",3))
        for next in ["ギット","GitHub","GitHub🍋開く","GitHub🍋を開く",""] {
            let (span,delta) = range.change(to:next)
            let input = (range.prefix + range.written + range.suffix) as NSString
            let edited = input.replacingCharacters(in:NSRange(location:span.location,length:span.length),with:delta)
            if span.length > 0 {
                editor.setAccessibilitySelectedTextRange(NSRange(location:span.location,length:span.length))
            }
            editor.setAccessibilitySelectedText(delta)
            range.written = next
            precondition(editor.string == edited && editor.selectedRange().length == 0)
            precondition(range.matches(editor.string,editor.selectedRange().location))
            precondition(range.matches(edited,range.caret))
            precondition(!range.matches(edited,range.caret+1) && !range.matches(edited+"別",range.caret))
        }
        precondition(SpeechCleanup.apply("できる、できることってって何？") == "できることって何？")
        precondition(SpeechCleanup.apply("行ってって言った") == "行ってって言った")
        print("OK: UTF-16 insertion, revisions, cancellation, external edits, speech cleanup")
        let empty = DictationRange("",caret:0)!
        precondition(LiveInput.recovery(original:empty,requested:"仮",confirmed:false,source:"",caret:0,uninterrupted:true) == .pasteOnce)
        precondition(LiveInput.recovery(original:empty,requested:"仮",confirmed:false,source:"仮",caret:1,uninterrupted:true) == .resume)
        precondition(LiveInput.recovery(original:empty,requested:"仮",confirmed:false,source:"別",caret:1,uninterrupted:true) == .stop)
        precondition(LiveInput.recovery(original:empty,requested:"仮",confirmed:true,source:"",caret:0,uninterrupted:true) == .stop)
        precondition(LiveInput.recovery(original:empty,requested:"仮",confirmed:false,source:"",caret:0,uninterrupted:false) == .stop)
        let existing = DictationRange("前後",caret:1)!
        precondition(LiveInput.recovery(original:existing,requested:"仮",confirmed:false,source:"前後",caret:0,uninterrupted:true) == .stop)
        print("OK: ignored initial AX draft, delayed write, changed text, moved caret, interrupted input")
        let c = Controller()
        let terms = try Terms(Terms.defaults)
        precondition(terms.vocabulary.words.count == 200)
        let team = try TermImport.read(URL(fileURLWithPath:"Examples/team.csv"))
        let add = try TermImport(csv:team,draft:Terms.defaults)
        precondition(add.created == 3 && add.updated == 0 && add.conflicts.isEmpty)
        let again = try TermImport(csv:team,draft:add.merged)
        precondition(again.skipped == 3 && again.changes.isEmpty)
        let mixed = try TermImport(csv:"\u{feff}word,reading\r\ngithub,ギトハブ\r\nNewName,ギットハブ\r\nKit,\"キット,キットツー\"\r\nSecond",draft:"GitHub=ギットハブ")
        precondition(mixed.updated == 1 && mixed.created == 2 && mixed.conflicts.count == 1)
        precondition(mixed.merged.contains("Kit=キット、キットツー"))
        let malformed = ["","表記,読み","A,B,C","=A,読み",",空","A,\"閉じない"]
        for csv in malformed { precondition((try? TermImport(csv:csv,draft:"")) == nil) }
        let all = try TermImport(csv:TermImport.read(URL(fileURLWithPath:"Examples/engineering.csv")),draft:"")
        precondition(all.created == 200 && all.conflicts.isEmpty)
        print("OK: 200 presets, CSV import, conflicts, duplicates, malformed rows")
        precondition(terms.format("vsコードでgithを開く。") == "VS CodeでGitHubを開く。")
        precondition(terms.format("このギターブリポストリをパブリックにする") == "このGitHubリポジトリをパブリックにする")
        precondition(terms.format("ギターを弾く。ギターブランド") == "ギターを弾く。ギターブランド")
        precondition(terms.format("ギットハブのリポストリ") == "GitHubのリポジトリ")
        precondition(terms.format("ブイエスコードでgithubを開く") == "VS CodeでGitHubを開く")
        let literal = "https://github.com/me/github と `github` と git status"
        precondition(terms.format(literal) == literal)
        let custom = try Terms("MyKit＝マイキット、まいきっと")
        precondition(custom.format("マイキットを開く") == "MyKitを開く")
        precondition(custom.format("ギターブリポストリ") == "ギターブリポストリ")
        precondition(terms.prepareForEditing("モデルのスイカ学習を試す") == "モデルの追加学習を試す")
        for literal in ["スイカ学習の教材アプリ","スイカ学習。別のモデル。","「スイカ学習」のアプリ","アプリで `スイカ学習`"] {
            precondition(terms.prepareForEditing(literal) == literal)
        }
        let fruit = try Terms("スイカ学習=すいかがくしゅう")
        precondition(fruit.prepareForEditing("アプリでスイカ学習") == "アプリでスイカ学習")
        print("OK: technical terminology, code, custom readings, unrelated guitar")
        let settings = NSHostingView(rootView:SettingsView(c:c))
        precondition(settings.fittingSize == NSSize(width:500,height:680))
        var taps = DoubleCommand()
        func tap(_ time:Double, right: Bool = true, mixed: Bool = false, duration:Double = 0.08) -> Bool {
            precondition(!taps.event(right:right,pressed:true,mixed:mixed,at:time))
            return taps.event(right:right,pressed:false,mixed:mixed,at:time+duration)
        }
        precondition(!tap(0) && tap(0.22))
        precondition(!tap(1,right:false) && !tap(1.2,right:false))
        precondition(!tap(2) && !tap(3) && !tap(3.15,mixed:true))
        precondition(!tap(4,duration:0.7) && !tap(4.8))
        taps.interrupt()
        precondition(!tap(5) && tap(5.15))
        c.phase = .capturing
        let toast = NSHostingView(rootView:StatusToast(c:c).frame(width:166,height:38))
        precondition(toast.fittingSize == NSSize(width:166,height:38))
        c.phase = .decoding
        c.progress.total = 80_000
        c.progress.begin(40_000)
        let first = c.progress.fraction(at:c.progress.started)
        let mid = c.progress.fraction(at:c.progress.started.addingTimeInterval(1))
        precondition(first == 0 && mid > 0 && mid < 0.5)
        c.progress.finish()
        precondition(c.progress.fraction(at:Date()) == 0.5)
        c.progress.begin(40_000)
        precondition(c.progress.fraction(at:Date().addingTimeInterval(100)) < 1)
        c.progress.finish()
        precondition(c.progress.fraction(at:Date()) == 1)
        let indicator = NSHostingView(rootView:StatusToast(c:c).frame(width:166,height:38))
        precondition(indicator.fittingSize == NSSize(width:166,height:38))
        for length in [0,320,67912,80000,80001,173001,500000] {
            let audio = Array(repeating:Float(0),count:length)
            var offset = 0
            while offset < length {
                let block = Controller.nextBlock(Array(audio.dropFirst(offset).prefix(80001)),final:true)
                precondition(block > 0 && block <= 80000)
                offset += block
            }
            precondition(offset == length)
        }
        print("OK: progress boundaries, toast dimensions, chunk coverage")
        precondition(Paste.confirmed("入力",previous:"前後",after:"前入力後",caret:3))
        precondition(Paste.confirmed("🍎",previous:"",after:"🍎",caret:2))
        precondition(!Paste.confirmed("語",previous:"語",after:"語",caret:1))
        precondition(!Paste.confirmed("声",previous:"",after:"",caret:1))
        precondition(!Paste.confirmed("声",previous:nil,after:nil,caret:1))
        precondition(!Paste.confirmed("語",previous:"語",after:"語abc",caret:4))
        print("OK: paste verification and ignored writes")
        precondition(!Target.acceptsPaste(role:"AXButton",hasSelection:false,editable:false))
        precondition(!Target.acceptsPaste(role:nil,hasSelection:false,editable:false))
        precondition(Target.acceptsPaste(role:"AXTextField",hasSelection:false,editable:false))
        precondition(Target.acceptsPaste(role:"AXWebArea",hasSelection:false,editable:true))
        precondition(Target.acceptsPaste(role:"AXGroup",hasSelection:true,editable:false))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        while c.menu.items.count < 2 { c.menu.addItem(NSMenuItem()) }
        c.text = "前🍏\n後"
        c.copyFallback { Paste.copy($0, to:board) }
        precondition(board.string(forType:.string) == "前🍏 後")
        precondition(c.message == "コピーしました" && c.pending == "前🍏 後")
        precondition(c.phase == .idle && !c.menu.items[1].isHidden)
        c.text = "再試行"
        c.copyFallback { _ in false }
        precondition(c.message.contains("コピーできません") && c.pending == "再試行")
        c.text = "途中"
        c.copyFallback(partial:true) { Paste.copy($0, to:board) }
        precondition(c.message == "途中の結果をコピーしました")
        c.text = "  "
        c.copyFallback { _ in fatalError("Empty transcript overwrote clipboard") }
        precondition(board.string(forType:.string) == "途中")
        c.reset()
        print("OK: automatic clipboard fallback, failed copy, partial and empty results")
        let raw = "テストです。"
        let result = try await Style.raw.apply(raw)
        precondition(result == raw)
        c.text = raw
        precondition(Controller.singleLine("テストです。") == raw)
        precondition(Controller.singleLine("A\r\nB\nC") == "A B C")
        c.devices = [internalMic]
        precondition(c.automaticInputLabel == "自動（built-in）")
        c.phase = .capturing
        c.cancel()
        precondition(c.text.isEmpty && c.phase == .idle)
        let draining = Task<Void,Never> { try? await Task.sleep(for:.milliseconds(200)) }
        c.task = draining
        c.phase = .decoding
        c.cancel()
        precondition(draining.isCancelled && c.previousTask != nil)
        c.pending = "前の文字起こし"
        c.phase = .starting
        c.cancel()
        precondition(c.pending == "前の文字起こし")
        precondition(c.previousTask != nil, "Cancelling startup lost the previous decoder task")
        await draining.value
        print("OK: right command, modifiers, interrupt, toast, settings, input device, single-line paste, raw text, cancel")
    }
}
