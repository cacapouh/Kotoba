import SwiftUI
import UniformTypeIdentifiers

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
                    Text("日本人エンジニアのための音声入力").foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(.horizontal,24).padding(.vertical,18)
            Form {
                Section {
                    Picker("録音を開始・終了",selection: Binding(get:{c.shortcut}, set:c.bind)) {
                        ForEach(Keys.choices.indices,id:\.self) { i in Text(Keys.choices[i]).tag(i) }
                    }
                    if !c.bound { Text("使用中のキーです。別の組み合わせを選んでください。").foregroundStyle(.orange) }
                    VStack(alignment:.leading,spacing:5) {
                        Toggle("会議モード",isOn:$c.meeting).disabled(!c.canChangeInput)
                        Text("録音開始音を消します。マイクが「自動」のときだけ内蔵マイクを優先します。")
                            .font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    }
                    Picker("入力デバイス",selection:$c.inputID) {
                        Text(c.automaticInputLabel).tag("")
                        ForEach(c.devices) { device in
                            Text(device.name).tag(device.id)
                        }
                        if !c.inputID.isEmpty && !c.devices.contains(where: { $0.id == c.inputID }) {
                            Text("未接続").tag(c.inputID)
                        }
                    }.disabled(!c.canChangeInput)
                    if !c.meeting {
                        Toggle("録音開始時に音を鳴らす",isOn:$c.playStartSound)
                    }
                    HStack {
                        Toggle("開発用語の辞書を使う",isOn:$c.useTerms)
                        Spacer()
                        Button(c.proposal == nil ? "辞書を編集…" : "辞書を編集…（MCP）") { editingTerms = true }
                    }
                    Picker("文章整形",selection:$c.style) {
                        ForEach(Style.allCases,id:\.rawValue) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }.disabled(c.phase != .idle && c.phase != .failed)
                    if c.style != .raw { EditorSetup(c:c) }
                }
                Section {
                    permission("マイク", "mic", c.micOK, true)
                    permission("アクセシビリティ", "keyboard", c.access, false)
                } header: { Text("アクセス許可") } footer: {
                    if c.micOK && !c.access {
                        Text("次はアクセシビリティを許可します。システム設定でKotobaをオンにしてください。")
                    } else {
                        Text("入力欄にカーソルを置いて録音を開始。終了も同じ操作です。Escで取り消せます。")
                    }
                }
                Section {
                    HStack {
                        if c.phase == .loading { ProgressView().controlSize(.small) }
                        else { Image(systemName:"internaldrive") }
                        Text(c.note).lineLimit(3)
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
        }.frame(width:500,height:680)
        .sheet(isPresented:$editingTerms) { EditTerms(c:c, draft:c.termsList) }
    }
    func permission(_ title:String, _ symbol:String, _ ok:Bool, _ microphone:Bool) -> some View {
        HStack {
            Label(title,systemImage:symbol)
            Spacer()
            if ok { Label("許可済み",systemImage:"checkmark.circle.fill").foregroundStyle(.green) }
            else if microphone && c.requestingMic { ProgressView().controlSize(.small) }
            else if !microphone && (c.micOK || c.requestedAccess) {
                Button(c.requestedAccess ? "システム設定を開く…" : "アクセシビリティを許可…"){ c.permission(false) }.buttonStyle(.borderedProminent)
            } else { Button("許可する"){c.permission(microphone)}.disabled(c.requestingMic) }
        }
    }
}

