import AppKit
import GeoKernel

/// 菜单命令：菜单、快捷键共用
enum EditorCommand: String, CaseIterable {
    // 文件
    case insertImage, exportPDF, exportPNG, exportSVG
    #if os(macOS)
    case exportWSD   // Windows 版的在网页的导出菜单里（app.js）
    #endif
    case copyPDF, copySVG, exportTikZ, exportVideo
    // 操作
    case hideSelection, hideAllPoints, showAllHidden
    case toggleLabels, showPointLabels, hideAllLabels, resetLabels
    case toggleLock
    case markCenters, divide, fillHoles, fillCommon, rotate, clearInk
    case selectParents, selectChildren, selectSameKind, selectAllPoints, invertSelection
    // 显示
    case zoomIn, zoomOut, standardView, zoomFit, toggleShowHidden, toggleShowInk, assistant, toggleInspector, help, motionConsole, toggleAxes
    #if !os(iOS)
    case canvasOnly
    #endif

    enum Group: String, CaseIterable {
        case file = "文件", operate = "操作", view = "显示与帮助"
    }

    var group: Group {
        switch self {
        case .insertImage, .exportPDF, .exportPNG, .exportSVG, .copyPDF, .copySVG, .exportTikZ, .exportVideo: return .file
        #if os(macOS)
        case .exportWSD: return .file
        #endif
        #if !os(iOS)
        case .canvasOnly: return .view
        #endif
        case .zoomIn, .zoomOut, .standardView, .zoomFit, .toggleShowHidden, .toggleShowInk, .assistant, .toggleInspector, .help, .motionConsole, .toggleAxes: return .view
        default: return .operate
        }
    }

    var title: String {
        switch self {
        #if os(macOS)
        case .insertImage: return "插入图片或 Word 文档…"
        #else
        case .insertImage: return "插入图片…"
        #endif
        case .exportPDF: return "导出 PDF…"
        case .exportPNG: return "导出 PNG…"
        case .exportSVG: return "导出 SVG…"
        #if os(macOS)
        case .exportWSD: return "导出 WSD（EduEditer）…"
        #endif
        case .copyPDF: return "拷贝为 PDF"
        case .copySVG: return "拷贝为 SVG"
        case .exportTikZ: return "导出 TikZ…"
        case .exportVideo: return "导出动画（MP4 / GIF）…"
        case .hideSelection: return "隐藏 / 显示所选对象"
        case .hideAllPoints: return "隐藏全部点"
        case .showAllHidden: return "取消全部隐藏"
        case .toggleLabels: return "显示 / 取消所选标签"
        case .showPointLabels: return "显示全部点的标签"
        case .hideAllLabels: return "取消全部标签"
        case .resetLabels: return "自动重排标签"
        case .toggleLock: return "锁定 / 解锁位置"
        case .markCenters: return "标出三角形的四心"
        case .divide: return "n 等分点…"
        case .fillHoles: return "挖空填充"
        case .fillCommon: return "填充公共部分"
        case .rotate: return "旋转所选…"
        case .clearInk: return "清除所有手写批注"
        case .selectParents: return "选择父对象"
        case .selectChildren: return "选择子对象"
        case .selectSameKind: return "选择同类对象"
        case .selectAllPoints: return "选择全部点"
        case .invertSelection: return "反选"
        case .zoomIn: return "放大"
        case .zoomOut: return "缩小"
        case .standardView: return "标准视图"
        case .zoomFit: return "适应画面"
        case .toggleShowHidden: return "显示 / 不显示隐藏对象"
        case .toggleShowInk: return "显示 / 隐藏手写批注"
        case .assistant: return "AI 助手"
        case .toggleInspector: return "显示 / 隐藏检查器"
        case .help: return "GeoSketch 使用说明"
        case .motionConsole: return "显示 / 隐藏运动控制台"
        case .toggleAxes: return "显示 / 隐藏坐标系"
        #if !os(iOS)
        case .canvasOnly: return "只看画布"
        #endif
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .exportPDF: return KeyCombo("e", [.command, .shift])
        case .copyPDF: return KeyCombo("c", [.command, .option])
        case .exportTikZ: return KeyCombo("t", [.command, .shift])
        case .hideSelection: return KeyCombo("h", .command)
        case .toggleLabels: return KeyCombo("l", .command)
        case .invertSelection: return KeyCombo("i", [.command, .shift])
        case .zoomIn: return KeyCombo("=", .command)
        case .zoomOut: return KeyCombo("-", .command)
        case .standardView: return KeyCombo("0", [.command, .option])
        case .zoomFit: return KeyCombo("0", .command)
        case .toggleShowHidden: return KeyCombo("h", [.command, .shift])
        case .assistant: return KeyCombo("k", .command)
        case .toggleInspector: return KeyCombo("i", [.command, .option])
        case .help: return KeyCombo("/", [.command, .shift])
        case .motionConsole: return KeyCombo("m", [.command, .option])
        #if !os(iOS)
        case .canvasOnly: return KeyCombo("f", [.command, .option])
        #endif
        default: return nil
        }
    }
}

