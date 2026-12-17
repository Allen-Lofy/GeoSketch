import Foundation

/// 操作按钮的动作
public enum ButtonAction: Codable, Equatable, Sendable {
    /// 显示 / 隐藏一组对象
    case toggle(targets: [UUID])
    /// 播放 / 停止一组可动对象（点、滑块）的动画
    case animate(targets: [UUID])
    /// 将自由点平滑移动到目标点；目标被删除后对应字段置为 nil
    case move(point: UUID?, target: UUID?, duration: Double = 1.0, returnToOrigin: Bool = true)
    /// 依次或同时执行其他按钮
    case series(buttons: [UUID], simultaneous: Bool = false)

    /// 动作类型简名（属性栏与描述用）
    public var kindTitle: String {
        switch self {
        case .toggle: return "显示 / 隐藏"
        case .animate: return "动画"
        case .move: return "移动"
        case .series: return "系列"
        }
    }

    /// 动作说明文字
    public var summary: String {
        switch self {
        case .toggle: return "点击切换目标对象的显示与隐藏"
        case .animate: return "点击开始或停止目标对象的动画"
        case .move: return "点击将自由点平滑移动到目标点"
        case .series(_, let sim): return sim ? "点击同时执行下列按钮" : "点击按顺序依次执行下列按钮"
        }
    }

    /// 引用的所有对象 ID
    public var dependencies: [UUID] {
        switch self {
        case .toggle(let targets), .animate(let targets):
            return targets
        case .move(let point, let target, _, _):
            return [point, target].compactMap { $0 }
        case .series(let buttons, _):
            return buttons
        }
    }

    /// 替换引用的 ID（插入模板 / 粘贴时用）
    public func remapped(_ m: [UUID: UUID]) -> ButtonAction {
        func r(_ id: UUID) -> UUID { m[id] ?? id }
        switch self {
        case .toggle(let targets):
            return .toggle(targets: targets.map(r))
        case .animate(let targets):
            return .animate(targets: targets.map(r))
        case .move(let p, let t, let d, let ret):
            return .move(point: p.map(r), target: t.map(r), duration: d, returnToOrigin: ret)
        case .series(let buttons, let sim):
            return .series(buttons: buttons.map(r), simultaneous: sim)
        }
    }

    /// 移除被删除的目标（不连带删除按钮本身）
    public mutating func removeTargets(_ gone: Set<UUID>) {
        switch self {
        case .toggle(var targets):
            targets.removeAll { gone.contains($0) }
            self = .toggle(targets: targets)
        case .animate(var targets):
            targets.removeAll { gone.contains($0) }
            self = .animate(targets: targets)
        case .move(let p, let t, let d, let ret):
            let np = p.flatMap { gone.contains($0) ? nil : $0 }
            let nt = t.flatMap { gone.contains($0) ? nil : $0 }
            self = .move(point: np, target: nt, duration: d, returnToOrigin: ret)
        case .series(var buttons, let sim):
            buttons.removeAll { gone.contains($0) }
            self = .series(buttons: buttons, simultaneous: sim)
        }
    }
}