private struct EditorSetup: View {
    @ObservedObject var c:Controller
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Gemma 3 4B · Google").font(.headline)
            Text("録音後にこのMacのOllamaで整形します。使えないときは原文を入力します。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            switch c.editorState {
            case .unchecked, .checking:
                ProgressView().controlSize(.small)
            case .ready:
                Label("準備完了",systemImage:"checkmark.circle").foregroundStyle(.green)
            case .offline:
                Text("Ollamaをインストールして起動してください。")
                HStack {
                    Link("Ollamaを入手",destination:URL(string:"https://ollama.com/download/mac")!)
                    Button("再確認") { c.checkEditor() }
                }
            case .missing, .failed:
                if c.editorState == .failed { Text("取得できませんでした。Ollamaと通信環境を確認してください。") }
                HStack {
                    Button("モデルを取得（約3.4 GB）") { c.checkEditor(download:true) }
                    Link("Gemmaの利用条件",destination:URL(string:"https://ai.google.dev/gemma/terms")!)
                }
            case .downloading(let label):
                HStack {
                    ProgressView().controlSize(.small)
                    Text(label)
                    Button("中止") { c.stopSetup(); c.checkEditor() }
                }
            case .original(let reason):
                Text(reason)
                Button("接続を確認") { c.checkEditor() }
            }
        }.font(.callout).buttonStyle(.bordered)
        .onAppear { if c.editorState == .unchecked { c.checkEditor() } }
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
                Text(c.phase == .starting ? "マイク準備中…" : c.phase == .formatting ? "整形中…" : "入力中…")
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
    @State private var pendingImport: TermImport?
    @State private var importError: String?
    @State private var applied: URL?
    @State private var reviewing: URL?
    private func removeProposal(_ url:URL) {
        do { try FileManager.default.removeItem(at:url); c.proposal = Proposals.pending() }
        catch { importError = "候補ファイルを削除できませんでした。" }
    }
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("開発用語の辞書").font(.title2.bold())
                Spacer()
                Button("CSVを読み込む…", action:selectCSV)
            }
            if let file = c.proposal, applied == nil {
                HStack {
                    Button("MCPの候補を確認…") {
                        do {
                            let csv = try TermImport.read(file)
                            pendingImport = try TermImport(csv:csv,draft:draft)
                            reviewing = file
                        } catch { importError = error.localizedDescription }
                    }
                    Spacer()
                    Button("候補を破棄",role:.destructive) { removeProposal(file) }
                }
            }
            Text("1行に1語、表記と読みを入力してください。複数の読みは「、」で区切ります。")
            Text("編集欄の例　GitHub=ギットハブ、ギットハヴ").foregroundStyle(.secondary)
            TextEditor(text:$draft).font(.system(size:14,design:.monospaced))
                .padding(6).background(.background,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(.secondary.opacity(0.3)))
            if invalid { Text("表記を確認してください。500行以内、1行200文字までです。").foregroundStyle(.orange) }
            HStack {
                Button("標準の辞書に戻す") { draft = Terms.defaults; invalid = false }
                Spacer()
                Button("キャンセル"){ dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard (try? Terms(draft)) != nil else { invalid = true; return }
                    c.termsList = draft
                    if let applied { removeProposal(applied) }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width:510,height:490)
        .alert("CSVを読み込めません",isPresented:Binding(get:{importError != nil},set:{if !$0 { importError = nil }})) {
            Button("閉じる",role:.cancel) {}
        } message: { Text(importError ?? "") }
        .sheet(item:$pendingImport) { plan in
            VStack(alignment:.leading,spacing:12) {
                Text("読み込む用語を確認").font(.title2.bold())
                Text("新規 \(plan.created)語　読みの追加 \(plan.updated)語　重複 \(plan.skipped)行")
                if !plan.conflicts.isEmpty {
                    Text("既存の表記を優先し、競合した読みを除外しました。").foregroundStyle(.orange)
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        if !plan.conflicts.isEmpty {
                            Text(plan.conflicts.joined(separator:"\n")).foregroundStyle(.orange)
                        }
                        Text(plan.changes.isEmpty ? "追加できる用語はありません。" : plan.changes.joined(separator:"\n"))
                            .textSelection(.enabled)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.padding(10).background(.background,in:RoundedRectangle(cornerRadius:8))
                Text("編集欄で「保存」を押すまで辞書は変更されません。").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("キャンセル"){ pendingImport = nil }.keyboardShortcut(.cancelAction)
                    Button("編集欄に反映"){
                        if let reviewing { applied = reviewing }
                        draft = plan.merged
                        invalid = false
                        pendingImport = nil
                    }.buttonStyle(.borderedProminent).disabled(plan.changes.isEmpty)
                }
            }.padding(20).frame(width:475,height:420)
        }
    }

    private func selectCSV() {
        reviewing = nil
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.commaSeparatedText]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.prompt = "読み込む"
        picker.message = "1列目に表記、2列目に読みを記入したCSVを選択してください。"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            pendingImport = try TermImport(csv:TermImport.read(url),draft:draft)
        } catch { importError = error.localizedDescription }
    }
}
