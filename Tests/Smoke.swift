import AppKit
import SwiftUI
@main struct Smoke {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let c = Controller()
        let terms = try Terms(Terms.defaults)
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
        print("OK: technical terminology, code, custom readings, unrelated guitar")
        let settings = NSHostingView(rootView:SettingsView(c:c))
        precondition(settings.fittingSize == NSSize(width:490,height:580))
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
        let raw = "テストです。"
        let result = try await Style.raw.apply(raw)
        precondition(result == raw)
        c.text = raw
        for review in [false,true] {
            let size = NSSize(width:480,height:review ? 290 : 145)
            c.phase = review ? .review : .capturing
            let panel = NSHostingView(rootView:Overlay(c:c,review:review).frame(width:size.width,height:size.height))
            precondition(panel.fittingSize == size)
        }
        c.phase = .review
        c.cancel()
        precondition(c.text.isEmpty && c.phase == .idle)
        print("OK: right command, modifiers, interrupt, toast, settings, overlay, preview, raw text, cancel")
    }
}
