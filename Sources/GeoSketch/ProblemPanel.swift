import AppKit
import SwiftUI
import GeoKernel

/// 画板左边的题目栏：平时显示排好的题目，双击（或点“编辑”）改文字
struct ProblemPanel<Host: ProblemHost>: View {
    @ObservedObject var host: Host
    /// 从 Word 导入（三维画板没有）
    var importWord: (() -> Void)?
    @AppStorage("problemWidth") private var width = 300.0
    @AppStorage("problemSize") private var size = 17.0
    @State private var editing = false
    @State private var draft = ""
    @State private var field = UUID()
    @State private var pendingSave: Task<Void, Never>?
    @State private var dragFrom: Double?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                bar
                Divider()
                if editing { editor } else if let t = host.sketch.problem { reading(t) } else { empty }
            }
            .frame(width: width)
            .background(Color(nsColor: .textBackgroundColor))
            grip
        }
        .onDisappear { save() }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            Text("题目").font(.headline)
            Spacer()
            if editing {
                Button("完成") { finish() }.keyboardShortcut(.return, modifiers: .command).help("⌘↩")
            } else {
                Button { size = max(12, size - 2) } label: { Image(systemName: "textformat.size.smaller").frame(width: 22, height: 20) }
                    .help("字小一点").accessibilityLabel("字小一点").disabled(size <= 12)
                Button { size = min(40, size + 2) } label: { Image(systemName: "textformat.size.larger").frame(width: 22, height: 20) }
                    .help("字大一点").accessibilityLabel("字大一点").disabled(size >= 40)
                Button { edit() } label: { Image(systemName: "pencil").frame(width: 22, height: 20) }.help("改题目").accessibilityLabel("改题目")
                Button { host.problemOpen = false } label: { Image(systemName: "xmark").frame(width: 22, height: 20) }.help("收起题目栏，题目还在").accessibilityLabel("收起题目栏")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 34)
    }

    private func reading(_ t: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: size * 0.55) {
                ForEach(Array(t.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    if !line.allSatisfy(\.isWhitespace) {
                        MathText(line, size: size, maxWidth: width - 28).font(.system(size: size)).lineSpacing(size * 0.3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { edit() })
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $draft)
                .font(.system(size: 14)).lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(8)
                .focused($focused)
                .onChange(of: draft) { _, _ in
                    // 停下来就存进画板，不用等点“完成”
                    pendingSave?.cancel()
                    pendingSave = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { save() } }
                }
            Divider()
            Text("公式写在两个 $ 中间，例如 $\\frac{1}{2}$").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 7)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("把题目放在图旁边，讲课时一起看。题目和画板存在同一个文件里。").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("写题目") { edit() }
            if let importWord { Button("从 Word 导入…", action: importWord).help("每道题一个标签页，题里的图放到画板上") }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    private var grip: some View {
        Divider().overlay {
            Color.clear.frame(width: 9).contentShape(Rectangle())
                .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
                    if dragFrom == nil { dragFrom = width }
                    width = min(620, max(200, (dragFrom ?? width) + g.translation.width))
                }.onEnded { _ in dragFrom = nil })
        }
    }

    private func edit() {
        draft = host.sketch.problem ?? ""
        editing = true
        FieldCommit.begin(field) { finish() }
        DispatchQueue.main.async { focused = true }
    }
    private func save() {
        pendingSave?.cancel()
        if editing { host.setProblem(draft) }
    }
    private func finish() {
        save()
        FieldCommit.end(field)
        editing = false
    }
}

/// 从 Word 文档里读到的题目
struct WordImport: Identifiable {
    let id = UUID()
    var name: String
    var result: DocxText.Result
}

/// 选要哪些题：每道题一张画板（标签页）
struct WordImportSheet: View {
    @ObservedObject var editor: EditorModel
    let word: WordImport
    @State private var chosen: Set<Int>
    @Environment(\.dismiss) private var dismiss

    /// 一次开太多标签页不好找，默认先选前十道
    static let first = 10

    init(editor: EditorModel, word: WordImport) {
        self.editor = editor; self.word = word
        _chosen = State(initialValue: Set(0..<min(Self.first, word.result.problems.count)))
    }

    var body: some View {
        let list = word.result.problems
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("从 Word 导入题目").font(.headline)
                Text("“\(word.name)”里有 \(list.count) 道题。每道题一个标签页，题目在左边，图在画板上。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List {
                ForEach(list.indices, id: \.self) { i in
                    Toggle(isOn: Binding(get: { chosen.contains(i) }, set: { if $0 { chosen.insert(i) } else { chosen.remove(i) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(list[i].title).fontWeight(.medium)
                                if !list[i].pictures.isEmpty { Text("\(list[i].pictures.count) 张图").font(.caption).foregroundStyle(.secondary) }
                            }
                            MathText(list[i].text.replacingOccurrences(of: "\n", with: " "), size: 12, maxWidth: 380, dim: true).font(.system(size: 12)).lineLimit(2)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            if word.result.lostFormulas > 0 {
                Text("有 \(word.result.lostFormulas) 个公式是用 MathType 插入的，读不出来，文字里写着“\(DocxText.formulaMark)”，要自己补上。Word 自带的公式不受影响。")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(chosen.count == list.count ? "全不选" : "全选") { chosen = chosen.count == list.count ? [] : Set(list.indices) }
                if chosen.contains(where: { !list[$0].pictures.isEmpty }) {
                    Button("只要图") { dismiss(); editor.importPictures(chosen.sorted().flatMap { list[$0].pictures }) }.help("不要文字，把所选题目里的图放进现在这张画板")
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("导入 \(chosen.count) 道题") {
                    dismiss()
                    editor.importProblems(chosen.sorted().map { list[$0] })
                }
                .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

extension EditorModel {
    /// 第一道放进现在这张空画板，其余各开一个标签页
    func importProblems(_ list: [DocxText.Problem]) {
        var boards = list.map { p in (title: p.title, made: ProblemBoard.sketch(p.text, p.pictures)) }
        let unusable = boards.map(\.made.unusable).reduce(0, +)
        var here: String?
        if isBlankBoard, let first = boards.first {
            fillBoard(with: first.made.sketch)
            here = first.title
            boards.removeFirst()
        }
        BoardTabs.open(boards.map { ($0.title, $0.made.sketch) }, from: self, titled: here)
        status.message = "已导入 \(list.count) 道题" + (unusable > 0 ? "。有 \(unusable) 张图是 WMF、EMF 格式，放不进来，可以截图后粘贴" : "")
    }

    func importPictures(_ pictures: [Data]) {
        let r = ProblemBoard.sketch("", pictures).sketch
        guard !r.objects.isEmpty else { status.message = "这些图是 WMF、EMF 格式，放不进来，可以截图后粘贴"; return }
        Clipboard.insert(.init(objects: r.objects), into: self)
        status.message = "已从 Word 文档放进 \(pictures.count) 张图"
    }

    /// 题目栏里的“从 Word 导入”
    func importWord() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "docx")].compactMap { $0 }
        panel.message = "选择 Word 文档（.docx），按题号分开，每道题一个标签页"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Clipboard.importFile(url, into: self)
    }
}
