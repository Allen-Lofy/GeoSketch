import Foundation

/// AI 用脚本画的图：标签要自动避开线和别的标签，和在画布上新建的对象一样。
/// 三维对象默认就避让，只有平面的要管。脚本里不写 autoLabel 表示“位置固定”（导出再读回来不变），所以由调用的地方（MCP、AI 助手）打开，不改脚本本身的含义
extension ConstructionScript {
    /// 自己定了标签位置的对象：写了 autoLabel、labelDx 或 labelDy
    static func placedLabels(_ script: String) -> Set<String> {
        Set(((try? statements(script)) ?? []).compactMap { st in
            st.attrs.contains { ["autoLabel", "labelDx", "labelDy"].contains($0.key ?? $0.text) } ? st.name : nil
        })
    }
}

extension Sketch {
    /// 新画的、刚让它显示的标签改成自动避让。old：改之前的对象（按编号或名字对应），原来就显示着的沿用原来的开关
    public mutating func placeLabels(script: String, old: [GeoObject] = []) {
        let fixed = ConstructionScript.placedLabels(script)
        for i in objects.indices {
            let o = objects[i]
            switch o.kind {
            case .text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration: continue
            default: break
            }
            guard !fixed.contains(o.name) else { continue }
            let before = old.first { $0.id == o.id } ?? old.first { $0.name == o.name }
            guard o.label.visible, o.label.offset == ConstructionScript.defaultLabel(for: o.definition).offset else { continue }
            if let l = before?.label, l.visible { objects[i].label.auto = l.auto } else { objects[i].label.auto = true }
        }
    }
}
