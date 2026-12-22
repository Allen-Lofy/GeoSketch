import SwiftUI
import UIKit
import WebKit

// MARK: - 公式键盘
//
// 点进任何一个可视化公式框，弹出的不是系统键盘而是这个（和网页版 keypad.js 同一套键）：
// 左边常用字母，中间数字，右边函数、符号分几页上下翻，最右边退格、移动、收起。
// 要打别的字母时点“ABC”换成系统键盘，系统键盘上面有一条“公式键盘”换回来。
//
// 做法：MathLive 的输入框是网页，真正接收键盘的是 WKWebView 里面的 WKContentView。
// 给它换一个子类，只改 inputView 和键盘上方快捷栏（inputAssistantItem）这两个属性。

struct PadKey: Identifiable {
    enum Face { case text(String), tex(String), symbol(String) }
    enum Action { case put(String), command(String), close, system }
    let id = UUID()
    let face: Face
    let action: Action
    var tip = ""
    /// 按住连发（退格、左右移）
    var repeats = false
    /// 占两格
    var wide = false
    /// 编辑键：底色深一点
    var edit: Bool { if case .put = action { return false }; return true }
}

/// 键盘上的几套键：画曲线时只放内核会算的，写文字、标注时放几何、集合符号
enum PadKeySets {
    /// 空位，换成强调色
    static func slot(_ pressed: Bool) -> String { pressed ? "{\\color{#ffffff}\\square}" : "{\\color{#1f7cff}\\square}" }
    static let B = "\u{1}"   // 占位，画的时候换成 slot

    static func num(_ s: String) -> PadKey { PadKey(face: .text(s), action: .put(s)) }
    static func tex(_ t: String, _ put: String, _ tip: String = "") -> PadKey { PadKey(face: .tex(t), action: .put(put), tip: tip) }
    static func fn(_ name: String, _ tip: String) -> PadKey { tex("\\" + name, "\\\(name)\\left(#0\\right)", tip) }
    static func letters(_ a: String...) -> [PadKey] { a.map { tex($0, $0.count > 1 ? $0 + " " : $0) } }
    static func wrap(_ l: String, _ r: String, _ tip: String) -> PadKey { tex("\(l)\(B)\(r)", "\\left\(l)#0\\right\(r)", tip) }
    static func sign(_ t: String, _ tip: String) -> PadKey { tex(t, t + " ", tip) }

    static let digits: [PadKey] = [num("7"), num("8"), num("9"), tex("\\tfrac{\(B)}{\(B)}", "\\frac{#@}{#?}", "分式"),
                                   num("4"), num("5"), num("6"), PadKey(face: .text("×"), action: .put("\\times "), tip: "乘"),
                                   num("1"), num("2"), num("3"), PadKey(face: .text("−"), action: .put("-"), tip: "减"),
                                   num("0"), num("."), num("="), num("+")]

    static let square = tex("\(B)^2", "#@^{2}", "平方"), power = tex("\(B)^n", "#@^{#?}", "乘方"), root = tex("\\sqrt{\(B)}", "\\sqrt{#0}", "平方根")
    static let nthRoot = tex("\\sqrt[n]{\(B)}", "\\sqrt[#?]{#0}", "n 次方根"), sub = tex("a_n", "#@_{#?}", "下标")
    static let expo = tex("e^\(B)", "e^{#0}", "e 的幂"), log = tex("\\log_a", "\\log_{#?}\\left(#0\\right)", "以 a 为底的对数"), e = tex("e", "e", "自然常数")
    static var trig: [PadKey] { [fn("sin", "正弦"), fn("cos", "余弦"), fn("tan", "正切")] }
    static var arc: [PadKey] { [fn("arcsin", "反正弦"), fn("arccos", "反余弦"), fn("arctan", "反正切")] }
    static let ln = fn("ln", "自然对数"), lg = fn("lg", "以 10 为底的对数"), abs = wrap("|", "|", "绝对值")
    static let integral = tex("\\int_a^b", "\\int_{#?}^{#?}#?\\,\\mathrm{d}t", "定积分（积分变量 t）")

    struct Set {
        let letters: [PadKey]
        let pages: [(name: String, keys: [PadKey])]
    }

