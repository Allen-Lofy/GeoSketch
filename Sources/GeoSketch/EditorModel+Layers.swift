import Foundation
import GeoKernel

/// “显示哪些图形”：默认全部显示，由用户按类别关掉
enum FigureLayer: String, CaseIterable, Identifiable {
    case points, lines, shapes, curves, notes, controls, axes
    var id: String { rawValue }

    var title: String {
        switch self {
        case .points: return "点"
        case .lines: return "线段、直线、向量"
        case .shapes: return "圆、多边形、立体"
        case .curves: return "函数和曲线"
        case .notes: return "文字、角标记、批注"
        case .controls: return "滑块和按钮"
        case .axes: return "坐标系和网格"
        }
    }

    init(_ o: GeoObject) {
        switch o.kind {
        case .point: self = .points
        case .line: self = .lines
        case .circle, .polygon, .solid, .arc, .image, .iteration: self = .shapes
        case .function, .conic, .locus, .sequence: self = .curves
        case .text, .angle, .ink: self = .notes
        case .slider, .button: self = .controls
        case .axes, .grid: self = .axes
        }
    }
}

@MainActor
extension EditorModel {
    /// 画板上有的类别，和它现在显示没有
    var figureLayers: [(layer: FigureLayer, shown: Bool)] {
        var shown: [FigureLayer: Bool] = [:]
        for o in sketch.objects where !SmartSnap.isHelper(o) {
            let l = FigureLayer(o)
            shown[l] = shown[l] == true || !o.hidden
        }
        return FigureLayer.allCases.compactMap { l in shown[l].map { (l, $0) } }
    }

    /// 关：隐藏这一类；开：放出刚才一起关掉的那些（单独隐藏的辅助点不动），没有记录时放出这一类的全部
    func toggleLayer(_ layer: FigureLayer) {
        let all = sketch.objects.filter { FigureLayer($0) == layer && !SmartSnap.isHelper($0) }
        let visible = Set(all.filter { !$0.hidden }.map(\.id))
        if visible.isEmpty {
            var ids = Set(all.map(\.id))
            if let kept = layersOff[layer]?.intersection(ids), !kept.isEmpty { ids = kept }
            layersOff[layer] = nil
            edit(ids, action: "显示\(layer.title)") { $0.hidden = false }
        } else {
            layersOff[layer] = visible
            edit(visible, action: "隐藏\(layer.title)") { $0.hidden = true }
            if !showHidden { selection.subtract(visible) }
            status.message = "已隐藏\(layer.title)（\(visible.count) 个），再点一次显示"
        }
    }

    /// 全部图形都显示出来：按类别关掉的打开，单独隐藏的不动
    func showAllLayers() {
        let ids = layersOff.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        layersOff = [:]
        edit(ids.filter { sketch[$0]?.hidden == true }, action: "显示全部类别") { $0.hidden = false }
    }

    func layerMenu() -> MenuEntry {
        var items = figureLayers.map { l, on in MenuEntry.item(l.title, checked: on) { [weak self] in self?.toggleLayer(l) } }
        if !layersOff.isEmpty { items += [.separator, .item("全部显示") { [weak self] in self?.showAllLayers() }] }
        return .submenu("显示哪些图形", items)
    }
}
