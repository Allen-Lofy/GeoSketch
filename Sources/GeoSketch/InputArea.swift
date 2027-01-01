import SwiftUI
import GeoKernel

/// 输入区：工具栏和画布之间的一列，一行一个式子。Mac 和网页共用，界面只管显示和传字。
///
/// 正在打的字是“草稿”：写对了就先画在画布上看（不进撤销），回车、点别处才写进画板，一次一步撤销。
@MainActor
final class InputArea: ObservableObject {
    enum Draft: Equatable {
        /// 最下面新的一行
        case new(String)
        /// 改现有的一行
        case row(UUID, String)
        /// 改行里的一个数
        case field(UUID, String, String)
        /// 改没画出来的那一行
        case bad(UUID, String)

        var text: String {
            switch self { case .new(let t), .row(_, let t), .field(_, _, let t), .bad(_, let t): return t }
        }
        /// 是不是同一个框
        func same(_ o: Draft) -> Bool {
            switch (self, o) {
            case (.new, .new): return true
            case (.row(let a, _), .row(let b, _)), (.bad(let a, _), .bad(let b, _)): return a == b
            case (.field(let a, let k, _), .field(let b, let l, _)): return a == b && k == l
            default: return false
            }
        }
    }
    /// 没画出来的一行，留在原位等着改
    struct Bad: Identifiable, Equatable { var id = UUID(); var text: String; var problem: String }
    struct Notice: Equatable { var text: String; var canUndo: Bool }

    static let openKey = "inputAreaOpen"

    unowned let editor: EditorModel
    @Published var isOpen: Bool { didSet { if isOpen != oldValue { UserDefaults.standard.set(isOpen ? "1" : "0", forKey: Self.openKey); editor.objectWillChange.send() } } }
    @Published private(set) var draft: Draft?
    /// 草稿哪里不对；写到一半的也算
    @Published private(set) var problem: String?
    /// 回车时会顺便建的滑块
    @Published private(set) var willAdd: [String] = []
    @Published private(set) var bad: [Bad] = []
    @Published var notice: Notice?
    /// 点开的一行，和它的式子是不是正在改
    @Published private(set) var opened: UUID?
    @Published private(set) var editing: UUID?
    @Published var showsBuilt = false
    /// 批量输入的大框里的字；nil 是没打开
    @Published var batch: String?
    /// 加一：把光标放进新的一行
    @Published private(set) var focusNew = 0

    private var cache: (revision: Int, draft: Draft, shown: (sketch: Sketch, geometry: [UUID: Geometry], preview: UUID?)?)?
    private var rowCache: (revision: Int, rows: [InputRow])?
    private var detailCache: (revision: Int, id: UUID, lo: Double, hi: Double, lines: [InputDetailLine])?

    init(_ e: EditorModel) {
        editor = e
        isOpen = UserDefaults.standard.string(forKey: Self.openKey) == "1"
    }

    // MARK: 显示什么

    var rows: [InputRow] {
        if let c = rowCache, c.revision == editor.document.content { return c.rows }
        let r = editor.sketch.inputRows(editor.solved)
        rowCache = (editor.document.content, r)
        return r
    }
    /// 自己写的、能改的排在上面；用工具作出来的折在最下面
    var written: [InputRow] { rows.filter { $0.group != .built } }
    var built: [InputRow] { rows.filter { $0.group == .built } }

    func detail(_ id: UUID) -> [InputDetailLine] {
        let v = editor.viewport, lo = min(v.worldMin.x, v.worldMax.x), hi = max(v.worldMin.x, v.worldMax.x)
        if let c = detailCache, c.revision == editor.document.revision, c.id == id, c.lo == lo, c.hi == hi { return c.lines }
        // 拖动、播放时先不找零点（要取上万个点），停下来再找
        let still = !editor.isDragging && editor.animating.isEmpty
        let lines = editor.sketch.inputDetail(id, editor.solved, visibleX: still && hi > lo ? lo...hi : nil)
        if still { detailCache = (editor.document.revision, id, lo, hi, lines) }
        return lines
    }