@MainActor
extension EditorModel {
    func run(_ a: ShortcutAction) {
        FieldCommit.flush()
        switch a {
        case .tool(let t): tool = t == .freeTransform && tool == t ? .select : t   // 再按一次 ⌘T 就是完成
        case .command(let c): run(c)
        }
    }

    func run(_ c: EditorCommand) {
        FieldCommit.flush()
        switch c {
        case .insertImage: insertImage()
        case .exportPDF: Exporter.exportPDF(self)
        case .exportPNG: Exporter.exportPNG(self)
        case .exportSVG: Exporter.exportSVG(self)
        #if os(macOS)
        case .exportWSD: Exporter.exportWSD(self)
        #endif
        case .copyPDF: Exporter.copyToPasteboard(self)
        case .copySVG: Exporter.copySVG(self)
        case .exportTikZ: activeSheet = .tikz
        case .exportVideo: activeSheet = .recordVideo
        case .hideSelection: hideSelection()
        case .hideAllPoints: hideAllPoints()
        case .showAllHidden: showAllHidden()
        case .toggleLabels: toggleLabels()
        case .showPointLabels: setLabels(sketch.objects.filter { $0.kind == .point && isListed($0) }, visible: true)
        case .hideAllLabels: setLabels(sketch.objects.filter { isListed($0) }, visible: false)
        case .resetLabels: resetLabels()
        case .toggleLock: toggleLock()
        case .markCenters: markCenters(TriangleCenterKind.allCases)
        case .divide:
            if let t = divideTarget { activeSheet = .divide(t) } else { status.message = "先选中一条线段、圆弧、圆，或两个点" }
        case .fillHoles: fill(.difference)
        case .fillCommon: fill(.intersection)
        case .toggleAxes: toggleAxes()
        case .rotate:
            guard !selection.isEmpty else { return needSelection() }
            tool = .rotate
        case .clearInk: clearAllInk()
        case .selectParents: selectRelatives(parents: true)
        case .selectChildren: selectRelatives(parents: false)
        case .selectSameKind:
            let kinds = Set(selectedObjects.map(\.kind))
            guard !kinds.isEmpty else { return needSelection() }
            selection = Set(sketch.objects.filter { isListed($0) && kinds.contains($0.kind) }.map(\.id))
        case .selectAllPoints:
            selection = Set(sketch.objects.filter { isListed($0) && $0.kind == .point }.map(\.id))
        case .invertSelection:
            selection = Set(sketch.objects.filter { isListed($0) }.map(\.id)).subtracting(selection)
        case .zoomIn: zoomStep(true)
        case .zoomOut: zoomStep(false)
        case .standardView: standardView()
        case .zoomFit: zoomToFit()
        case .toggleShowHidden: showHidden.toggle()
        case .toggleShowInk: toggleShowInk()
        case .assistant: assistantRequest += 1
        case .toggleInspector: inspectorRequest += 1
        case .help: helpRequest += 1
        case .motionConsole: showMotionConsole.toggle()
        #if !os(iOS)
        case .canvasOnly: BoardPanels.shared.toggleBare()
        #endif
        }
    }

    /// 批量命令会作用到的对象：看得见的，不含坐标轴内部的轴线
    func isListed(_ o: GeoObject) -> Bool {
        if case .axisLine = o.definition { return false }
        if o.kind == .ink && !showInk { return false }
        return !o.hidden || showHidden
    }

    private func needSelection() { status.message = "先选中对象" }

    // MARK: 隐藏

    /// 隐藏所选；所选都已隐藏（“显示隐藏对象”时）则恢复显示。没有选中对象时隐藏全部点
    func hideSelection() {
        guard !selection.isEmpty else { return hideAllPoints() }
        var ids = selection
        // 填充由多边形画、描边由边画的多边形：边跟着一起隐藏
        for o in selectedObjects where hasOwnEdges(o) { ids.formUnion(edges(ofPolygon: o.id)) }
        if selectedObjects.allSatisfy(\.hidden) {
            edit(ids, action: "显示") { $0.hidden = false }
            return
        }
        let n = selection.count
        edit(ids, action: "隐藏") { $0.hidden = true }
        if !showHidden { selection = [] }
        status.message = "已隐藏 \(n) 个对象；“编辑 → 隐藏和显示 → 取消全部隐藏”可以恢复"
    }

