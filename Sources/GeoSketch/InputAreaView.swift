import SwiftUI
import AppKit
import GeoKernel

/// 输入区（Mac）：内容和操作都在 InputArea 里，这里只画
struct InputAreaView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var area: InputArea
    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var focus = MathFocus()
    @State private var hovered: UUID?
    @State private var candidate: FormulaCandidate?
    @State private var showsKeys = false
    @FocusState private var batchFocused: Bool

    @ObservedObject private var panels = BoardPanels.shared
    /// 输入区和画布一共有多宽
    var room: CGFloat = 10_000
    private static let gutter: CGFloat = 38
    private var visual: Bool { settings.value.visualFormula && VisualMathField.available }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let n = area.notice { notice(n) }
            if area.batch != nil { batchBox } else { list }
        }
        .frame(width: panels.input(in: room))
        .background(.background)
        .guideAnchor("inputArea")
        // 压在右边的分隔线上
        .overlay(alignment: .trailing) {
            WidthGrip(width: { panels.input(in: room) }, set: { panels.setInput(min($0, max(BoardPanels.inputWidth.min, room - BoardPanels.canvasMin))) },
                      reset: { panels.setInput(BoardPanels.inputWidth.ideal) })
                .offset(x: 5)
        }
        .zIndex(1)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("输入").font(.system(size: 13, weight: .semibold))
            Spacer()
            if !visual {
                Button("符号") { showsKeys.toggle() }.controlSize(.small)
                    .popover(isPresented: $showsKeys) { MathKeypad(focus: focus, variable: "x", sliders: editor.solved.variables.keys.sorted()).padding(10) }
            }
            Menu {
                Button("批量输入…") { area.settle(); area.batch = "" }
                Button("拷贝全部式子") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(area.allText, forType: .string); editor.status.message = "式子拷贝好了，一行一个" }
                    .disabled(area.allText.isEmpty)
            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("批量输入、拷贝全部式子")
            Button { area.close() } label: { Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("收起输入区").accessibilityLabel("收起输入区")
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 38)
    }

    private func notice(_ n: InputArea.Notice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(n.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if n.canUndo { Button("撤销") { area.undoBatch() }.buttonStyle(.link).font(.system(size: 12)) }
            Button { area.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("关掉提示")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
    }

    /// 一个大框，一行一个
    private var batchBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("一行写一个，写好按“画出来”。也可以不打开这里，直接把几行粘贴进输入框。").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: Binding(get: { area.batch ?? "" }, set: { area.batch = $0 }))
                .font(.system(size: 13, design: .monospaced)).focused($batchFocused)
                .scrollContentBackground(.hidden).padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35)))
            if area.batch?.isEmpty == true {
                Text("例如\n" + InputLine.samples.joined(separator: "\n")).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消") { area.batch = nil }.keyboardShortcut(.cancelAction)
                Button("画出来") { area.runBatch() }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(InputBatch.lines(area.batch ?? "").isEmpty)
            }
        }
        .padding(14).onAppear { batchFocused = true }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(area.written) { r in row(r).id(r.id) }
                    ForEach(area.bad) { b in badRow(b).id(b.id) }
                    newRow.id("new")
                    let built = area.built
                    if !built.isEmpty {
                        foldRow(built.count)
                        if area.showsBuilt { ForEach(built) { r in row(r).id(r.id) } }
                    }
                }
            }
            .onChange(of: area.focusNew) { _, _ in withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo("new", anchor: .center) } }
            // 在画布上选中了什么，列表跟着滚过去
            .onChange(of: editor.selection) { _, s in if s.count == 1, let id = s.first, area.opened != id { scroll.scrollTo(id) } }
            .onChange(of: area.opened) { _, id in if let id { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(id) } } }
        }
    }

    private func foldRow(_ n: Int) -> some View {
        Button { area.showsBuilt.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(area.showsBuilt ? 90 : 0)).foregroundStyle(.secondary)
                Text("用工具作出来的").font(.system(size: 13))
                Spacer()
                Text("\(n) 个").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(height: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: 一行

    /// 左边一条放圆点，右边是内容
    private func frame<L: View, C: View>(on: Bool = false, wrong: Bool = false, @ViewBuilder lead: () -> L, @ViewBuilder content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 0) {
            lead().frame(width: Self.gutter, height: 40)
            VStack(alignment: .leading, spacing: 8, content: content)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).padding(.trailing, 12)
        }
        .background(alignment: .leading) { Color.primary.opacity(0.035).frame(width: Self.gutter) }
        .background(wrong ? Color.red.opacity(0.08) : on ? Color.accentColor.opacity(0.08) : .clear)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func dot(_ o: GeoObject) -> some View {
        let c = o.style.color, color = Color(red: c.r, green: c.g, blue: c.b)
        return Button { area.toggleHidden(o.id) } label: {
            Circle().strokeBorder(o.hidden ? Color.secondary : color, lineWidth: 1.5)
                .background(Circle().fill(o.hidden ? .clear : color)).frame(width: 14, height: 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(o.hidden ? "点一下显示" : "点一下隐藏").accessibilityLabel((o.hidden ? "显示 " : "隐藏 ") + o.name)
    }

    @ViewBuilder private func row(_ r: InputRow) -> some View {
        if let o = editor.sketch[r.id] {
            let open = area.opened == r.id
            frame(on: open || editor.selection.contains(r.id)) { dot(o) } content: {
                HStack(alignment: .center, spacing: 6) {
                    if area.editing == r.id, let source = r.source {
                        field(.row(r.id, source), autofocus: true).padding(.vertical, 6)
                    } else {
                        Button { area.open(r.id, edit: true) } label: {
                            formula(r).opacity(o.hidden ? 0.45 : 1)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(r.title) \(r.source ?? r.name)").accessibilityHint("点一下修改")
                    }
                    if hovered == r.id || open {
                        Button { area.remove(r.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 24).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("删除").accessibilityLabel("删除 \(r.name)")
                    } else if let t = tag(r) { Text(t).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize() }
                }
                if let range = r.slider { LiveSlider(editor: editor, id: o.id, range: range) }
                if area.editing == r.id { problemText(area.problem(for: .row(r.id, ""))) }
                if open { detail(r) }
            }
            .onHover { hovered = $0 ? r.id : hovered == r.id ? nil : hovered }
            .contextMenu {
                if r.source != nil { Button("修改式子") { area.open(r.id, edit: true) } }
                Button(o.hidden ? "显示" : "隐藏") { area.toggleHidden(r.id) }
                if let s = r.source { Button("拷贝式子") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) } }
                Divider()
                Button("删除", role: .destructive) { area.remove(r.id) }
            }
        }
    }

    /// 从式子看不出是什么的，写上名字
    private func tag(_ r: InputRow) -> String? {
        switch editor.sketch[r.id]?.definition {
        case .conicEquation, .implicit, .circleRadius: return r.group == .formula ? r.title : nil
        default: return nil
        }
    }

    @ViewBuilder private func formula(_ r: InputRow) -> some View {
        if let t = r.latex {
            // 放得下就按正常大小；太长的缩一点，再长就横着滚
            let max = panels.input(in: room) - Self.gutter - 60
            MathText("$\(t)$", size: 15, maxWidth: max).padding(.vertical, 6)
        } else if r.group == .shape { Text(r.title).font(.system(size: 14)) }
        else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MathText("$\(r.nameTex)$", size: 14)
                Text(r.note ?? r.title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func badRow(_ b: InputArea.Bad) -> some View {
        let d = InputArea.Draft.bad(b.id, b.text), editing = area.draft?.same(d) == true
        return frame(wrong: true) {
            Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 14, height: 14)
        } content: {
            HStack(spacing: 6) {
                if editing { field(d, autofocus: true).padding(.vertical, 6) } else {
                    Button { area.type(d) } label: { Text(b.text).font(.system(size: 13, design: .monospaced)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityHint("点一下修改")
                }
                Button { area.removeBad(b.id) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("不要这一行").accessibilityLabel("不要这一行")
            }
            problemText(editing ? area.problem : b.problem)
        }
    }

    @ViewBuilder private func problemText(_ s: String?) -> some View {
        if let candidate { CandidateControls(item: candidate).padding(.bottom, 8) }
        else if let s { Text(s).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8).padding(.top, -2) }
    }

    private var newRow: some View {
        let typing = { if case .new? = area.draft { return true }; return false }()
        return frame(on: typing) {
            Menu {
                ForEach(InputTemplate.all(in: editor.sketch)) { t in
                    if t.presets.isEmpty { Button(t.title) { area.start(t) } } else {
                        Menu(t.title) { ForEach(t.presets, id: \.name) { p in Button(p.name) { area.start(t, p.text) } } } primaryAction: { area.start(t) }
                    }
                }
                Divider()
                Button("批量输入…") { area.settle(); area.batch = "" }
            } label: { Image(systemName: "plus").font(.system(size: 14)).frame(width: Self.gutter, height: 40).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("函数、圆锥曲线、参数方程、分段函数、数列……").accessibilityLabel("新建一行")
        } content: {
            if typing {
                field(.new(area.newText), autofocus: true).id(area.focusNew).padding(.vertical, 6)
                if area.problem == nil, candidate == nil, !area.willAdd.isEmpty {
                    Text("回车画出来，顺便建滑块 \(area.willAdd.joined(separator: "、"))").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8).padding(.top, -2)
                } else { problemText(area.newText.isEmpty ? nil : area.problem) }
            } else {
                Button { area.startNew() } label: {
                    Text("输入式子、点或滑块…").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .guideAnchor("inputNew")
    }

    // MARK: 展开的内容

    private func detail(_ r: InputRow) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(area.detail(r.id).enumerated()), id: \.offset) { _, l in line(r.id, l) }
            if let p = area.fieldProblem(r.id) { problemText(p) }
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private func line(_ id: UUID, _ l: InputDetailLine) -> some View {
        if l.isNote { MathText(l.parts[0].value, size: 11.5, maxWidth: 220, dim: true).fixedSize(horizontal: false, vertical: true) }
        else {
            HStack(alignment: .center, spacing: 6) {
                if !l.title.isEmpty { MathText(l.title, size: 12, dim: true).fixedSize().frame(minWidth: 36, alignment: .leading) }
                if l.parts.contains(where: { $0.kind == .chip }) { ChipFlow { ForEach(l.parts, id: \.key) { part(id, $0) } } }
                else { ForEach(Array(l.parts.enumerated()), id: \.offset) { _, p in part(id, p) } }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private func part(_ id: UUID, _ p: InputLinePart) -> some View {
        switch p.kind {
        case .formula: field(.field(id, p.key, p.value), autofocus: false)
        case .text: MathText(p.value, size: 12.5, maxWidth: 200).fixedSize(horizontal: false, vertical: true)
        case .box:
            HStack(spacing: 4) {
                if !p.label.isEmpty { MathText(p.label, size: 12.5).fixedSize() }
                let d = InputArea.Draft.field(id, p.key, p.value)
                InputNumberBox(text: Binding(get: { area.text(d) }, set: { type(d, $0) }), placeholder: p.placeholder, wrong: area.problem(for: d) != nil,
                               focus: focus, onSubmit: { area.enter() }, onCancel: { area.cancel() }, onLeave: { leave(d) })
                    .disabled(p.fixed != nil).help(p.fixed ?? "")
            }
        case .segments:
            Picker("", selection: Binding(get: { p.value }, set: { area.press(id, p.key, $0) })) {
                ForEach(p.choices, id: \.value) { MathSegment($0.title).tag($0.value) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small).disabled(p.fixed != nil)
        case .menu:
            Menu {
                ForEach(p.choices, id: \.value) { c in
                    Button { area.press(id, p.key, c.value) } label: { if c.value == p.value { Label(c.title, systemImage: "checkmark") } else { Text(c.title) } }
                        .disabled(c.reason != nil).help(c.reason ?? "")
                }
            } label: { Text(p.label.isEmpty ? p.choices.first { $0.value == p.value }?.title ?? "" : p.label).font(.system(size: 12)) }
                .controlSize(.small).fixedSize().disabled(p.fixed != nil).help(p.fixed ?? "")
        case .chip:
            Button { area.press(id, p.key) } label: {
                MathText(p.label, size: 12, tint: p.on ? .accentColor : nil).padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(p.on ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07))).contentShape(Capsule())
            }
            .buttonStyle(.plain).disabled(p.fixed != nil).accessibilityAddTraits(p.on ? .isSelected : [])
        case .bracket:
            Button { area.press(id, p.key) } label: { Text(p.value).font(.system(size: 14, weight: .medium, design: .monospaced)).frame(width: 18, height: 22).background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07))).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("点一下换成\("[]".contains(p.value) ? "不含" : "包含")端点").disabled(p.fixed != nil)
                .accessibilityLabel("[]".contains(p.value) ? "包含端点" : "不含端点")
        case .button: Button(p.label) { area.press(id, p.key) }.controlSize(.small).disabled(p.fixed != nil)
        case .remove:
            Button { area.press(id, p.key) } label: { Image(systemName: "minus.circle").foregroundStyle(.secondary) }.buttonStyle(.plain).help(p.label).accessibilityLabel(p.label).disabled(p.fixed != nil)
        }
    }

    // MARK: 公式框

    private func type(_ d: InputArea.Draft, _ t: String) {
        // 框刚出来时会把原文念一遍，不算改
        if area.draft == nil || area.draft?.same(d) != true, t == d.text, !d.isNew { return }
        switch d {
        case .new: area.type(.new(t))
        case .row(let id, _): area.type(.row(id, t))
        case .field(let id, let k, _): area.type(.field(id, k, t))
        case .bad(let id, _): area.type(.bad(id, t))
        }
    }
    /// 光标离开了这个框
    private func leave(_ d: InputArea.Draft) { if area.draft?.same(d) == true { area.settle() } }

    private func field(_ d: InputArea.Draft, autofocus: Bool) -> some View {
        let text = Binding(get: { area.text(d) }, set: { type(d, $0) }), wrong = area.problem(for: d) != nil && !area.text(d).isEmpty
        return Group {
            if visual {
                VisualMathField(text: text, expression: true, fontSize: 17, autofocus: autofocus, selectsAll: !d.isNew || !area.newText.isEmpty && area.newText != "y=", focus: focus,
                                onCommand: { candidate = $0 }, onSubmit: { candidate = nil; area.enter() }, onCancel: { candidate = nil; area.cancel() },
                                onPaste: { area.paste($0) }, onLeave: { candidate = nil; leave(d) })
                    .frame(height: 42)
                    .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                MathField(text: text, focus: focus, autofocus: autofocus, fontSize: 13, onSubmit: { area.enter() }, onCancel: { area.cancel() }, onPaste: { area.paste($0) }, onLeave: { leave(d) }).frame(height: 26)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(wrong ? Color.red.opacity(0.7) : Color.accentColor.opacity(area.draft?.same(d) == true || autofocus ? 0.9 : 0.3), lineWidth: 1))
        .frame(maxWidth: .infinity)
        .onDisappear { candidate = nil }
    }
}

private extension InputArea.Draft { var isNew: Bool { if case .new = self { return true }; return false } }

/// 行里的小输入框：打字就预览，回车、离开时写进画板
private struct InputNumberBox: View {
    @Binding var text: String
    var placeholder: String
    var wrong: Bool
    var focus: MathFocus
    var onSubmit: () -> Void, onCancel: () -> Void, onLeave: () -> Void

    var body: some View {
        MathField(text: $text, placeholder: placeholder, focus: focus, fontSize: 12, onSubmit: onSubmit, onCancel: onCancel, onLeave: onLeave)
            .frame(minWidth: 40, idealWidth: 52, maxWidth: 60).frame(height: 22)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.red.opacity(wrong ? 0.8 : 0)))
    }
}

/// 一排按钮，放不下就换行
struct ChipFlow: Layout {
    var spacing: CGFloat = 5
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).points) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
    private func place(_ width: CGFloat, _ views: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, w: CGFloat = 0, out: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += h + spacing; h = 0 }
            out.append(CGPoint(x: x, y: y)); x += s.width + spacing; h = max(h, s.height); w = max(w, x - spacing)
        }
        return (CGSize(width: w, height: y + h), out)
    }
}

/// 滑块行里的滑块。播放时面板不刷新，它自己跟着画布走
private struct LiveSlider: View {
    @ObservedObject var editor: EditorModel
    var id: UUID, range: ClosedRange<Double>
    @State private var tick = 0

    var body: some View {
        let _ = tick
        let b = editor.sliderBinding(id, \.value, action: "调整滑块"), step = SliderFields(editor.sketch[id]?.definition)?.step ?? 0, playing = editor.animating.contains(id)
        HStack(spacing: 6) {
            Text(AxesLayoutFormat.format(range.lowerBound, decimals: 2)).font(.system(size: 11)).foregroundStyle(.secondary)
            Slider(value: Binding(get: { min(max(b.wrappedValue, range.lowerBound), range.upperBound) }, set: { v in
                let x = step > 0 ? range.lowerBound + ((v - range.lowerBound) / step).rounded() * step : v
                b.wrappedValue = (min(max(x, range.lowerBound), range.upperBound) * 1e9).rounded() / 1e9
            }), in: range.lowerBound...max(range.upperBound, range.lowerBound + 1e-9)).controlSize(.small).labelsHidden().accessibilityLabel(editor.sketch[id]?.name ?? "")
            Text(AxesLayoutFormat.format(range.upperBound, decimals: 2)).font(.system(size: 11)).foregroundStyle(.secondary)
            Button { editor.toggleAnimation(id) } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 10)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help(playing ? "停下" : "自动播放").accessibilityLabel(playing ? "停下" : "播放")
        }
        .padding(.bottom, 8).padding(.top, -4)
        .onReceive(editor.canvasChanged) { if playing || editor.isDragging { tick &+= 1 } }
    }
}