    /// 某个框里现在的字：正在改的用草稿
    func text(_ d: Draft) -> String { draft?.same(d) == true ? draft!.text : d.text }
    func problem(for d: Draft) -> String? { draft?.same(d) == true ? problem : nil }
    /// 这一行里有哪个数写错了
    func fieldProblem(_ id: UUID) -> String? { if case .field(id, _, _)? = draft { return problem }; return nil }
    var newText: String { if case .new(let t)? = draft { return t }; return "" }

    // MARK: 打字

    func type(_ d: Draft) {
        if draft == d { return }
        if let old = draft, !old.same(d) { settle() }
        // 框里的字又改回了原来的样子
        draft = d
        check()
    }

    private func check() {
        problem = nil; willAdd = []; cache = nil
        defer { editor.objectWillChange.send() }
        guard let d = draft else { return }
        if d.text.trimmingCharacters(in: .whitespaces).isEmpty, isNew(d) { return }
        var s = editor.sketch
        do {
            _ = try apply(d, to: &s)
            let had = Set(editor.sketch.objects.map(\.name))
            let own = d.isField ? nil : (try? InputLine.read(d.text, in: editor.sketch))?.name
            willAdd = s.objects.filter { $0.kind == .slider && !had.contains($0.name) && $0.name != own }.map(\.name)
        } catch { problem = InputBatch.message(error) }
    }
    private func isNew(_ d: Draft) -> Bool { switch d { case .new, .bad: return true; default: return false } }

