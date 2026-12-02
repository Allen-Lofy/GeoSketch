import AppKit
import GeoKernel

/// 画布上的右键菜单。先算出内容（方便测试），再变成 NSMenu
struct MenuEntry {
    enum Kind {
        case action(() -> Void)
        case submenu([MenuEntry])
        case separator
    }
    var title = ""
    var kind: Kind
    var checked = false
    var swatch: RGBA?

    static func item(_ t: String, checked: Bool = false, swatch: RGBA? = nil, _ f: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: t, kind: .action(f), checked: checked, swatch: swatch)
    }
    static func submenu(_ t: String, _ items: [MenuEntry]) -> MenuEntry { MenuEntry(title: t, kind: .submenu(items)) }
    static let separator = MenuEntry(kind: .separator)
}

@MainActor
extension EditorModel {
    /// 右键单击处的菜单；点在没选中的对象上时先选中它，点在空白处取消选择
    func contextMenu(at p: CGPoint) -> [MenuEntry] {
        FieldCommit.flush()
        let hit = hitTest(p, kinds: [.point, .text]) ?? hitLabel(p) ?? hitTest(p, includeLockedImages: true)
        if let id = hit {
            if !selection.contains(id) { selection = [id] }
        } else {
            selection = []
        }
        return selection.isEmpty ? blankMenu(at: p) : objectMenu()
    }

    private func command(_ c: EditorCommand, _ title: String? = nil) -> MenuEntry {
        let key = ShortcutStore.shared.combo(c).map { "（\($0.display)）" } ?? ""
        return .item((title ?? c.title) + key) { [weak self] in self?.run(c) }
    }

    private func blankMenu(at p: CGPoint) -> [MenuEntry] {
        let w = viewport.toWorld(p)
        var m: [MenuEntry] = []
        if Clipboard.canPaste() { m += [.item("粘贴到这里") { [weak self] in if let self { Clipboard.paste(self, at: w) } }] }
        m += [.item("拷贝整个画板") { [weak self] in if let self { Clipboard.copy(self) } },
              command(.insertImage), .separator,
              .item("全选") { [weak self] in self?.selectAll() }, command(.selectAllPoints), .separator,
              command(.zoomFit), command(.resetLabels)]
        if sketch.objects.contains(where: { $0.hidden && !SmartSnap.isHelper($0) }) {
            m += [.separator, command(.toggleShowHidden, showHidden ? "不显示隐藏对象" : "显示隐藏对象"), command(.showAllHidden)]
        }
        return m
    }

