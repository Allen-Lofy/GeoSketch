import Foundation

/// AI 用脚本画的图：标签要自动避开线和别的标签，和在画布上新建的对象一样。
/// 三维对象默认就避让，只有平面的要管。脚本里不写 autoLabel 表示“位置固定”（导出再读回来不变），所以由调用的地方（MCP、AI 助手）打开，不改脚本本身的含义
extension Sketch {
    /// 全部字母重新自动避让；返回改了几个
    public mutating func relabel() -> Int {
        var n = 0
        for i in objects.indices where !objects[i].label.auto && (objects[i].kind == .point || objects[i].label.visible) {
            switch objects[i].kind {
            case .text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration: continue
            default: objects[i].label.auto = true; if objects[i].label.visible { n += 1 }
            }
        }
        return n
    }

    /// 新画的标签改成自动避让；AI 写的 labelDx、labelDy 是凭空估的，常常压在线上，除非写明 autoLabel=false。
    /// 没显示标签的点也打开，以后勾上“显示标注”就会避让。old：改之前的对象（按编号或名字对应），原来就显示着的沿用原来的开关，要挪位置的照写的挪
    public mutating func placeLabels(script: String, old: [GeoObject] = []) {
        var written: [String: Set<String>] = [:]
        for st in (try? ConstructionScript.statements(script)) ?? [] { written[st.name ?? "", default: []].formUnion(st.attrs.map { $0.key ?? $0.text }) }
        for i in objects.indices {
            let o = objects[i], keys = written[o.name] ?? []
            switch o.kind {
            case .text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration: continue
            default: break
            }
            guard !keys.contains("autoLabel"), o.label.visible || o.kind == .point else { continue }
            let moved = keys.contains("labelDx") || keys.contains("labelDy")
            if let l = (old.first { $0.id == o.id } ?? old.first { $0.name == o.name })?.label, l.visible {
                objects[i].label.auto = l.auto && !(moved && o.label.offset != l.offset)
            } else if moved || o.label.offset == ConstructionScript.defaultLabel(for: o.definition).offset {
                objects[i].label.auto = true
                objects[i].label.offset = ConstructionScript.defaultLabel(for: o.definition).offset
            }
        }
    }
}