    private var place: InputPlace {
        let v = editor.viewport, a = v.worldMin, b = v.worldMax, size = min(abs(b.x - a.x), abs(b.y - a.y))
        guard editor.viewSize.width > 10, size.isFinite, size > 0 else { return .init() }
        let c = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2), step = pow(10, floor(log10(size / 4)))
        return .init(center: Vec2((c.x / step).rounded() * step, (c.y / step).rounded() * step), size: size)
    }

    /// 把草稿写进 s，返回写的是哪个对象
    private func apply(_ d: Draft, to s: inout Sketch) throws -> UUID? {
        let before = Set(s.objects.map(\.id))
        var id: UUID?
        switch d {
        case .new(let t), .bad(_, let t): id = try InputLine.read(t, in: s).add(to: &s, place: place).first
        case .row(let r, let t): try s.editRow(r, t, place: place); id = r
        case .field(let r, let k, let t): try s.setRowField(r, k, t, place: place); id = r
        }
        placeSliders(&s, before)
        return id
    }
    /// 新滑块排在画面左上角一列，避开已有的
    private func placeSliders(_ s: inout Sketch, _ before: Set<UUID>) {
        let new = s.objects.indices.filter { !before.contains(s.objects[$0].id) && s.objects[$0].kind == .slider }
        for (i, p) in zip(new, editor.nextSliderPositions(count: new.count)) {
            guard case .slider(let v, let lo, let hi, let st, _, _) = s.objects[i].definition else { continue }
            s.objects[i].definition = .slider(value: v, min: lo, max: hi, step: st, x: p.x, y: p.y)
            s.objects[i].label.visible = false
        }
    }

    /// 画布上画的：带着草稿的样子。没有草稿、草稿还不对时是 nil
    var shown: (sketch: Sketch, geometry: [UUID: Geometry], preview: UUID?)? {
        guard let d = draft, problem == nil, !d.text.isEmpty || d.isField else { return nil }
        if let c = cache, c.revision == editor.document.revision, c.draft == d { return c.shown }
        var s = editor.sketch, out: (sketch: Sketch, geometry: [UUID: Geometry], preview: UUID?)?
        let before = Set(s.objects.map(\.id))
        if let id = try? apply(d, to: &s) {
            // 顺便要建的滑块先不画，写到一半时会闪
            for i in s.objects.indices where !before.contains(s.objects[i].id) && s.objects[i].kind == .slider && s.objects[i].id != id { s.objects[i].hidden = true }
            out = (s, Solver.solve(s).geometry, id)
        }
        cache = (editor.document.revision, d, out)
        return out
    }

    // MARK: 写进画板

    /// 点画布、换一行、关上：写对了的用上；没写对的新行留着，改坏的旧行恢复原样
    func settle() {
        guard let d = draft else { return }
        if commit() { return }
        if isNew(d) {
            if case .new(let t) = d, !t.trimmingCharacters(in: .whitespaces).isEmpty { return }
        }
        drop()
    }

    @discardableResult
    func commit() -> Bool {
        guard let d = draft else { return true }
        if d.text.trimmingCharacters(in: .whitespaces).isEmpty, isNew(d) {
            if case .bad(let b, _) = d { bad.removeAll { $0.id == b } }
            drop()
            return true
        }
        var s = editor.sketch, id: UUID?
        do { id = try apply(d, to: &s) } catch {
            problem = InputBatch.message(error)
            if case .bad(let b, let t) = d, let i = bad.firstIndex(where: { $0.id == b }) { bad[i] = Bad(id: b, text: t, problem: problem!) }
            editor.objectWillChange.send()
            return false
        }
        drop()
        if case .bad(let b, _) = d { bad.removeAll { $0.id == b } }
        notice = nil
        // 新画的听“新建对象”的设置；脚本作的标签照脚本
        let write = { (x: inout Sketch) in x = s }
        if isNew(d) { editor.perform("输入式子", write) } else { editor.perform("修改式子", write) }
        if isNew(d) { opened = nil } else if case .row = d { editing = nil }
        if let id, editor.tool == .select, !d.isField, editor.sketch.contains(id) { editor.selection = [id] }
        return true
    }

    private func drop() { draft = nil; problem = nil; willAdd = []; cache = nil; editor.objectWillChange.send() }

    /// 回车
    func enter() {
        guard let d = draft else { editing = nil; editor.objectWillChange.send(); return }
        let fresh = isNew(d)
        // 接着写下一行
        if commit(), fresh { draft = .new(""); focusNew += 1; editor.objectWillChange.send() }
    }
    /// Esc：不要正在打的字
    func cancel() {
        let had = draft != nil
        drop()
        if !had || editing != nil { editing = nil }
        if !had { opened = nil }
    }

    // MARK: 行

    func open(_ id: UUID?, edit: Bool = false) {
        settle()
        opened = id
        editing = edit && id.flatMap { i in rows.first { $0.id == i }?.source } != nil ? id : nil
        if let id, editor.sketch.contains(id) {
            if editor.tool == .select { editor.selection = [id] }
            if built.contains(where: { $0.id == id }) { showsBuilt = true }
        }
        editor.objectWillChange.send()
    }

    /// 行里的按钮、开关、下拉：点一下就生效
    func press(_ id: UUID, _ key: String, _ value: String = "") {
        settle()
        var s = editor.sketch
        let before = Set(s.objects.map(\.id))
        do {
            try s.setRowField(id, key, value, place: place)
            placeSliders(&s, before)
            editor.perform("修改式子") { $0 = s }
            problem = nil
        } catch { editor.status.message = InputBatch.message(error) }
    }

    func toggleHidden(_ id: UUID) {
        settle()
        guard let o = editor.sketch[id] else { return }
        editor.edit([id], action: o.hidden ? "显示" : "隐藏") { $0.hidden.toggle() }
    }
    func remove(_ id: UUID) {
        drop()
        if opened == id { opened = nil; editing = nil }
        guard editor.sketch.contains(id) else { return }
        editor.selection = [id]
        editor.deleteSelection()
    }
    func removeBad(_ id: UUID) {
        if case .bad(id, _)? = draft { drop() }
        bad.removeAll { $0.id == id }
        editor.objectWillChange.send()
    }

    // MARK: 新的一行

    /// “＋”里选了一种：先填个例子，选中等着改；分段、数列直接放进画板
    func start(_ t: InputTemplate, _ text: String? = nil) {
        settle()
        isOpen = true
        if let d = t.definition {
            var id: UUID?
            editor.perform(t.title) { s in id = s.add(d, label: LabelSpec(visible: false)) }
            if let id { open(id) }
            return
        }
        startNew(text ?? t.text)
    }
    func startNew(_ text: String = "") {
        opened = nil; editing = nil
        isOpen = true
        draft = .new(text)
        check()
        focusNew += 1
    }

    /// 工具栏的“函数”：打开输入区，光标放好
    func startFunction() {
        if case .new(let t)? = draft, !t.isEmpty { isOpen = true; focusNew += 1; return }
        startNew("y=")
    }
    func toggle() {
        if isOpen { close() } else { isOpen = true; if written.isEmpty { startNew() } }
    }
    func close() {
        settle(); drop()
        opened = nil; editing = nil; batch = nil; notice = nil
        isOpen = false
    }
    /// 右键“编辑式子…”、属性栏“编辑函数…”、双击分段函数
    func edit(_ id: UUID) {
        isOpen = true
        open(id, edit: true)
    }

    /// 换了一份文件
    func reset() { drop(); opened = nil; editing = nil; bad = []; notice = nil; batch = nil }

    // MARK: 批量

    /// 粘贴进来的是好几行：一行一个。只有一行的返回 false，照常粘进框里
    @discardableResult
    func paste(_ text: String) -> Bool {
        guard InputBatch.lines(text).count > 1 else { return false }
        // 新的一行里打了半截的字不要了
        if let d = draft, !isNew(d) { settle() }
        drop()
        run(text)
        return true
    }
    func runBatch() {
        guard let t = batch else { return }
        batch = nil
        if !InputBatch.lines(t).isEmpty { run(t) }
    }
    private func run(_ text: String) {
        let old = editor.sketch, before = Set(old.objects.map(\.id))
        let b = InputBatch(text, on: old, place: place)
        var s = b.sketch
        placeSliders(&s, before)
        let failed = b.failed.map { Bad(text: $0.text, problem: $0.problem!) }, done = b.results.count - failed.count
        if s != old { editor.perform("批量输入") { $0 = s } }
        bad += failed
        opened = nil; editing = nil
        var t = "\(b.results.count) 行：画出 \(done) 个"
        if !failed.isEmpty { t += "，\(failed.count) 行要改" }
        if !b.parameters.isEmpty { t += "；建了滑块 " + b.parameters.joined(separator: "、") }
        notice = Notice(text: t, canUndo: s != old)
        undoBad = Set(failed.map(\.id))
    }
    private var undoBad: Set<UUID> = []
    /// 提示条上的“撤销”
    func undoBatch() {
        notice = nil
        bad.removeAll { undoBad.contains($0.id) }
        editor.undoManager?.undo()
    }

    /// 全部式子，一行一个，能原样粘回来
    var allText: String { written.compactMap(\.source).joined(separator: "\n") }

    /// 工具栏的撤销：先不要正在打的字
    func undoTyping() -> Bool {
        guard let d = draft, isNew(d) ? !d.text.isEmpty : true else { return false }
        drop(); editing = nil
        return true
    }

    /// 画板变了（撤销、删除）：点开的行没了就收起，改到一半的那行没了就不要草稿
    func sketchChanged() {
        if let o = opened, !editor.sketch.contains(o) { opened = nil }
        if let o = editing, !editor.sketch.contains(o) { editing = nil }
        switch draft {
        case .row(let id, _)?, .field(let id, _, _)?: if !editor.sketch.contains(id) { draft = nil; problem = nil; willAdd = [] }
        default: break
        }
    }
}

extension InputArea.Draft {
    var isField: Bool { if case .field = self { return true }; return false }
}
