// 输入区（网页）：内容和操作都在共用的 InputArea 里，这里换成 JSON 给 input.js 画
import AppKit
import SwiftUI
import GeoKernel

struct InputState: Codable {
    struct Part: Codable { var kind, key, label, value, ph: String, on: Bool, fixed: String?, choices: [Choice]? }
    struct Choice: Codable { var t, v: String, off: String? }
    struct Line: Codable { var title: String, note: Bool, parts: [Part] }
    struct Slider: Codable { var lo, hi, step, v: Double, playing: Bool }
    struct Item: Codable {
        var id, name, title, color: String, tex: String? = nil, text = "", tag = "", hidden, on: Bool
        /// 能改的式子；正在改时 edit 是框里的字
        var source: String? = nil, edit: String? = nil, problem: String? = nil
        var slider: Slider? = nil, lines: [Line]? = nil, wrongField: String? = nil
    }
    struct Bad: Codable { var id, text, problem: String, edit: String? }
    var rows: [Item], built: [Item], builtCount: Int, showsBuilt: Bool, bad: [Bad]
    /// nil：没在写新的一行
    var new: String?, problem: String?, willAdd: [String], focusNew: Int
    var notice: String?, canUndo: Bool, batch: Bool, visual: Bool
}

private enum MathStyle { @MainActor static var on: Bool { SettingsStore.shared.value.visualFormula } }

@MainActor func inputState(_ a: InputArea) -> InputState? {
    guard a.isOpen else { return nil }
    let e = a.editor, visual = MathStyle.on
    func field(_ s: String) -> String { visual ? MathFieldLatex.toField(s, expression: true) : s }
    func item(_ r: InputRow) -> InputState.Item? {
        guard let o = e.sketch[r.id] else { return nil }
        let open = a.opened == r.id
        var i = InputState.Item(id: r.id.uuidString, name: r.name, title: r.title, color: "#" + o.style.color.hex, hidden: o.hidden, on: open || e.selection.contains(r.id))
        i.tex = r.latex; i.source = r.source
        if r.latex == nil { i.text = r.group == .shape ? r.title : "$\(r.nameTex)$ " + (r.note ?? r.title) }
        switch o.definition { case .conicEquation, .implicit: i.tag = r.title; case .circleRadius: if r.group == .formula { i.tag = r.title }; default: break }
        if a.editing == r.id, let s = r.source {
            let d = InputArea.Draft.row(r.id, s)
            i.edit = field(a.text(d)); i.problem = a.problem(for: d)
        }
        if let range = r.slider, let f = SliderFields(o.definition) { i.slider = .init(lo: range.lowerBound, hi: range.upperBound, step: f.step, v: f.value, playing: e.animating.contains(r.id)) }
        if open {
            i.lines = a.detail(r.id).map { l in
                .init(title: l.title, note: l.isNote, parts: l.parts.map { p in
                    let edits = p.kind == .box || p.kind == .formula, v = edits ? a.text(.field(r.id, p.key, p.value)) : p.value
                    return .init(kind: "\(p.kind)", key: p.key, label: p.label, value: p.kind == .formula ? field(v) : v, ph: p.placeholder, on: p.on, fixed: p.fixed,
                                 choices: p.choices.isEmpty ? nil : p.choices.map { .init(t: $0.title, v: $0.value, off: $0.reason) })
                })
            }
            if let p = a.fieldProblem(r.id), case .field(_, let k, _)? = a.draft { i.wrongField = k; i.problem = p }
        }
        return i
    }
    let built = a.built
    var s = InputState(rows: a.written.compactMap(item), built: a.showsBuilt ? built.compactMap(item) : [], builtCount: built.count, showsBuilt: a.showsBuilt,
                       bad: a.bad.map { b in
                           let editing = a.draft?.same(.bad(b.id, "")) == true
                           return .init(id: b.id.uuidString, text: b.text, problem: editing ? a.problem ?? "" : b.problem, edit: editing ? field(a.draft!.text) : nil)
                       },
                       new: nil, problem: nil, willAdd: [], focusNew: a.focusNew, notice: a.notice?.text, canUndo: a.notice?.canUndo == true, batch: a.batch != nil, visual: visual)
    if case .new(let t)? = a.draft { s.new = field(t); s.problem = t.isEmpty ? nil : a.problem; s.willAdd = a.willAdd }
    return s
}

/// input.js 发来的一条操作
@MainActor func inputOp(_ a: InputArea, _ json: String) {
    struct Op: Decodable { var op: String, id: String?, key: String?, v: String?, i: Int?, j: Int? }
    guard let o = try? JSONDecoder().decode(Op.self, from: Data(json.utf8)) else { return }
    let id = o.id.flatMap(UUID.init(uuidString:)), e = a.editor, v = o.v ?? ""
    /// 公式框里的写法换成存的写法
    func text(_ formula: Bool) -> String { formula && MathStyle.on ? MathFieldLatex.fromField(v, expression: true) : v }
    switch o.op {
    case "new": a.type(.new(text(true)))
    case "row": if let id { a.type(.row(id, text(true))) }
    case "bad": if let id { a.type(.bad(id, o.i == 1 ? a.bad.first { $0.id == id }?.text ?? "" : text(true))) }
    case "field": if let id, let k = o.key { a.type(.field(id, k, text(o.i == 1))) }
    case "enter": a.enter()
    case "cancel": a.cancel()
    case "settle": a.settle()
    case "open": if let id { a.open(id, edit: true) }
    case "press": if let id, let k = o.key { a.press(id, k, v) }
    case "hide": if let id { a.toggleHidden(id) }
    case "remove": if let id { a.remove(id) }
    case "removeBad": if let id { a.removeBad(id) }
    case "startNew": a.startNew()
    case "start":
        let all = InputTemplate.all(in: e.sketch)
        guard let i = o.i, all.indices.contains(i) else { return }
        a.start(all[i], o.j.flatMap { all[i].presets.indices.contains($0) ? all[i].presets[$0].text : nil })
    case "paste": a.paste(v)
    case "batchOpen": a.settle(); a.batch = ""
    case "batchRun": a.batch = v; a.runBatch()
    case "batchEnd": a.batch = nil
    case "undoBatch": a.undoBatch()
    case "noticeEnd": a.notice = nil
    case "built": a.showsBuilt.toggle()
    case "close": a.close()
    case "slider": if let id, let x = Double(v) { e.sliderBinding(id, \.value, action: "调整滑块").wrappedValue = x }
    case "play": if let id { e.toggleAnimation(id) }
    default: break
    }
}

/// “＋”菜单：名字和里面的常用例子
@MainActor func inputTemplates(_ a: InputArea) -> [[String]] { InputTemplate.all(in: a.editor.sketch).map { [$0.title] + $0.presets.map(\.name) } }
