import SwiftUI

private let mint = Color(red:0.26,green:0.89,blue:0.74)
private let ink = Color(red:0.055,green:0.11,blue:0.16)

struct SettingsView: View {
    @State private var editingTerms = false
    @ObservedObject var c: Controller
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                Image(systemName:"waveform").font(.system(size:30,weight:.semibold)).foregroundStyle(mint)
                    .frame(width:58,height:58).background(ink,in:RoundedRectangle(cornerRadius:16))
                VStack(alignment:.leading,spacing:4) {
                    Text("Kotoba").font(.system(size:25,weight:.bold,design:.rounded))
                    Text("Macの中だけで動く、日本語の音声入力").foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(.horizontal,24).padding(.vertical,18)
            Form {
                Section {
                    Picker("録音を開始・終了",selection: Binding(get:{c.shortcut}, set:c.bind)) {
                        ForEach(Keys.choices.indices,id:\.self) { i in Text(Keys.choices[i]).tag(i) }
                    }
                    if !c.bound { Text("使用中のキーです。別の組み合わせを選んでください。").foregroundStyle(.orange) }
                    Toggle("入力前に内容を確認する",isOn:$c.preview)
                    HStack {
                        Toggle("開発用語の辞書を使う",isOn:$c.useTerms)
                        Spacer()
                        Button("辞書を編集…") { editingTerms = true }
                    }
                    Picker("文章整形",selection:$c.style) {
                        ForEach(Style.allCases,id:\.rawValue) { mode in
                            Text(mode.label).tag(mode).disabled(mode != .raw && !c.ai)
                        }
                    }
                } footer: {
                    Text(c.ai ? "文章整形にはApple Intelligenceの端末内モデルを使います。" : "文章整形はApple Intelligence対応のMac（macOS 26以降）で利用できます。")
                }
                Section {
                    permission("マイク", "mic", c.micOK, true)
                    permission("アクセシビリティ", "keyboard", c.access, false)
                } header: { Text("アクセス許可") } footer: {
                    Text("入力欄にカーソルを置いて録音を開始。終了も同じ操作です。Escで取り消せます。")
                }
                Section {
                    HStack {
                        if c.phase == .loading { ProgressView().controlSize(.small) }
                        else { Image(systemName:"internaldrive") }
                        Text(c.phase == .review ? "入力内容を確認中" : c.note).lineLimit(3)
                        Spacer()
                        if c.phase == .failed { Button("再試行"){c.load()} }
                        else { Text("Haas-ja v1.5").foregroundStyle(.secondary) }
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Label("録音・文字起こしの履歴なし",systemImage:"lock.shield").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("閉じる"){c.settings.close()}.keyboardShortcut(.defaultAction)
            }.padding([.horizontal,.bottom],22)
        }.frame(width:490,height:580)
        .sheet(isPresented:$editingTerms) { EditTerms(c:c, draft:c.termsList) }
    }
    func permission(_ title:String, _ symbol:String, _ ok:Bool, _ microphone:Bool) -> some View {
        HStack {
            Label(title,systemImage:symbol)
            Spacer()
            if ok { Label("許可済み",systemImage:"checkmark.circle.fill").foregroundStyle(.green) }
            else { Button("許可する"){c.permission(microphone)} }
        }
    }
}

struct Overlay: View {
    @ObservedObject var c: Controller
    let review: Bool
    var label: String {
        switch c.phase {
        case .formatting: return "文章を整えています"
        case .decoding: return "認識中"
        case .review: return "入力内容の確認"
        default: return "録音中"
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                Circle().fill(c.phase == .capturing ? Color.red : mint).frame(width:9,height:9)
                Text(label).bold()
                Spacer()
                Text(String(format:"%02d:%02d",c.seconds/60,c.seconds%60)).monospacedDigit().foregroundStyle(.secondary)
                Button { c.cancel() } label:{Image(systemName:"xmark.circle.fill").font(.title3)}
                    .buttonStyle(.plain).help("取り消す（Esc）")
            }
            if review {
                Text(c.note).font(.callout).foregroundStyle(mint).lineLimit(2)
                TextEditor(text:$c.text).font(.system(size:16)).scrollContentBackground(.hidden)
                    .padding(8).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                HStack {
                    Button("原文に戻す"){c.text = c.original}.disabled(c.original.isEmpty || c.original == c.text)
                    Spacer()
                    Button("コピー"){Paste.copy(c.text); c.reset()}.disabled(c.text.isEmpty)
                    Button("入力する"){Task { await c.insert() }}.buttonStyle(.borderedProminent)
                        .tint(Color.teal).disabled(c.text.isEmpty || !c.access)
                }
            } else {
                Text(c.text.isEmpty ? "お話しください…" : c.text)
                    .font(.system(size:17,weight:.medium)).lineLimit(2).truncationMode(.head)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                HStack(spacing:3) {
                    ForEach(c.bars.indices,id:\.self) { n in
                        Capsule().fill(mint.opacity(0.4+Double(n)/60)).frame(width:3,height:3+CGFloat(c.bars[n])*22)
                    }
                    Spacer()
                    if c.phase == .capturing {
                        Button { c.toggle() } label: { Label("終了  "+Keys.choices[c.shortcut],systemImage:"stop.fill") }
                    } else { ProgressView().controlSize(.small) }
                }.frame(height:26)
            }
        }.padding(.horizontal,20).padding(.vertical,16)
        .background(ink.opacity(0.94)).background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius:22))
        .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme,.dark)
    }
}


