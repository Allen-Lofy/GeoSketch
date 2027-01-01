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
    var enabled = true
    enum ClipboardAction: String { case copy, cut }
    var clipboard: ClipboardAction?
    var checked = false
    var swatch: RGBA?

    static func item(_ t: String, clipboard: ClipboardAction? = nil, checked: Bool = false, swatch: RGBA? = nil, _ f: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: t, kind: .action(f), clipboard: clipboard, checked: checked, swatch: swatch)
    }
    static func submenu(_ t: String, _ items: [MenuEntry]) -> MenuEntry { MenuEntry(title: t, kind: .submenu(items)) }
    static func note(_ title: String) -> MenuEntry { MenuEntry(title: title, kind: .action({}), enabled: false) }

    /// 对象、作图、外观和常用操作。首层留出空间给变换和删除。
    static func object(_ name: String, actions: [MenuEntry], appearance: [MenuEntry], common: [MenuEntry]) -> [MenuEntry] {
        var m: [MenuEntry] = [.note(name)]
        let items = actions.filter { if case .separator = $0.kind { return false }; return true }
        let limit = items.first?.title == "设为" ? 8 : min(6, max(3, 13 - appearance.count - common.count))
        if items.count > limit {
            m += items.prefix(limit - 1)
            m.append(.submenu("更多作图", Array(items.dropFirst(limit - 1))))
        } else { m += items }
        if !appearance.isEmpty { m += [.separator] + appearance }
        return m + [.separator] + common
    }

    static let separator = MenuEntry(kind: .separator)
}