    private func objectMenu() -> [MenuEntry] {
        let objs = selectedObjects
        let kinds = Set(objs.map(\.kind))
        var m: [MenuEntry] = []
        if objs.count == 1, let o = objs.first, ![.axes, .image, .slider, .solid].contains(o.kind) {
            m.append(.item(o.kind == .text ? "编辑文本…" : "编辑标注…") { [weak self] in self?.editRequest = LabelEditRequest(target: .object(o.id)) })
        }
        if !kinds.isSubset(of: [.text, .axes, .solid, .slider, .image]) {
            m += [command(.toggleLabels, objs.contains { !$0.label.visible } ? "显示标签" : "取消标签"), command(.resetLabels)]
        }
        if !m.isEmpty { m.append(.separator) }

        // 样式
        let styleCount = m.count
        func style<T: Equatable>(_ title: String, _ kp: WritableKeyPath<Style, T>, _ fallback: T, stroke: Bool, _ options: [(String, T)]) -> MenuEntry {
            let b = styleBinding(kp, fallback: fallback, action: title, stroke: stroke, coalesce: false)
            return .submenu(title, options.map { name, v in .item(name, checked: b.wrappedValue == v) { b.wrappedValue = v } })
        }
        if !kinds.isSubset(of: [.image]) {
            let b = styleBinding(\.color, fallback: RGBA.ink, action: "颜色", stroke: false, coalesce: false)
            m.append(.submenu("颜色", ColorEditor.named.map { name, c in .item(name, checked: b.wrappedValue == c, swatch: c) { b.wrappedValue = c } }))
        }
        if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .conic, .arc, .locus, .solid, .angle]) {
            m.append(style("粗细", \.lineWidth, 1.5, stroke: true, [0.5, 1, 1.5, 2, 2.5, 3, 4].map { (AxesLayoutFormat.format($0), $0) }))
            m.append(style("线型", \.dash, .solid, stroke: true, [("实线", .solid), ("虚线", .dashed), ("点线", .dotted)]))
        }
        if kinds.contains(.point) {
            m.append(style("点大小", \.pointSize, 4, stroke: false, [2, 3, 4, 5, 6, 8].map { (AxesLayoutFormat.format($0), $0) }))
            m.append(style("圆点", \.showDot, true, stroke: false, [("显示", true), ("不画（仍可拖动）", false)]))
        }
        if !kinds.isDisjoint(with: [.circle, .polygon, .angle, .conic, .arc]) {
            m.append(style("填充", \.fillOpacity, 0, stroke: false, [("无", 0), ("10%", 0.1), ("20%", 0.2), ("35%", 0.35), ("50%", 0.5), ("100%", 1)]))
        }
        if m.count > styleCount { m.append(.separator) }

        // 三角形的心：选中三个不共线的点，或一个三角形
        if let t = selectedTriangle {
            let names = t.map { sketch[$0]?.name ?? "" }.joined()
            m.append(.submenu("△\(names) 的心", [
                command(.markCenters, "四心都标"), .separator,
            ] + TriangleCenterKind.allCases.map { k in .item(k.title) { [weak self] in self?.markCenters([k]) } } + [
                .separator,
                .item("外接圆（带外心）") { [weak self] in self?.markCenters([.circumcenter], circumcircle: true) },
                .item("内切圆（带内心）") { [weak self] in self?.markCenters([.incenter], incircle: true) },
                .separator,
                .item("带辅助线…") { [weak self] in self?.activeSheet = .triangleCenters(a: t[0], b: t[1], c: t[2]) },
            ]))
            m.append(.separator)
        }

        // 父子对象
        let parents = relatives(parents: true), children = relatives(parents: false)
        func list(_ title: String, _ os: [GeoObject], _ all: EditorCommand) -> MenuEntry? {
            guard !os.isEmpty else { return nil }
            var items = os.prefix(20).map { o in MenuEntry.item("\(o.name)　\(sketch.describe(o))") { [weak self] in self?.selection = [o.id] } }
            if os.count > 1 { items = [command(all, "全部选中（\(os.count) 个）"), .separator] + items }
            return .submenu(title, items)
        }
        let rel = [list("父对象", parents, .selectParents), list("子对象", children, .selectChildren)].compactMap { $0 }
        m += rel
        if !rel.isEmpty { m.append(.separator) }

        m.append(command(.hideSelection, objs.allSatisfy(\.hidden) ? "取消隐藏" : "隐藏"))
        if objs.contains(where: \.definition.isFree) {
            m.append(command(.toggleLock, objs.filter(\.definition.isFree).contains { !$0.locked } ? "锁定位置" : "解锁"))
        }
        m += [.separator,
              .item("拷贝") { [weak self] in if let self { Clipboard.copy(self) } },
              .item("剪切") { [weak self] in if let self { Clipboard.cut(self) } },
              .item("删除") { [weak self] in self?.deleteSelection() }]
        return m
    }

    /// 直接的父对象 / 子对象（看得见的；不含坐标轴）
    func relatives(parents: Bool, of ids: Set<UUID>? = nil) -> [GeoObject] {
        let ids = ids ?? selection
        let wanted = Set(sketch.objects.filter { ids.contains($0.id) }.flatMap(\.parents))
        return sketch.objects.filter { o in
            (parents ? wanted.contains(o.id) : o.parents.contains(where: ids.contains)) && isListed(o) && o.kind != .axes && !ids.contains(o.id)
        }
    }
}

/// 带闭包的菜单项
@MainActor
private final class ClosureItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, _ f: @escaping () -> Void) {
        handler = f
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

extension NSMenu {
    @MainActor
    convenience init(entries: [MenuEntry]) {
        self.init()
        autoenablesItems = false
        for e in entries {
            switch e.kind {
            case .separator:
                addItem(.separator())
            case .action(let f):
                let i = ClosureItem(e.title, f)
                i.state = e.checked ? .on : .off
                if let c = e.swatch {
                    i.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
                        c.nsColor.setFill()
                        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
                        p.fill()
                        NSColor.gray.withAlphaComponent(0.5).setStroke()
                        p.stroke()
                        return true
                    }
                }
                addItem(i)
            case .submenu(let items):
                let i = NSMenuItem(title: e.title, action: nil, keyEquivalent: "")
                i.submenu = NSMenu(entries: items)
                addItem(i)
            }
        }
    }
}
