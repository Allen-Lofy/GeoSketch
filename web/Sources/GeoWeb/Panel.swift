// 界面描述：属性栏、对话框、模板库、设置都由这里生成“一行一行”的描述，网页照着显示；
// 操作按 key 找回闭包。
import AppKit
import SwiftUI
import GeoKernel

struct Row: Codable {
    /// section text caption link warn button toggle number field picker color latex measure fields buttons menu items area keys
    var t: String
    var k = ""
    var s = ""
    var v = ""
    /// 选项、按钮、分栏里的小项
    var o: [Row]? = nil
    var lo: Double? = nil, hi: Double? = nil, st: Double? = nil
    var u = ""
    var d = false
    var on = false
    var tip = ""
    var macros: [String: LatexMacros.Definition]? = nil
}

@MainActor
final class Panel {
    private(set) var rows: [Row] = []
    private(set) var actions: [String: (String) -> Void] = [:]
    private var prefix: String, scope = "", used: [String: Int] = [:]
    init(_ prefix: String) { self.prefix = prefix }

    private func key(_ s: String, _ f: @escaping (String) -> Void) -> String {
        var k = "\(prefix)/\(scope)/\(s)"
        used[k, default: 0] += 1
        if let n = used[k], n > 1 { k += "#\(n)" }
        actions[k] = f
        return k
    }
    func section(_ s: String) { scope = s; rows.append(Row(t: "section", s: s)) }