    static let curve = Set(
        letters: letters("x", "y", "t", "\\theta", "a", "b", "n", "\\pi"),
        pages: [
            ("常用", [num("("), num(")"), abs, num(","), square, power, root, nthRoot] + trig + [expo, ln, lg, log, e, sub,
                     tex("\\lfloor \(B)\\rfloor", "\\lfloor #0\\rfloor ", "向下取整")] + letters("r", "k")),
            ("更多函数", arc + [fn("cot", "余切"), fn("sec", "正割"), fn("csc", "余割"),
                            tex("\\sin^2", "\\sin^{2}\\left(#0\\right)", "正弦的平方"), tex("\\cos^2", "\\cos^{2}\\left(#0\\right)", "余弦的平方"),
                            fn("sinh", "双曲正弦"), fn("cosh", "双曲余弦"), fn("tanh", "双曲正切"), integral,
                            tex("\(B)^3", "#@^{3}", "立方"), tex("\(B)^{-1}", "#@^{-1}", "负一次方"), tex("\\bmod", "\\bmod ", "取模"),
                            tex("\\lceil \(B)\\rceil", "\\lceil #0\\rceil ", "向上取整"), tex("\\{\(B)\\}", "\\{#0\\}", "小数部分"),
                            tex("\\operatorname{sgn}", "\\operatorname{sgn}\\left(#0\\right)", "符号函数"),
                            tex("\\max", "\\max\\left(#0,#?\\right)", "较大的一个"), tex("\\min", "\\min\\left(#0,#?\\right)", "较小的一个")]),
            ("字母", letters("\\alpha", "\\beta", "\\gamma", "\\delta", "\\lambda", "\\mu", "\\varphi", "\\omega", "\\rho", "\\sigma",
                           "\\tau", "c", "d", "h", "m", "p", "q", "s", "u", "v")),
        ])

    static let text = Set(
        letters: letters("x", "y", "\\theta", "\\pi", "A", "B", "C", "D"),
        pages: [
            ("常用", [num("("), num(")"), abs, num(","), square, power, root, nthRoot, sub,
                     tex("\\vec{\(B)}", "\\vec{#0}", "向量"), tex("\\overline{\(B)}", "\\overline{#0}", "上划线"), tex("{}^\\circ", "^{\\circ}", "度"),
                     sign("\\angle", "角"), sign("\\triangle", "三角形"), sign("\\perp", "垂直"), sign("\\parallel", "平行"),
                     sign("\\le", "小于等于"), sign("\\ge", "大于等于"), sign("\\ne", "不等于"), sign("\\pm", "正负")]),
            ("函数", trig + [expo, ln, lg, log, e] + arc + [sign("\\infty", "无穷大"), integral,
                     tex("\\sum", "\\sum_{#?}^{#?}", "求和"), tex("\\lim", "\\lim_{#?\\to #?}", "极限"), tex("f'", "'", "导数的一撇"),
                     wrap("[", "]", "方括号、闭区间"), tex("\\{\(B)\\}", "\\left\\{#0\\right\\}", "花括号、集合"), sign("<", "小于"), sign(">", "大于")]),
            ("几何、集合", [sign("\\cong", "全等"), sign("\\sim", "相似"), sign("\\odot", "圆"), sign("\\approx", "约等于"),
                       sign("\\in", "属于"), sign("\\notin", "不属于"), sign("\\subseteq", "包含于"), sign("\\subsetneqq", "真包含于"),
                       sign("\\cap", "交集"), sign("\\cup", "并集"), sign("\\complement", "补集"), sign("\\varnothing", "空集"),
                       sign("\\because", "因为"), sign("\\therefore", "所以"), sign("\\Rightarrow", "推出"), sign("\\Leftrightarrow", "等价于"),
                       sign("\\to", "箭头"), sign("\\cdot", "点乘"), tex("\\mathbb{R}", "\\mathbb{R}", "实数集"), sign("\\cdots", "省略号")]),
            ("字母", letters("\\alpha", "\\beta", "\\gamma", "\\lambda", "\\varphi", "\\omega", "a", "b", "c", "m",
                           "n", "r", "t", "E", "F", "M", "N", "O", "P", "S")),
        ])