struct StatusToast: View {
    @ObservedObject var c: Controller
    var body: some View {
        HStack(spacing:9) {
            if !c.message.isEmpty {
                Text(c.message).lineLimit(1).minimumScaleFactor(0.83)
            } else if c.phase == .capturing {
                Circle().fill(.red).frame(width:8,height:8)
                Text("録音中")
                HStack(spacing:2) {
                    ForEach(30..<36,id:\.self) { n in
                        Capsule().fill(mint).frame(width:2,height:3+CGFloat(c.bars[n])*14)
                    }
                }
                Text(String(format:"%02d:%02d",c.seconds/60,c.seconds%60)).monospacedDigit()
            } else if c.phase == .decoding {
                VStack(spacing:4) {
                    Text("文字起こし中…").font(.system(size:11,weight:.medium))
                    TimelineView(.periodic(from:.now,by:0.06)) { tick in
                        let fraction = c.progress.fraction(at:tick.date)
                        ZStack(alignment:.leading) {
                            Capsule().fill(.white.opacity(0.22))
                            Capsule().fill(mint).frame(width:122 * fraction)
                        }
                        .frame(width:122,height:3)
                        .accessibilityElement()
                        .accessibilityLabel("文字起こしの進捗の目安")
                        .accessibilityValue(Text(fraction,format:.percent))
                    }
                }
            } else {
                ProgressView().controlSize(.small)
                Text(c.phase == .formatting ? "整形中…" : "入力中…")
            }
        }
        .font(.system(size:12,weight:.medium)).foregroundStyle(.white)
        .padding(.horizontal,15).frame(height:36)
        .background(ink.opacity(0.93),in:Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
        .environment(\.colorScheme,.dark)
    }
}


private struct EditTerms: View {
    @ObservedObject var c: Controller
    @State var draft: String
    @State private var invalid = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("開発用語の辞書").font(.title2.bold())
            Text("1行に1語、表記と読みを入力してください。複数の読みは「、」で区切ります。")
            Text("例　GitHub=ギットハブ、ギットハヴ").foregroundStyle(.secondary)
            TextEditor(text:$draft).font(.system(size:14,design:.monospaced))
                .padding(6).background(.background,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(.secondary.opacity(0.3)))
            if invalid { Text("表記を確認してください。200行以内、1行200文字までです。").foregroundStyle(.orange) }
            HStack {
                Button("標準の辞書に戻す") { draft = Terms.defaults; invalid = false }
                Spacer()
                Button("キャンセル"){ dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard (try? Terms(draft)) != nil else { invalid = true; return }
                    c.termsList = draft
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width:485,height:460)
    }
}