    /// 工作区的分栏、分组编辑（网页里拖动工具）：v 是排列的 JSON，操作回调收到一条 JSON 指令（见 WebApp.layoutOp）
    func layout(_ w: ToolWorkspace, _ f: @escaping (String) -> Void) {
        struct Sec: Codable { var name: String, groups: [[String]] }
        struct L: Codable { var sections: [Sec], pool: [String], titles: [String: String], custom: Bool, space: Bool, fixedSections: Int }
        let secs = w.layout
        let shown = Set(secs.flatMap(\.tools))
        let l = L(sections: secs.map { Sec(name: $0.name, groups: $0.groups) }, pool: w.available.map(\.id).filter { !shown.contains($0) },
                  titles: Dictionary(uniqueKeysWithValues: w.available.map { ($0.id, $0.title) }), custom: w.sections != nil, space: w.isSpace, fixedSections: w.fixedSections)
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys   // 顺序固定，内容没变就不重画
        let json = (try? enc.encode(l)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        rows.append(Row(t: "layout", k: key("layout", f), v: json))
    }
    /// 标题右边带一个小按钮
    func section(_ s: String, link: String, _ f: @escaping () -> Void) { scope = s; rows.append(Row(t: "section", k: key("link") { _ in f() }, s: s, v: link)) }
    /// 可以折叠的标题，右边是个数；collapsed 时下面不用再加内容
    func section(_ s: String, count: Int, collapsed: Bool, _ f: @escaping () -> Void) {
        scope = s
        rows.append(Row(t: "section", k: key("fold") { _ in f() }, s: s, u: "\(count)", d: collapsed, on: true))
    }
    /// 不常用的一组：平时收着，右边写一句现在是什么样。返回开着没有，开着才加内容
    @MainActor func fold(_ id: SidebarFolds.ID, _ title: String, summary: String = "") -> Bool {
        let folds = SidebarFolds.shared, open = folds.isOpen(id)
        scope = title
        rows.append(Row(t: "section", k: key("fold") { _ in folds.toggle(id) }, s: title, u: open ? "" : summary, d: !open, on: true))
        return open
    }
    func text(_ s: String, _ v: String) { rows.append(Row(t: "text", s: s, v: v)) }
    func caption(_ s: String) { rows.append(Row(t: "caption", s: s)) }
    /// 打开网页的链接（由系统浏览器打开）；primary 为醒目的按钮样式
    func link(_ s: String, url: String, primary: Bool = false) { rows.append(Row(t: "link", s: s, v: url, on: primary)) }
    func warn(_ s: String) { rows.append(Row(t: "warn", s: s)) }
    func latex(_ s: String) { rows.append(Row(t: "latex", v: s, macros: LatexRenderer.macros.mathLive)) }
    func button(_ s: String, danger: Bool = false, disabled: Bool = false, tip: String = "", _ f: @escaping () -> Void) {
        rows.append(Row(t: "button", k: key(s) { _ in f() }, s: s, d: disabled, on: danger, tip: tip))
    }
    /// 一个能改的数：公式排好，点一下原地改；右边是锁。改不了的写明原因
    func value(_ s: String, _ tex: String, label: String, text: String, locked: Bool = false, edit: @escaping () -> Void, lock: @escaping () -> Void) {
        rows.append(Row(t: "value", k: key(s) { _ in edit() }, s: s, v: tex, o: [Row(t: "text", s: text)], u: key(s + "锁") { _ in lock() }, on: locked, tip: label))
    }
    func value(_ s: String, _ tex: String, label: String, why: String) { rows.append(Row(t: "value", s: s, v: tex, d: true, tip: why)) }
    /// 正在改的那个数：回车生效，Esc 取消
    func editing(_ s: String, _ v: String, label: String, unit: String, _ f: @escaping (String) -> Void, done: @escaping () -> Void, cancel: @escaping () -> Void) {
        rows.append(Row(t: "editing", k: key(s + "改", f), s: s, v: v, o: [Row(t: "button", k: key(s + "好") { _ in done() }), Row(t: "button", k: key(s + "不改") { _ in cancel() })], u: unit, tip: label))
    }
    /// 几选一的一排按钮，放不下就换行：名字、提示、选中没有
    func chips(_ list: [(String, String, Bool, () -> Void)]) {
        rows.append(Row(t: "chips", o: list.map { c in Row(t: "button", k: key(c.0) { _ in c.3() }, s: c.0, on: c.2, tip: c.1) }))
    }
    func buttons(_ list: [(String, () -> Void)], label: String = "") {
        rows.append(Row(t: "buttons", s: label, o: list.map { b in Row(t: "button", k: key(label + b.0) { _ in b.1() }, s: b.0) }))
    }
    func menu(_ s: String, _ list: [(String, () -> Void)]) {
        rows.append(Row(t: "menu", s: s, o: list.map { b in Row(t: "button", k: key(s + b.0) { _ in b.1() }, s: b.0) }))
    }
    func toggle(_ s: String, _ on: Bool, disabled: Bool = false, tip: String = "", _ f: @escaping (Bool) -> Void) {
        rows.append(Row(t: "toggle", k: key(s) { f($0 == "true") }, s: s, d: disabled, on: on, tip: tip))
    }
    func toggle(_ s: String, _ b: Binding<Bool>, tip: String = "") { toggle(s, b.wrappedValue, tip: tip) { b.wrappedValue = $0 } }
    func number(_ s: String, _ v: Double, _ r: ClosedRange<Double>, step: Double, limits: ClosedRange<Double>? = nil, unit: String = "", decimals: Int = 2, _ f: @escaping (Double) -> Void) {
        let l = limits ?? r
        rows.append(Row(t: "number", k: key(s) { x in if let d = Double(x), d.isFinite { f(min(l.upperBound, max(l.lowerBound, d))) } }, s: s,
                        v: AxesLayoutFormat.format(v, decimals: decimals), lo: r.lowerBound, hi: r.upperBound, st: step, u: unit))
    }
    func number(_ s: String, _ b: Binding<Double>, _ r: ClosedRange<Double>, step: Double, limits: ClosedRange<Double>? = nil, unit: String = "", decimals: Int = 2) {
        number(s, b.wrappedValue, r, step: step, limits: limits, unit: unit, decimals: decimals) { b.wrappedValue = $0 }
    }
    /// 回车、失去焦点才生效
    func field(_ s: String, _ v: String, live: Bool = false, placeholder: String = "", _ f: @escaping (String) -> Void) {
        rows.append(Row(t: "field", k: key(s, f), s: s, v: v, u: placeholder, on: live))
    }
    /// 一行几个小输入框
    func markLastSecret() { if !rows.isEmpty { rows[rows.count - 1].tip = "secret" } }
    func fields(_ list: [(String, String, (String) -> Void)], live: Bool = true) {
        rows.append(Row(t: "fields", o: list.enumerated().map { i, x in Row(t: "field", k: key("\(x.0)\(i)", x.2), s: x.0, v: x.1, on: live) }))
    }
    func picker(_ s: String, _ options: [String], _ i: Int, segmented: Bool = false, _ f: @escaping (Int) -> Void) {
        rows.append(Row(t: "picker", k: key(s) { x in if let n = Int(x), options.indices.contains(n) { f(n) } }, s: s, v: "\(i)",
                        o: options.map { Row(t: "option", s: $0) }, on: segmented))
    }
    func picker<T: Equatable>(_ s: String, _ options: [(String, T)], _ b: Binding<T>, segmented: Bool = false) {
        picker(s, options.map(\.0), options.firstIndex { $0.1 == b.wrappedValue } ?? -1, segmented: segmented) { b.wrappedValue = options[$0].1 }
    }
    func color(_ s: String, _ c: RGBA, alpha: Bool = true, _ f: @escaping (RGBA) -> Void) {
        rows.append(Row(t: "color", k: key(s) { x in
            let p = x.split(separator: ",")
            if let h = p.first, let r = RGBA(hex: String(h), alpha: p.count > 1 ? Double(p[1]) ?? 1 : c.a) { f(r) }
        }, s: s, v: "#" + c.hex, o: NamedColors.presets.map { Row(t: "option", v: "#" + $0.hex) }, lo: c.a, on: alpha))
    }
    /// 一行快速选色的圆形色块（手写批注用）
    func swatches(_ list: [(name: String, color: RGBA)], selected: RGBA, _ f: @escaping (RGBA) -> Void) {
        rows.append(Row(t: "swatches", k: key("swatches") { x in
            if let i = Int(x), list.indices.contains(i) { f(list[i].color) }
        }, v: "#" + selected.hex, o: list.map { Row(t: "option", s: $0.name, v: "#" + $0.color.hex) }))
    }
    func measure(_ s: String, tex: String?, _ v: String, button: String = "", _ f: @escaping () -> Void) {
        rows.append(Row(t: "measure", k: key(s) { _ in f() }, s: s, v: v, u: tex ?? "", tip: button))
    }
    /// 可点的条目（右边的小字 v）
    func item(_ s: String, _ v: String = "", on: Bool = false, hover: UUID? = nil, _ f: @escaping () -> Void) {
        let k = key(s) { _ in f() }
        rows.append(Row(t: "item", k: k, s: s, v: v, u: hover?.uuidString ?? "", on: on))
    }
    /// 多行输入；插入模板的符号键
    func area(_ v: String, lines: Int = 3, placeholder: String = "", submitOnEnter: Bool = false, _ f: @escaping (String) -> Void) { rows.append(Row(t: "area", k: key("area", f), v: v, lo: Double(lines), u: placeholder, on: submitOnEnter)) }
    func keys(_ list: [(String, String, String)], target: String) {
        rows.append(Row(t: "keys", o: list.map { Row(t: "key", s: $0.0, v: $0.1, u: MathFieldLatex.template($0.1), tip: $0.2) }, u: target))
    }
    /// 可视化公式输入框（MathLive）：v 是框里的写法，回调收到存的写法。expression 为曲线方程；size 是字号（像素）
    func math(_ s: String, _ v: String, expression: Bool = false, size: Double = 18, placeholder: String = "", _ f: @escaping (String) -> Void) {
        rows.append(Row(t: "math", k: key("math" + s) { f(MathFieldLatex.fromField($0, expression: expression)) }, s: s,
                        v: MathFieldLatex.toField(v, expression: expression), lo: size, u: placeholder, on: expression, macros: LatexRenderer.macros.mathLive))
    }
    /// 公式输入：按设置用可视化编辑或普通输入框
    func formula(_ s: String, _ v: String, expression: Bool = false, size: Double = 16, placeholder: String = "", _ f: @escaping (String) -> Void) {
        if SettingsStore.shared.value.visualFormula { math(s, v, expression: expression, size: size, placeholder: placeholder, f) }
        else { field(s, v, live: true, placeholder: placeholder, f) }
    }
    func code(_ s: String) { rows.append(Row(t: "code", v: s)) }
    /// 菜单项
    struct Item {
        var title = "", off = false, sub: [Item]?, f: () -> Void = {}
        static let separator = Item()
    }
    private func items(_ list: [Item], _ p: String) -> [Row] {
        list.map { m in
            if m.title.isEmpty { return Row(t: "sep") }
            return Row(t: "item", k: key(p + m.title) { _ in m.f() }, s: m.title, o: m.sub.map { items($0, p + m.title) }, d: m.off)
        }
    }
    /// 一整行宽的预览图（内容由 thumb(id) 画）。version 变了就重画
    func figure(_ id: String, version: Int) { rows.append(Row(t: "figure", v: id, lo: Double(version))) }
    /// 并排的几张
    func figures(_ ids: [String], version: Int) { rows.append(Row(t: "figures", v: ids.joined(separator: "\n"), lo: Double(version))) }
    /// 缩略图卡片。tip 是鼠标停着时的提示（不写就是“插入…”），selected 画成选中的。version 变了就重画缩略图
    func card(_ s: String, id: String, version: Int = 0, badge: String = "", star: Bool = false, toggleStar: (() -> Void)? = nil, tip: String? = nil, selected: Bool = false, menu: [Item] = [], _ f: @escaping () -> Void) {
        rows.append(Row(t: "card", k: key("card" + id) { _ in f() }, s: s, v: id, o: items(menu, "menu" + id), lo: Double(version), hi: selected ? 1 : 0, st: tip == nil ? 0 : 1, u: tip == nil ? badge : [tip!, badge].joined(separator: "\n"), on: star,
                        tip: toggleStar.map { t in key("star" + id) { _ in t() } } ?? ""))
    }
    func shortcut(_ s: String, _ v: String, id: String, icon: String, modified: Bool, reset: String, clear: Bool) {
        rows.append(Row(t: "shortcut", k: id, s: s, v: v, u: icon, d: !clear, on: modified, tip: reset))
    }
    /// 带图标的勾选，排成几列
    func check(_ s: String, icon: String, _ on: Bool, disabled: Bool = false, _ f: @escaping (Bool) -> Void) {
        rows.append(Row(t: "check", k: key(s) { f($0 == "true") }, s: s, u: icon, d: disabled, on: on))
    }
}