/// 画布上的操作按钮（x、y 为按钮左上角的世界坐标）
public struct ButtonSpec: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    /// 标题（为空时自动使用默认标题）
    public var title: String
    /// 另一状态的可选自定义标题（隐藏态 / 停止态 / 复原态；为空时自动生成）
    public var altTitle: String
    public var action: ButtonAction

    public init(x: Double = 0, y: Double = 0, title: String = "", altTitle: String = "", action: ButtonAction) {
        self.x = x
        self.y = y
        self.title = title
        self.altTitle = altTitle
        self.action = action
    }

    private enum CodingKeys: String, CodingKey { case x, y, title, altTitle, action }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        altTitle = try c.decodeIfPresent(String.self, forKey: .altTitle) ?? ""
        action = try c.decode(ButtonAction.self, forKey: .action)
    }

    public var dependencies: [UUID] { action.dependencies }

    public func remapped(_ m: [UUID: UUID]) -> ButtonSpec {
        ButtonSpec(x: x, y: y, title: title, altTitle: altTitle, action: action.remapped(m))
    }

    public mutating func removeTargets(_ gone: Set<UUID>) {
        action.removeTargets(gone)
    }

    /// 按钮是否仍有可执行的目标（目标全没了则置灰）
    public func isEnabled(in sketch: Sketch) -> Bool {
        switch action {
        case .toggle(let targets):
            return targets.contains { sketch.contains($0) }
        case .animate(let targets):
            return targets.contains { id in
                guard let o = sketch[id] else { return false }
                return Animator.parameter(o.definition) != nil
            }
        case .move(let p, let t, _, _):
            guard let p, let t, let po = sketch[p], sketch.contains(t) else { return false }
            if case .freePoint = po.definition { return true }
            return false
        case .series(let buttons, _):
            return buttons.contains { sketch[$0]?.kind == .button }
        }
    }

    /// 按钮上当前应该显示的文字
    /// - Parameter active: 动画播放中 / 移动已到位可复原 / 系列执行中
    public func displayTitle(in sketch: Sketch, active: Bool = false) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let alt = altTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action {
        case .toggle(let targets):
            let existing = targets.compactMap { sketch[$0] }
            guard !existing.isEmpty else { return t.isEmpty ? "显示 / 隐藏" : t }
            // 目标全隐藏时下一步是“显示”，否则是“隐藏”
            let willShow = existing.allSatisfy(\.hidden)
            if !t.isEmpty && !alt.isEmpty {
                return willShow ? t : alt
            }
            if !t.isEmpty {
                let core: String
                if t.hasPrefix("显示") && t.count > 2 {
                    core = String(t.dropFirst(2))
                } else if t.hasPrefix("隐藏") && t.count > 2 {
                    core = String(t.dropFirst(2))
                } else {
                    core = t
                }
                return (willShow ? "显示" : "隐藏") + core
            }
            if existing.count == 1 {
                return (willShow ? "显示 " : "隐藏 ") + existing[0].name
            }
            return willShow ? "显示对象" : "隐藏对象"

        case .animate(let targets):
            if !t.isEmpty && !alt.isEmpty {
                return active ? alt : t
            }
            if !t.isEmpty {
                if t.hasPrefix("开始") {
                    return (active ? "停止" : "开始") + t.dropFirst(2)
                }
                if t.hasPrefix("停止") {
                    return (active ? "停止" : "开始") + t.dropFirst(2)
                }
                if t.hasPrefix("播放") {
                    return active ? ("停止" + t.dropFirst(2)) : t
                }
                if active {
                    return t.count <= 1 ? "停止" : "停止" + t
                }
                return t
            }
            let existing = targets.compactMap { sketch[$0] }
            if existing.count == 1 {
                return (active ? "停止 " : "开始 ") + existing[0].name
            }
            return active ? "停止" : "开始"

        case .move(let p, let target, _, let returnToOrigin):
            let canReturn = active && returnToOrigin
            if !t.isEmpty && !alt.isEmpty {
                return canReturn ? alt : t
            }
            if !t.isEmpty {
                return canReturn ? "复原" + t : t
            }
            if let p, let target, let pn = sketch[p]?.name, let tn = sketch[target]?.name {
                return canReturn ? "\(pn) 回到原位" : "移动 \(pn) 到 \(tn)"
            }
            return "移动"

        case .series:
            if !t.isEmpty && !alt.isEmpty {
                return active ? alt : t
            }
            if !t.isEmpty {
                return active ? ("停止" + t) : t
            }
            return active ? "停止演示" : "系列演示"
        }
    }
}

/// 按钮的求解几何（左上角的世界坐标）
public struct ButtonGeom: Equatable, Sendable {
    public var position: Vec2
    public init(position: Vec2) { self.position = position }
}