@MainActor
extension EditorModel {
    /// 右键单击处的菜单；点在没选中的对象上时先选中它，点在空白处仍对所选对象操作
    func contextMenu(at p: CGPoint) -> [MenuEntry] {
        FieldCommit.flush()
        let hit = hitTest(p, kinds: [.point, .text, .button]) ?? hitLabel(p) ?? hitTest(p, includeLockedImages: true)
        if let id = hit {
            if !selection.contains(id) { selection = [id] }
        }
        // 选中的对象已经删掉、看不见时不算
        if selectedObjects.isEmpty { return blankMenu(at: p) }
        return objectMenu(at: p, onBlank: hit == nil)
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
              command(.standardView), command(.zoomFit), command(.resetLabels)]
        // 填充：点在线围成的区域里
        if fillArrangement().face(at: w) != nil {
            m += [.separator, .item("填充这块区域") { [weak self] in self?.fillClick(at: p) },
                  toolItem(.fill, "用填充工具点选区域") { $0.tool = .fill }]
        }
        m += [.separator, axesMenu()]
        let programs = pluginMenu()
        if !programs.isEmpty { m.append(.submenu("插件", programs)) }
        if !sketch.objects.isEmpty { m.append(layerMenu()) }
        if hasInk {
            m += [.separator,
                  command(.toggleShowInk, showInk ? "隐藏手写批注" : "显示手写批注"),
                  command(.clearInk)]
        }
        if sketch.objects.contains(where: { $0.hidden && !SmartSnap.isHelper($0) }) {
            m += [.separator, command(.toggleShowHidden, showHidden ? "不显示隐藏对象" : "显示隐藏对象"), command(.showAllHidden)]
        }
        return m
    }

    /// 右键空白处的“坐标系”：没有就插入（直角、极坐标、只要网格），有了就开关 x 轴、y 轴、网格
    private func axesMenu() -> MenuEntry {
        guard let ax = sketch.objects.first(where: { $0.kind == .axes }), case .axes(let spec) = ax.definition else {
            func insert(_ name: String) -> MenuEntry {
                .item(name) { [weak self] in
                    if let t = BuiltinTemplates.all.first(where: { $0.name == name }) { self?.insertTemplate(t) }
                }
            }
            return .submenu("坐标系", [.item("插入坐标系") { [weak self] in self?.toggleAxes() }, insert("坐标系（网格）"), insert("网格（无坐标轴）"), insert("极坐标系")])
        }
        func flag(_ title: String, _ kp: WritableKeyPath<AxesSpec, Bool>) -> MenuEntry {
            let on = spec[keyPath: kp]
            return .item(title, checked: on) { [weak self] in
                guard let self else { return }
                if ax.hidden { self.toggleAxes() }
                self.axesBinding(ax.id, kp, fallback: on).wrappedValue = !on
            }
        }
        return .submenu("坐标系", [
            .item(ax.hidden ? "显示坐标系" : "隐藏坐标系") { [weak self] in self?.toggleAxes() }, .separator,
            flag(spec.polar ? "极轴" : "x 轴", \.showXAxis), flag("y 轴", \.showYAxis), flag("网格", \.showGrid), flag("极坐标网格", \.polar), .separator,
            .item("坐标系设置…") { [weak self] in self?.selection = [ax.id] },
        ])
    }

    private func objectMenu(at p: CGPoint, onBlank: Bool) -> [MenuEntry] {
        let objs = selectedObjects
        let kinds = Set(objs.map(\.kind))
        var m: [MenuEntry] = []
        if objs.count == 1, let o = objs.first, case .image(let spec) = o.definition, spec.space != nil {
            m.append(.item("转为平面图形（可单独改）") { [weak self] in _ = self?.flattenSpaceFigure(o.id) })
        }
        if objs.count == 1, let o = objs.first, ![.axes, .grid, .image, .slider, .solid, .ink, .button, .iteration].contains(o.kind) {
            m.append(.item(o.kind == .text ? "编辑文本…" : "编辑标注…") { [weak self] in self?.editRequest = LabelEditRequest(target: .object(o.id)) })
        }
        if !kinds.isSubset(of: [.text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration]) {
            m += [command(.toggleLabels, objs.contains { !$0.label.visible } ? "显示标签" : "取消标签"), command(.resetLabels)]
        }
        // 样式
        var labels = m
        m = []
        func style<T: Equatable>(_ title: String, _ kp: WritableKeyPath<Style, T>, _ fallback: T, stroke: Bool, _ options: [(String, T)]) -> MenuEntry {
            let b = styleBinding(kp, fallback: fallback, action: title, stroke: stroke, coalesce: false)
            return .submenu(title, options.map { name, v in .item(name, checked: b.wrappedValue == v) { b.wrappedValue = v } })
        }
        if !kinds.isSubset(of: [.image, .iteration]) {
            let b = styleBinding(\.color, fallback: RGBA.ink, action: "颜色", stroke: false, coalesce: false)
            m.append(.submenu("颜色", NamedColors.all.map { name, c in .item(name, checked: b.wrappedValue == c, swatch: c) { b.wrappedValue = c } }))
        }
        if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .sequence, .conic, .arc, .locus, .solid, .angle, .ink]) {
            let unit = settings.value.lineWidthUnit
            let widths = [0.5, 1, 1.5, 2, 2.5, 3, 4].map { (AxesLayoutFormat.format(unit.display($0), decimals: unit.decimals), $0) }
            m.append(style("粗细（\(unit.rawValue)）", \.lineWidth, 1.5, stroke: true, widths))
        }
        if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .conic, .arc, .locus, .solid, .angle]) {
            m.append(style("线型", \.dash, .solid, stroke: true, [("实线", .solid), ("虚线", .dashed), ("点线", .dotted)]))
        }
        if kinds.contains(.point) || kinds.contains(.sequence) {
            m.append(style("点大小", \.pointSize, 4, stroke: false, [2, 3, 4, 5, 6, 8].map { (AxesLayoutFormat.format($0), $0) }))
        }
        if kinds.contains(.point) {
            let hollow = pointStyleBinding(\.hollow, fallback: false, action: "空心点")
            m.append(.item("空心点", checked: hollow.wrappedValue) { hollow.wrappedValue.toggle() })
            let outline = pointStyleBinding(\.pointOutline, fallback: RGBA.black, action: "外圈颜色")
            m.append(.submenu("外圈颜色", NamedColors.all.map { name, c in
                .item(name, checked: outline.wrappedValue == c, swatch: c) { outline.wrappedValue = c }
            }))
            m.append(style("圆点", \.showDot, true, stroke: false, [("显示", true), ("不画（仍可拖动）", false)]))
        }
        // 填充：深浅、样式，以及几个图形之间的挖空 / 公共部分
        var fillItems: [MenuEntry] = []
        if !kinds.isDisjoint(with: [.circle, .polygon, .angle, .conic, .arc]) {
            let b = styleBinding(\.fillOpacity, fallback: 0, action: "填充", stroke: false, coalesce: false)
            fillItems += [("无", 0), ("10%", 0.1), ("20%", 0.2), ("35%", 0.35), ("50%", 0.5), ("100%", 1)].map { name, v in
                .item(name, checked: b.wrappedValue == v) { b.wrappedValue = v }
            }
        }
        if !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) {
            let b = styleBinding(\.pattern, fallback: .solid, action: "填充样式", stroke: false, coalesce: false)
            let o = styleBinding(\.fillOpacity, fallback: 0, action: "填充", stroke: false, coalesce: false)
            fillItems.append(.submenu("样式", FillPattern.allCases.map { p in
                .item(p.title, checked: b.wrappedValue == p) {
                    b.wrappedValue = p
                    if o.wrappedValue == 0 { o.wrappedValue = p == .solid ? 0.2 : 0.25 }   // 还没填充的，选了样式就填上
                }
            }))
        }
        if fillableCount >= 2 {
            if !fillItems.isEmpty { fillItems.append(.separator) }
            if let t = fillHolesTitles {
                fillItems += [command(.fillHoles, t.0), .item(t.1) { [weak self] in self?.fill(.difference, reversed: true) }]
            } else { fillItems.append(command(.fillHoles)) }
            fillItems.append(command(.fillCommon))
        }
        if !fillItems.isEmpty {
            fillItems += [.separator, toolItem(.fill, "用填充工具点选区域") { $0.tool = .fill }]
            m.append(.submenu("填充", fillItems))
        }
        var appearance: [MenuEntry] = []
        if !m.isEmpty { appearance.append(.submenu("样式", m)) }
        m = constructionItems(at: p)
        if let o = objs.first, objs.count == 1, o.kind == .text || o.kind == .image {
            m = labels + m
            labels = []
        }

        // 三角形的心：选中三个不共线的点，或一个三角形
        if let t = selectedTriangle {
            let names = t.map { sketch[$0]?.name ?? "" }.joined()
            m.append(.submenu("△\(names) 的心", [
                command(.markCenters, "四心都标"), .separator,
            ] + TriangleCenterKind.allCases.map { k in .item(k.title) { [weak self] in self?.markCenters([k]) } } + (space[t[0]] != nil ? [] : [
                .separator,
                .item("外接圆（带外心）") { [weak self] in self?.markCenters([.circumcenter], circumcircle: true) },
                .item("内切圆（带内心）") { [weak self] in self?.markCenters([.incenter], incircle: true) },
                .separator,
                .item("带辅助线…") { [weak self] in self?.activeSheet = .triangleCenters(a: t[0], b: t[1], c: t[2]) },
            ])))
            m.append(.separator)
        }

        // 立体图形
        if let id = deformableSolid, let spec = deformableSpec, sketch[id]?.locked == false {
            let options = reshapeOptions(id)
            m.append(.item("保形（拖动只改大小）", checked: spec.keepShape) { [weak self] in
                self?.coalesceKeyReset()
                self?.editSolid(id, action: "保形") { $0.keepShape.toggle() }
            })
            if !options.isEmpty {
                m.append(.submenu("快速变形", options.map { o in .item(o.title) { [weak self] in self?.reshapeSolid(id, o.shape, action: "变形") } }))
            }
            if spec.kind == .pyramid {
                let names = solidBaseNames(id)
                m.append(.submenu("顶点在正上方", SolidBuilder.feet(spec).prefix(spec.clampedSides + 1).enumerated().map { i, f in
                    .item(i > 0 && i <= names.count ? names[i - 1] : f.name, checked: f.at.distance(to: spec.shift) < 1e-6) { [weak self] in
                        self?.coalesceKeyReset()
                        self?.editSolid(id, action: "棱锥的顶点") { $0.shift = f.at }
                    }
                }))
            }
            m.append(.separator)
        }

        // 等分、变换（填充在上面的“填充”子菜单里）

        if let t = divideTarget {
            m.append(.submenu("等分", [2, 3, 4, 5, 6, 8].map { n in .item("\(n) 等分") { [weak self] in self?.divide(t, into: n) } }
                + [.separator, command(.divide, "其他…")]))
        }
        if objs.contains(where: Sketch.isTransformable) {
            let transforms: [Tool] = [.freeTransform, .translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix]
            let options: [MenuEntry] = transforms.map { t in
                let title = t == .freeTransform ? "自由变换" : t.title + "…"
                if t == .rotate && ShortcutStore.shared.combo(t) == nil { return command(.rotate, title) }
                return toolItem(t, title) { editor in
                    if editor.tool == t { editor.tool = .select }
                    editor.tool = t
                }
            }
            appearance.insert(.submenu("图形变换", options), at: 0)
        }
        if !labels.isEmpty { appearance.append(.submenu("标签", labels)) }
        if !objs.isEmpty && objs.allSatisfy({ $0.kind == .point }) {
            let pointIDs = orderedSelectedObjects.map(\.id)
            m.append(.item("迭代…") { [weak self] in self?.startIteration(sources: pointIDs) })
        }
        let actions = m
        m = []
        let programs = pluginMenu()
        if !programs.isEmpty { m.append(.submenu("插件", programs)) }
        if canMakeTool { m.append(.item("把所选做成自定义工具") { [weak self] in self?.makeToolFromSelection() }) }


        // 操作按钮
        let btnMenu = addButtonMenu()
        if !btnMenu.isEmpty {
            m.append(.submenu("添加按钮", btnMenu))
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
        if !m.isEmpty { m.append(.separator) }
        m += [.item("拷贝（⌘C）", clipboard: .copy) { [weak self] in if let self { Clipboard.copy(self) } },
              .item("剪切（⌘X）", clipboard: .cut) { [weak self] in if let self { Clipboard.cut(self) } }]
        var common = [command(.hideSelection, objs.allSatisfy(\.hidden) ? "取消隐藏" : "隐藏")]
        if objs.contains(where: \.definition.isFree) {
            common.append(command(.toggleLock, objs.filter(\.definition.isFree).contains { !$0.locked } ? "锁定位置" : "解锁"))
        }
        if onBlank {
            let w = viewport.toWorld(p)
            if Clipboard.canPaste() { m.append(.item("粘贴到这里") { [weak self] in if let self { Clipboard.paste(self, at: w) } }) }
            m.append(.item("取消选择") { [weak self] in self?.selection = [] })
        }
        common.append(.submenu("更多操作", m))
        common.append(.item("删除") { [weak self] in self?.deleteSelection() })
        return MenuEntry.object(selectionTitle, actions: actions, appearance: appearance, common: common)
    }

    /// 直接的父对象 / 子对象（看得见的；不含坐标轴）
    func relatives(parents: Bool, of ids: Set<UUID>? = nil) -> [GeoObject] {
        let ids = ids ?? selection
        let wanted = Set(sketch.objects.filter { ids.contains($0.id) }.flatMap(\.parents))
        return sketch.objects.filter { o in
            (parents ? wanted.contains(o.id) : o.parents.contains(where: ids.contains)) && isListed(o) && !SmartSnap.isHelper(o) && o.kind != .axes && !ids.contains(o.id)
        }
    }

    /// 右键菜单里的“添加按钮”子菜单
    private func addButtonMenu() -> [MenuEntry] {
        let ordered = orderedSelectedObjects
        var items: [MenuEntry] = []
        let toggleTargets = ordered.filter { $0.kind != .button }.map(\.id)
        if !toggleTargets.isEmpty {
            items.append(.item("显示 / 隐藏所选") { [weak self] in
                self?.addButton(action: .toggle(targets: toggleTargets))
            })
        }
        let animTargets = ordered.filter(canAnimate).map(\.id)
        if !animTargets.isEmpty {
            items.append(.item("让所选动起来") { [weak self] in
                self?.addButton(action: .animate(targets: animTargets))
            })
        }
        if let pair = moveButtonPair {
            items.append(.item("移动 \(pair.from.name) 到 \(pair.to.name)") { [weak self] in
                self?.addButton(action: .move(point: pair.from.id, target: pair.to.id, duration: 1.0, returnToOrigin: true))
            })
        }
        let btnTargets = ordered.filter { $0.kind == .button }.map(\.id)
        if btnTargets.count >= 2 {
            items.append(.item("合成系列按钮") { [weak self] in
                self?.addButton(action: .series(buttons: btnTargets, simultaneous: false))
            })
        }
        return items
    }
}