    /// 退格、左右、ABC、清空、收起：两列四行
    static let editing: [[PadKey]] = [
        [PadKey(face: .symbol("delete.left"), action: .command("deleteBackward"), tip: "退格", repeats: true, wide: true)],
        [PadKey(face: .symbol("chevron.left"), action: .command("moveToPreviousChar"), tip: "光标左移", repeats: true),
         PadKey(face: .symbol("chevron.right"), action: .command("moveToNextChar"), tip: "光标右移", repeats: true)],
        [PadKey(face: .text("ABC"), action: .system, tip: "换成系统键盘打别的字"),
         PadKey(face: .text("清空"), action: .command("deleteAll"), tip: "清空输入框")],
        [PadKey(face: .symbol("keyboard.chevron.compact.down"), action: .close, tip: "收起键盘", wide: true)],
    ]
}

/// 管键盘：现在给哪个输入框打字、换成系统键盘没有
@MainActor
final class PadKeypad: ObservableObject {
    static let shared = PadKeypad()

    /// 0 画曲线，1 写文字
    @Published private(set) var kind = 0
    var set: PadKeySets.Set { kind == 0 ? PadKeySets.curve : PadKeySets.text }
    @Published var page = [0, 0]   // 两套键各自停在哪一页

    private weak var target: VisualMathField.Coordinator?
    private weak var content: UIView?
    /// 换成了系统键盘的那个输入框
    private weak var systemFor: UIView?
    private var owners: [ObjectIdentifier: Weak] = [:]
    private final class Weak { weak var value: VisualMathField.Coordinator?; init(_ v: VisualMathField.Coordinator) { value = v } }

    private init() {
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PadKeypad.shared.systemFor = nil }
        }
    }

    // MARK: 挂到网页上

    func attach(_ web: WKWebView, _ field: VisualMathField.Coordinator) {
        guard let content = web.scrollView.subviews.first(where: { NSStringFromClass(type(of: $0)).hasPrefix("WKContent") }) else { return }
        owners = owners.filter { $0.value.value != nil }
        owners[ObjectIdentifier(content)] = Weak(field)
        guard let sub = Self.subclass(of: type(of: content)), object_getClass(content) != sub else { return }
        object_setClass(content, sub)
        if content.isFirstResponder { content.reloadInputViews() }
    }

    private static var made: [ObjectIdentifier: AnyClass] = [:]
    /// WKContentView 的子类：inputView 换成公式键盘
    private static func subclass(of base: AnyClass) -> AnyClass? {
        if let c = made[ObjectIdentifier(base)] { return c }
        if NSStringFromClass(base).hasPrefix("GeoKeypad_") { return base }
        let name = "GeoKeypad_" + NSStringFromClass(base)
        if let c = NSClassFromString(name) { made[ObjectIdentifier(base)] = c; return c }
        guard let c = objc_allocateClassPair(base, name, 0) else { return nil }
        let input: @convention(block) (UIView) -> UIView? = { v in MainActor.assumeIsolated { PadKeypad.shared.inputView(for: v) } }
        class_addMethod(c, #selector(getter: UIResponder.inputView), imp_implementationWithBlock(input), "@@:")
        // 网页自带的“上一个 / 下一个输入框”那一条也不要
        let accessory: @convention(block) (UIView) -> UIView? = { _ in nil }
        class_addMethod(c, #selector(getter: UIResponder.inputAccessoryView), imp_implementationWithBlock(accessory), "@@:")
        // 键盘上面那条撤销、粗体、斜体的快捷栏：公式里用不上，还占一行高度
        let assistant: @convention(block) (UIView) -> UITextInputAssistantItem = { v in MainActor.assumeIsolated { PadKeypad.shared.assistant(for: v) } }
        class_addMethod(c, #selector(getter: UIResponder.inputAssistantItem), imp_implementationWithBlock(assistant), "@@:")
        objc_registerClassPair(c)
        made[ObjectIdentifier(base)] = c
        return c
    }

    private func inputView(for v: UIView) -> UIView? {
        content = v
        if let f = owners[ObjectIdentifier(v)]?.value {
            target = f
            let k = f.parent.expression ? 0 : 1
            if k != kind { kind = k }
        }
        if systemFor === v { return nil }
        return keyboard
    }
    /// 公式键盘上面什么都不要；系统键盘上面那条放一个“公式键盘”换回来
    private func assistant(for v: UIView) -> UITextInputAssistantItem { systemFor === v ? back : emptyAssistant }

    // MARK: 按键

    func press(_ k: PadKey) {
        guard let t = target else { return }
        switch k.action {
        case .put(let s): t.insert(s)
        case .command(let c): t.command(c)
        case .close:
            t.js("geo.blur()")
            content?.resignFirstResponder()
        case .system: useSystem(true)
        }
    }

    func useSystem(_ on: Bool) {
        systemFor = on ? content : nil
        content?.reloadInputViews()
    }

    // MARK: 视图

    private lazy var keyboard: UIInputView = {
        let v = UIInputView(frame: CGRect(x: 0, y: 0, width: 800, height: Self.height), inputViewStyle: .keyboard)
        v.allowsSelfSizing = true
        let host = UIHostingController(rootView: PadKeypadView(model: self))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        hosts.append(host)
        v.addSubview(host.view)
        let h = host.view.heightAnchor.constraint(equalToConstant: Self.height)
        h.priority = .init(999)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: v.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: v.topAnchor), host.view.bottomAnchor.constraint(equalTo: v.safeAreaLayoutGuide.bottomAnchor), h,
        ])
        return v
    }()

    private lazy var back: UITextInputAssistantItem = {
        let a = UITextInputAssistantItem()
        // 只给图标时系统只画图标：自己做一个带字的按钮
        var cfg = UIButton.Configuration.plain()
        cfg.title = "公式键盘"
        cfg.image = UIImage(systemName: "function")
        cfg.imagePadding = 5
        cfg.contentInsets = .init(top: 4, leading: 6, bottom: 4, trailing: 6)
        let button = UIButton(configuration: cfg, primaryAction: UIAction { _ in PadKeypad.shared.useSystem(false) })
        let b = UIBarButtonItem(customView: button)
        a.leadingBarButtonGroups = [UIBarButtonItemGroup(barButtonItems: [b], representativeItem: nil)]
        a.trailingBarButtonGroups = []
        return a
    }()
    private var hosts: [UIViewController] = []
    private let emptyAssistant: UITextInputAssistantItem = {
        let a = UITextInputAssistantItem()
        a.leadingBarButtonGroups = []
        a.trailingBarButtonGroups = []
        return a
    }()

    /// 四行键的高度：小屏矮一点，画面多留些
    static var compact: Bool {
        let s = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.size }.first ?? CGSize(width: 1000, height: 1000)
        return min(s.width, s.height) < 790
    }
    static var keyHeight: CGFloat { compact ? 42 : 48 }
    static var height: CGFloat { keyHeight * 4 + PadKeypadView.gap * 3 + 20 }
}