    func hideAllPoints() {
        let ids = Set(sketch.objects.filter { $0.kind == .point && !$0.hidden }.map(\.id))
        guard !ids.isEmpty else { status.message = "没有可隐藏的点"; return }
        edit(ids, action: "隐藏全部点") { $0.hidden = true }
        if !showHidden { selection.subtract(ids) }
        status.message = "已隐藏全部点（\(ids.count) 个），⌘Z 撤销"
    }

    func showAllHidden() {
        let ids = Set(sketch.objects.filter { $0.hidden && !SmartSnap.isHelper($0) }.map(\.id))   // 自动生成的辅助线不显示
        guard !ids.isEmpty else { status.message = "没有隐藏的对象"; return }
        edit(ids, action: "取消全部隐藏") { $0.hidden = false }
        status.message = "已显示 \(ids.count) 个对象"
    }

    // MARK: 标签

    /// 能显示标签的对象。多边形、圆弧这类对象的名字（poly1、arc1）没有意义，只有写了文字才显示
    private func labelable(_ o: GeoObject, show: Bool) -> Bool {
        switch o.kind {
        case .text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration: return false
        case .point, .line, .circle, .function, .sequence, .angle: return true
        case .polygon, .conic, .arc, .locus: return !show || !(o.label.text ?? "").isEmpty
        }
    }

    func toggleLabels() {
        guard !selection.isEmpty else { return needSelection() }
        let targets = selectedObjects.filter { labelable($0, show: true) }
        setLabels(selectedObjects, visible: targets.contains { !$0.label.visible })
    }

    func setLabels(_ objs: [GeoObject], visible: Bool) {
        let ids = Set(objs.filter { labelable($0, show: visible) && $0.label.visible != visible }.map(\.id))
        guard !ids.isEmpty else { status.message = visible ? "没有需要显示的标签" : "没有需要取消的标签"; return }
        // 没写过文字的角标记显示度数，而不是 ang1 这样的名字
        let angles = Dictionary(uniqueKeysWithValues: ids.compactMap { id in angleValueLabel(id).map { (id, $0) } })
        edit(ids, action: visible ? "显示标签" : "取消标签") { o in
            if visible, (o.label.text ?? "").isEmpty, let t = angles[o.id] { o.label.text = t }
            o.label.visible = visible
        }
        status.message = "已\(visible ? "显示" : "取消") \(ids.count) 个标签"
    }

    /// 让标签重新自动避让；没有选中时对全部标签生效
    func resetLabels() {
        let objs = (selection.isEmpty ? sketch.objects.filter(isListed) : selectedObjects).filter { labelable($0, show: true) }
        let ids = Set(objs.filter { !$0.label.auto }.map(\.id))
        guard !ids.isEmpty else { status.message = "标签已经是自动排列的"; return }
        edit(ids, action: "自动重排标签") { $0.label.auto = true }
        status.message = "已重排 \(ids.count) 个标签；拖动某个标签可以手动放置"
    }

    // MARK: 锁定、父子对象

    func toggleLock() {
        let free = selectedObjects.filter(\.definition.isFree)
        guard !free.isEmpty else { status.message = "先选中自由点等可以移动的对象"; return }
        let lock = free.contains { !$0.locked }
        edit(Set(free.map(\.id)), action: lock ? "锁定" : "解锁") { $0.locked = lock }
        status.message = "已\(lock ? "锁定" : "解锁") \(free.count) 个对象"
    }

    func selectRelatives(parents: Bool) {
        guard !selection.isEmpty else { return needSelection() }
        let name = parents ? "父对象" : "子对象"
        let usable = relatives(parents: parents)
        guard !usable.isEmpty else {
            let ids = Set(selectedObjects.flatMap(\.parents))
            let hidden = sketch.objects.contains { $0.hidden && (parents ? ids.contains($0.id) : $0.parents.contains(where: selection.contains)) }
            status.message = hidden ? "\(name)都是隐藏的；先用“显示 → 显示隐藏对象”" : "没有\(name)"
            return
        }
        selection = Set(usable.map(\.id))
    }
}

extension SpaceEditorModel {
    /// 三维画板里也能用的菜单命令（缩放、视图、坐标轴、AI 助手）。返回 false 表示不归它管
    @discardableResult
    func run(_ c: EditorCommand) -> Bool {
        switch c {
        case .zoomIn: zoomStep(true)
        case .zoomOut: zoomStep(false)
        case .standardView: resetView()
        case .zoomFit: zoomToFit()
        case .toggleAxes: toggleAxes()
        case .assistant: assistantRequest += 1
        #if !os(iOS)
        case .canvasOnly: BoardPanels.shared.toggleBare()
        #endif
        default: return false
        }
        return true
    }
}
