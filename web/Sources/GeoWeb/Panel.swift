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
        struct L: Codable { var sections: [Sec], pool: [String], titles: [String: String], custom: Bool }
        let secs = w.layout
        let shown = Set(secs.flatMap(\.tools))
        let l = L(sections: secs.map { Sec(name: $0.name, groups: $0.groups) }, pool: Tool.allCases.map(\.rawValue).filter { !shown.contains($0) },
                  titles: Dictionary(uniqueKeysWithValues: Tool.allCases.map { ($0.rawValue, $0.title) }), custom: w.sections != nil)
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
    func text(_ s: String, _ v: String) { rows.append(Row(t: "text", s: s, v: v)) }
    func caption(_ s: String) { rows.append(Row(t: "caption", s: s)) }
    /// 打开网页的链接（由系统浏览器打开）；primary 为醒目的按钮样式
    func link(_ s: String, url: String, primary: Bool = false) { rows.append(Row(t: "link", s: s, v: url, on: primary)) }
    func warn(_ s: String) { rows.append(Row(t: "warn", s: s)) }
    func latex(_ s: String) { rows.append(Row(t: "latex", v: s, macros: LatexRenderer.macros.mathLive)) }
    func button(_ s: String, danger: Bool = false, disabled: Bool = false, tip: String = "", _ f: @escaping () -> Void) {
        rows.append(Row(t: "button", k: key(s) { _ in f() }, s: s, d: disabled, on: danger, tip: tip))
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
    func item(_ s: String, _ v: String = "", on: Bool = false, hover: ((Bool) -> Void)? = nil, _ f: @escaping () -> Void) {
        let k = key(s) { _ in f() }
        if let hover { actions[k + "!hover"] = { hover($0 == "true") } }
        rows.append(Row(t: "item", k: k, s: s, v: v, u: hover == nil ? "" : "hover", on: on))
    }
    /// 多行输入；插入模板的符号键
    func area(_ v: String, lines: Int = 3, placeholder: String = "", _ f: @escaping (String) -> Void) { rows.append(Row(t: "area", k: key("area", f), v: v, lo: Double(lines), u: placeholder)) }
    func keys(_ list: [(String, String, String)], target: String) {
        rows.append(Row(t: "keys", o: list.map { Row(t: "key", s: $0.0, v: $0.1, u: MathFieldLatex.template($0.1), tip: $0.2) }, u: target))
    }
    /// 可视化公式输入框（MathLive）：v 是框里的写法，回调收到存的写法。expression 为曲线方程；size 是字号（像素）
    func math(_ s: String, _ v: String, expression: Bool = false, size: Double = 18, placeholder: String = "", _ f: @escaping (String) -> Void) {
        rows.append(Row(t: "math", k: key("math" + s) { f(MathFieldLatex.fromField($0, expression: expression)) }, s: s,
                        v: MathFieldLatex.toField(v), lo: size, u: placeholder, on: expression, macros: LatexRenderer.macros.mathLive))
    }
    /// 公式输入：按设置用可视化编辑或普通输入框
    func formula(_ s: String, _ v: String, expression: Bool = false, size: Double = 16, placeholder: String = "", _ f: @escaping (String) -> Void) {
        if SettingsStore.shared.value.visualFormula { math(s, v, expression: expression, size: size, placeholder: placeholder, f) }
        else { field(s, v, live: true, placeholder: placeholder, f) }
    }
    /// 分段函数的一段：表达式（可视化或源码）+ 左括号切换 + 左端点 + 右端点 + 右括号切换 + 删除
    func piece(id: String, expr: String, lo: String, hi: String, loClosed: Bool, hiClosed: Bool, canDelete: Bool,
               onExpr: @escaping (String) -> Void, onLo: @escaping (String) -> Void, onHi: @escaping (String) -> Void,
               onToggleLo: @escaping () -> Void, onToggleHi: @escaping () -> Void, onDelete: @escaping () -> Void) {
        let visual = SettingsStore.shared.value.visualFormula
        let exprRow: Row = visual
            ? Row(t: "math", k: key("pExpr:\(id)") { onExpr(MathFieldLatex.fromField($0, expression: true)) }, s: "表达式",
                  v: MathFieldLatex.toField(expr), lo: 15, on: true, macros: LatexRenderer.macros.mathLive)
            : Row(t: "field", k: key("pExpr:\(id)", onExpr), s: "表达式", v: expr, on: true)
        let interval = intervalControls(id, lo, hi, loClosed, hiClosed, onLo, onHi, onToggleLo, onToggleHi)
        let delBtn = Row(t: "button", k: key("pDel:\(id)") { _ in onDelete() }, s: "✕", d: !canDelete, tip: "删除这一段")
        rows.append(Row(t: "piece", k: "piece:\(id)", o: [exprRow] + interval + [delBtn]))
    }

    private func intervalControls(_ id: String, _ lo: String, _ hi: String, _ loClosed: Bool, _ hiClosed: Bool,
                                  _ onLo: @escaping (String) -> Void, _ onHi: @escaping (String) -> Void,
                                  _ onToggleLo: @escaping () -> Void, _ onToggleHi: @escaping () -> Void) -> [Row] {
        [
            Row(t: "button", k: key("pLoBr:\(id)") { _ in onToggleLo() }, s: loClosed ? "[" : "(", tip: "切换左端点闭/开区间"),
            Row(t: "field", k: key("pLo:\(id)", onLo), s: "左端点", v: lo, u: id == "period" ? "左端" : "-∞", on: true),
            Row(t: "field", k: key("pHi:\(id)", onHi), s: "右端点", v: hi, u: id == "period" ? "右端" : "+∞", on: true),
            Row(t: "button", k: key("pHiBr:\(id)") { _ in onToggleHi() }, s: hiClosed ? "]" : ")", tip: "切换右端点闭/开区间")
        ]
    }

    func periodRows(_ p: PeriodDraft, length: String?, endpoints: Bool,
                    onLo: @escaping (String) -> Void, onHi: @escaping (String) -> Void,
                    onToggleLo: @escaping () -> Void, onToggleHi: @escaping () -> Void,
                    onRangeLo: @escaping (String) -> Void, onRangeHi: @escaping (String) -> Void,
                    onEndpoints: @escaping (Bool) -> Void) {
        let interval = intervalControls("period", p.lo, p.hi, p.loClosed, p.hiClosed, onLo, onHi, onToggleLo, onToggleHi)
        rows.append(Row(t: "period", s: "周期区间", v: length.map { "T = \($0)" } ?? "留空不延拓", o: interval))
        rows.append(Row(t: "periodRange", o: [
            Row(t: "field", k: key("rangeLo", onRangeLo), s: "延拓范围 从", v: p.rangeLo, u: "不限", on: true),
            Row(t: "field", k: key("rangeHi", onRangeHi), s: "到", v: p.rangeHi, u: "不限", on: true),
            Row(t: "toggle", k: key("endpoints") { onEndpoints($0 == "true") }, s: "端点画实心/空心点", on: endpoints)
        ]))
    }

    func periodHint(_ text: String, warning: Bool) { rows.append(Row(t: "periodHint", s: text, on: warning)) }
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
    /// 缩略图卡片。version 变了就重画缩略图
    func card(_ s: String, id: String, version: Int = 0, badge: String = "", star: Bool = false, toggleStar: (() -> Void)? = nil, menu: [Item] = [], _ f: @escaping () -> Void) {
        rows.append(Row(t: "card", k: key("card" + id) { _ in f() }, s: s, v: id, o: items(menu, "menu" + id), lo: Double(version), u: badge, on: star,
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
