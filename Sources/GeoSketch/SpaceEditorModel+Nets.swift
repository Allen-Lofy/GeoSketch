import Foundation
import GeoKernel

/// 三视图、展开图：Mac 和网页共用
extension SpaceEditorModel {
    // MARK: 三视图

    /// 选中了立体就只画选中的，否则画全部
    var threeViewSolids: Set<UUID> {
        // 选中展开图时画它原来的立体
        Set(selectedObjects.compactMap { o in netParts(o.id)?.solid ?? (o.definition.kind == .solid && !o.definition.isAuxiliarySolid ? o.id : nil) })
    }
    func threeViews(only ids: Set<UUID>) -> SpaceThreeViews? {
        var ids = ids
        // 立体都展开了（藏起来了）：画展开图原来的立体
        if ids.isEmpty, SpaceThreeViews.make(scene, geometry) == nil { ids = Set(scene.objects.filter { !$0.hidden }.compactMap { netParts($0.id)?.solid }) }
        guard let v = SpaceThreeViews.make(scene, geometry, solids: ids) else { return nil }
        // 视图之间留得下一行图名
        return SpaceThreeViews.make(scene, geometry, solids: ids, gap: max(0.9, 0.25 * max(v.width, v.depth, v.height)))
    }

    /// 打开三视图窗口；没有立体时说明
    func showThreeViews() {
        guard threeViews(only: []) != nil else {
            status.message = "场景里还没有立体，先放一个立体图形"
            return
        }
        activeSheet = .threeViews
    }

    // MARK: 展开图

    private func netParts(_ id: UUID) -> (solid: UUID, pattern: Int, amount: String)? {
        if case .net(let s, let p, let a)? = object(id)?.definition { return (s, p, a) }
        return nil
    }
    var selectedNet: UUID? { selection.count == 1 ? selection.first.flatMap { netParts($0) == nil ? nil : $0 } : nil }

    func netPatterns(_ id: UUID) -> [SpaceNet.Pattern] {
        guard let n = netParts(id), case .solid(let m)? = geometry[n.solid] else { return [] }
        return SpaceNet.patterns(for: m)
    }
    func netPattern(_ id: UUID) -> Int { netParts(id)?.pattern ?? 0 }
    /// 展开程度 0…1；写的是滑块名字或算式时也给出现在的值
    func netAmount(_ id: UUID) -> Double {
        guard let n = netParts(id), let v = try? ExprParser.parse(n.amount).evaluate(evalContext), v.isFinite else { return 0 }
        return min(1, max(0, v))
    }

    /// 给一个立体作展开图：原来的立体隐藏，播放一遍展开的过程
    @discardableResult
    func makeNet(_ solid: UUID, playing: Bool = true) -> UUID? {
        guard case .solid(let m)? = geometry[solid] else { return nil }
        if let old = scene.objects.first(where: { netParts($0.id)?.solid == solid && !$0.hidden }) {
            selection = [old.id]
            status.message = "已经有展开图了，在右侧改剪法和展开程度"
            return old.id
        }
        guard let first = SpaceNet.patterns(for: m).first else {
            status.message = m.ball != nil ? "球面不能展开成平面图形" : "这个立体暂时不能展开"
            return nil
        }
        let def = SpaceDefinition.net(solid: solid, pattern: first.id, amount: playing ? "0" : "1")
        let o = SpaceObject(name: scene.nextName(for: def), definition: def)
        perform("展开图") { s in
            for i in s.objects.indices where s.objects[i].id == solid { s.objects[i].hidden = true }
            s.objects.append(o)
        }
        tool = .select
        selection = [o.id]
        status.message = "右侧可以换剪法、拖动展开程度；原来的立体已隐藏"
        if playing { playNet(o.id) }
        return o.id
    }

    func setNet(_ id: UUID, pattern: Int? = nil, amount: Double? = nil, action: String = "展开程度") {
        stopNet()
        edit([id], action: action) { o in
            guard case .net(let s, let p, let a) = o.definition else { return }
            o.definition = .net(solid: s, pattern: pattern ?? p, amount: amount.map(Self.number) ?? a)
        }
    }

    /// 合上 ⇄ 展开。过程不记撤销
    func playNet(_ id: UUID) {
        stopNet()
        guard netParts(id) != nil else { return }
        let from = netAmount(id), to = from > 0.5 ? 0.0 : 1.0, start = Date(), length = 1.8 * abs(to - from)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.netParts(id) != nil else { self?.stopNet(); return }
                let u = length > 0 ? min(1, Date().timeIntervalSince(start) / length) : 1
                let v = from + (to - from) * u * u * (3 - 2 * u)
                self.updateScene { s in
                    for i in s.objects.indices where s.objects[i].id == id {
                        if case .net(let solid, let p, _) = s.objects[i].definition { s.objects[i].definition = .net(solid: solid, pattern: p, amount: Self.number(u >= 1 ? to : v)) }
                    }
                }
                if u >= 1 { self.stopNet() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        netTimer = t
        objectWillChange.send()
    }
    func stopNet() {
        guard netTimer != nil else { return }
        netTimer?.invalidate()
        netTimer = nil
        objectWillChange.send()
    }

    func netShowsSolid(_ id: UUID) -> Bool { netParts(id).flatMap { object($0.solid) }?.hidden == false }
    func setNetShowsSolid(_ id: UUID, _ on: Bool) {
        if let s = netParts(id)?.solid { setHidden(s, !on) }
    }
    /// 删掉展开图时，把当初藏起来的立体重新显示出来
    func solidsBehindNets(_ ids: Set<UUID>) -> Set<UUID> {
        Set(ids.compactMap { netParts($0)?.solid }).subtracting(ids).filter { s in !scene.objects.contains { !ids.contains($0.id) && netParts($0.id)?.solid == s } }
    }

    func copyNet(_ id: UUID) {
        guard case .net(let n)? = geometry[id] else { return }
        SpaceFlatFigure.copy(SpaceFlatFigure.sketch(n), what: "平面展开图", from: self)
    }
}

extension SpaceDefinition {
    var isNet: Bool { if case .net = self { return true }; return false }
}