// MARK: - 键盘的样子

struct PadKeypadView: View {
    @ObservedObject var model: PadKeypad
    static let gap: CGFloat = 6
    @State private var scrolled: Int?

    var body: some View {
        GeometryReader { g in
            let set = model.set, kind = model.kind
            // 列宽：字母 2、数字 4、函数 5、编辑 2，加上翻页那一条
            let railW: CGFloat = 26, sections: CGFloat = 12, inner = min(g.size.width - 24, 1000)
            let unit = (inner - railW - sections * 3 - 13 * Self.gap) / 13
            let rowH = (g.size.height - 20 - 3 * Self.gap) / 4
            HStack(alignment: .top, spacing: sections) {
                grid(set.letters, cols: 2, unit: unit, rowH: rowH)
                grid(PadKeySets.digits, cols: 4, unit: unit, rowH: rowH)
                HStack(spacing: 2) {
                    pages(set, kind: kind, unit: unit, rowH: rowH)
                    rail(set, kind: kind).frame(width: railW)
                }
                editing(unit: unit, rowH: rowH)
            }
            .frame(width: inner)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
    }

    private func grid(_ keys: [PadKey], cols: Int, unit: CGFloat, rowH: CGFloat) -> some View {
        VStack(spacing: Self.gap) {
            ForEach(0..<(keys.count + cols - 1) / cols, id: \.self) { r in
                HStack(spacing: Self.gap) {
                    ForEach(keys[(r * cols)..<min(keys.count, r * cols + cols)]) { k in
                        KeyButton(key: k, width: unit, height: rowH) { model.press(k) }
                    }
                }
            }
        }
    }

    private func pages(_ set: PadKeySets.Set, kind: Int, unit: CGFloat, rowH: CGFloat) -> some View {
        let h = rowH * 4 + Self.gap * 3
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(set.pages.indices, id: \.self) { i in
                    grid(set.pages[i].keys, cols: 5, unit: unit, rowH: rowH)
                        .frame(height: h, alignment: .top)
                        .id(i)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding(get: { model.page[kind] }, set: { if let v = $0 { model.page[kind] = v } }))
        .frame(width: unit * 5 + Self.gap * 4, height: h)
        .id(kind)   // 换了一套键，从记住的那页开始
    }

    private func rail(_ set: PadKeySets.Set, kind: Int) -> some View {
        let i = model.page[kind], n = set.pages.count
        return VStack(spacing: 0) {
            arrow("chevron.up", enabled: i > 0, tip: i > 0 ? "上一页：" + set.pages[i - 1].name : "") { model.page[kind] = i - 1 }
            VStack(spacing: 6) {
                ForEach(0..<n, id: \.self) { j in
                    Circle().fill(j == i ? Color.accentColor : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                }
            }
            arrow("chevron.down", enabled: i < n - 1, tip: i < n - 1 ? "下一页：" + set.pages[i + 1].name : "") { model.page[kind] = i + 1 }
        }
        .animation(.easeOut(duration: 0.15), value: i)
    }

    private func arrow(_ name: String, enabled: Bool, tip: String, _ f: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { f() } } label: {
            Image(systemName: name).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.25)
        .accessibilityLabel(tip.isEmpty ? (name == "chevron.up" ? "已经是第一页" : "已经是最后一页") : tip)
    }

    private func editing(unit: CGFloat, rowH: CGFloat) -> some View {
        VStack(spacing: Self.gap) {
            ForEach(PadKeySets.editing.indices, id: \.self) { r in
                HStack(spacing: Self.gap) {
                    ForEach(PadKeySets.editing[r]) { k in
                        KeyButton(key: k, width: k.wide ? unit * 2 + Self.gap : unit, height: rowH) { model.press(k) }
                    }
                }
            }
        }
    }
}

/// 一个键。普通键松手时输入（在翻页区里滑动不会误按）；退格、左右按住连发
private struct KeyButton: View {
    let key: PadKey
    let width: CGFloat, height: CGFloat
    let action: () -> Void
    @State private var down = false
    @State private var timer: Timer?

    var body: some View {
        Group {
            if key.repeats {
                KeyFace(key: key, pressed: down)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !down else { return }
                            down = true
                            action()
                            timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
                                MainActor.assumeIsolated { repeatAgain() }
                            }
                        }
                        .onEnded { _ in stop() })
                    .onDisappear { stop() }
            } else {
                Button(action: action) { EmptyView() }.buttonStyle(KeyStyle(key: key))
            }
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(key.tip.isEmpty ? Self.spoken(key) : key.tip)
        .accessibilityAddTraits(.isKeyboardKey)
        .accessibilityAction { action() }
    }

    private func repeatAgain() {
        guard down else { return }
        action()
        timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in MainActor.assumeIsolated { if down { action() } } }
    }
    private func stop() {
        down = false
        timer?.invalidate()
        timer = nil
    }
    static func spoken(_ k: PadKey) -> String {
        switch k.face {
        case .text(let s): return s
        case .tex(let t): return t.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: PadKeySets.B, with: "")
        case .symbol(let s): return s
        }
    }

    struct KeyStyle: ButtonStyle {
        let key: PadKey
        func makeBody(configuration: Configuration) -> some View { KeyFace(key: key, pressed: configuration.isPressed) }
    }
}

private struct KeyFace: View {
    let key: PadKey
    let pressed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let fg: Color = pressed ? .white : .primary
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(pressed ? Color.accentColor : key.edit ? Color(uiColor: .systemGray4) : Color(uiColor: scheme == .dark ? .systemGray2 : .white))
                .shadow(color: .black.opacity(pressed ? 0 : 0.18), radius: 0, y: 1)
            switch key.face {
            case .text(let s): Text(s).font(.system(size: s.count > 1 ? 15 : 21)).foregroundStyle(fg)
            case .symbol(let s): Image(systemName: s).font(.system(size: 18, weight: .regular)).foregroundStyle(fg)
            case .tex(let t):
                LatexView(latex: t.replacingOccurrences(of: PadKeySets.B, with: PadKeySets.slot(pressed)), fontSize: 18, color: pressed ? .white : .label)
            }
        }
        .contentShape(Rectangle())
    }
}
