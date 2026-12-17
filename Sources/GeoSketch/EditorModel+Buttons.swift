import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 操作按钮

    /// 当前处于激活态的按钮（动画播放中 / 移动已到位待复原 / 系列执行中）
    var activeButtons: Set<UUID> {
        var result = Set<UUID>()
        let playing = animating.union(heldAnimations)
        let runningSeries = Set(activeSeries.map(\.rootButtonID))
        for o in sketch.objects {
            guard case .button(let spec) = o.definition else { continue }
            switch spec.action {
            case .toggle:
                break
            case .animate(let targets):
                if targets.contains(where: playing.contains) { result.insert(o.id) }
            case .move(_, _, _, let returnToOrigin):
                if returnToOrigin, moveOrigins[o.id] != nil { result.insert(o.id) }
            case .series:
                if runningSeries.contains(o.id) { result.insert(o.id) }
            }
        }
        return result
    }

    /// 删除对象后清理失效的按钮运行时状态
    func pruneButtonRuntimeState() {
        activeMoves.removeAll { !sketch.contains($0.buttonID) || !sketch.contains($0.pointID) }
        moveOrigins = moveOrigins.filter { sketch.contains($0.key) }
        activeSeries.removeAll { !sketch.contains($0.rootButtonID) }
        if let p = pressedButton, !sketch.contains(p) { pressedButton = nil }
        updateTimer()
    }

    /// 修改按钮参数（属性栏用）
    func editButton(_ id: UUID, action: String = "修改按钮", coalesce: Bool = false, _ body: (inout ButtonSpec) -> Void) {
        edit([id], action: action, coalesce: coalesce) { obj in
            guard case .button(var spec) = obj.definition else { return }
            body(&spec)
            obj.definition = .button(spec)
        }
    }

    /// 从按钮的目标列表中移除指定目标
    func removeButtonTarget(_ buttonID: UUID, targetID: UUID) {
        editButton(buttonID, action: "移除按钮目标", coalesce: false) { spec in
            spec.removeTargets([targetID])
        }
    }

    /// 执行一次操作按钮点击
    func triggerButton(_ id: UUID) {
        guard let obj = sketch[id], case .button(let spec) = obj.definition else { return }
        guard spec.isEnabled(in: sketch) else {
            status.message = "这个按钮的目标已全部删除"
            return
        }
        switch spec.action {
        case .toggle(let targets):
            let existing = targets.filter { sketch.contains($0) }
            guard !existing.isEmpty else { return }
            let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
            perform(willShow ? "显示对象" : "隐藏对象") { s in
                for t in existing { s[t]?.hidden = !willShow }
            }
            objectWillChange.send()

        case .animate(let targets):
            let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
            guard !valid.isEmpty else { return }
            if !animating.isDisjoint(with: valid) || !heldAnimations.isDisjoint(with: valid) {
                stopButtonAnimations(valid)
            } else {
                startButtonAnimations(valid)
            }
            objectWillChange.send()

        case .move:
            // 如果这个按钮正在移动中，再点一次停止
            if let idx = activeMoves.firstIndex(where: { $0.buttonID == id }) {
                let m = activeMoves.remove(at: idx)
                if let base = m.undoBase { registerUndo(from: base, action: "移动") }
                updateTimer()
                objectWillChange.send()
                return
            }
            _ = startMoveButton(id, recordUndo: true)

        case .series(let buttons, let simultaneous):
            // 如果该系列正在运行中，再点一次停止
            if let idx = activeSeries.firstIndex(where: { $0.rootButtonID == id }) {
                stopSeries(at: idx)
                return
            }
            runSeriesButton(id, buttons: buttons, simultaneous: simultaneous)
        }
    }

    /// 按钮触发的动画开始：复用 Animator / AnimationSpec，但不进撤销栈
    private func startButtonAnimations(_ ids: Set<UUID>) {
        let valid = ids.filter { id in sketch[id].map(canAnimate) ?? false }
        guard !valid.isEmpty else { return }
        if timelineOrigin == nil { setTimelineStart() }
        for id in valid where !animating.contains(id) && animationStates[id] == nil {
            animationStates[id] = Animator.State()
        }
        animating.formUnion(valid)
        pausedAnimations.subtract(valid)
        updateTimer()
    }

    /// 按钮触发的动画停止：不进撤销栈
    private func stopButtonAnimations(_ ids: Set<UUID>) {
        animating.subtract(ids)
        heldAnimations.subtract(ids)
        pausedAnimations.subtract(ids)
        for id in ids { animationStates[id] = nil }
        updateTimer()
    }

    /// 启动单个移动按钮；返回是否进入异步移动过程（false 表示瞬间完成或无效）
    @discardableResult
    private func startMoveButton(_ id: UUID, recordUndo: Bool) -> (startedAsync: Bool, changedSync: Bool) {
        guard let obj = sketch[id], case .button(let spec) = obj.definition,
              case .move(let pID?, let tID?, let duration, let returnToOrigin) = spec.action,
              case .freePoint(let px, let py)? = sketch[pID]?.definition,
              let targetPos = geometry[tID]?.asPoint else {
            return (false, false)
        }
        let from = Vec2(px, py)
        let returning: Bool
        let to: Vec2
        if returnToOrigin, let origin = moveOrigins[id] {
            returning = true
            to = origin
        } else {
            returning = false
            to = targetPos
        }
        // 先取消同一点上残留的移动，避免互相覆盖
        activeMoves.removeAll { $0.pointID == pID }
        if duration <= 1e-6 {
            let base = document.sketch
            var s = base
            s[pID]?.definition = .freePoint(x: to.x, y: to.y)
            document.sketch = s
            moveOrigins[id] = returning ? nil : (returnToOrigin ? from : nil)
            if recordUndo { registerUndo(from: base, action: "移动") }
            objectWillChange.send()
            return (false, s != base)
        }
        let move = ActiveMove(buttonID: id, pointID: pID, from: from, to: to,
                              duration: duration, elapsed: 0, returning: returning,
                              returnToOrigin: returnToOrigin, undoBase: recordUndo ? document.sketch : nil)
        activeMoves.append(move)
        updateTimer()
        objectWillChange.send()
        return (true, false)
    }

    /// 把系列按钮展开成按顺序排列的叶子按钮列表（防止循环引用死循环）
    private func flattenSeries(_ rootID: UUID, buttons: [UUID], visited: inout Set<UUID>) -> [UUID] {
        var out: [UUID] = []
        visited.insert(rootID)
        for bid in buttons {
            guard !visited.contains(bid), let o = sketch[bid], case .button(let spec) = o.definition else { continue }
            if case .series(let sub, _) = spec.action {
                out += flattenSeries(bid, buttons: sub, visited: &visited)
            } else {
                out.append(bid)
            }
        }
        return out
    }

    private func runSeriesButton(_ id: UUID, buttons: [UUID], simultaneous: Bool) {
        var visited = Set<UUID>()
        let flat = flattenSeries(id, buttons: buttons, visited: &visited)
        guard !flat.isEmpty else { return }
        lastSeriesExecuted = []
        let base = document.sketch

        if simultaneous {
            var waitingMoves = Set<UUID>()
            var waitingAnims = Set<UUID>()
            var didUndoable = false
            var executed: [UUID] = []
            for bid in flat {
                guard let o = sketch[bid], case .button(let spec) = o.definition, spec.isEnabled(in: sketch) else { continue }
                executed.append(bid)
                switch spec.action {
                case .toggle(let targets):
                    let existing = targets.filter { sketch.contains($0) }
                    if !existing.isEmpty {
                        let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
                        var s = document.sketch
                        for t in existing { s[t]?.hidden = !willShow }
                        if s != document.sketch { document.sketch = s; didUndoable = true }
                    }
                case .animate(let targets):
                    let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
                    if !valid.isEmpty {
                        if !animating.isDisjoint(with: valid) {
                            stopButtonAnimations(valid)
                        } else {
                            startButtonAnimations(valid)
                            waitingAnims.formUnion(valid)
                        }
                    }
                case .move:
                    let r = startMoveButton(bid, recordUndo: false)
                    if r.startedAsync { waitingMoves.insert(bid); didUndoable = true }
                    else if r.changedSync { didUndoable = true }
                case .series:
                    break
                }
            }
            lastSeriesExecuted = executed
            if waitingMoves.isEmpty && waitingAnims.isEmpty {
                if didUndoable { registerUndo(from: base, action: "系列按钮") }
                objectWillChange.send()
            } else {
                activeSeries.append(ActiveSeries(rootButtonID: id, queue: [],
                                                 waitingMoveButtons: waitingMoves,
                                                 waitingAnimTargets: waitingAnims,
                                                 undoBase: didUndoable ? base : nil,
                                                 didUndoableChange: didUndoable,
                                                 executedOrder: executed))
                objectWillChange.send()
            }
            return
        }

        // 依次执行
        let series = ActiveSeries(rootButtonID: id, queue: flat, undoBase: base)
        activeSeries.append(series)
        pumpSeries()
        objectWillChange.send()
    }

    private func stopSeries(at index: Int) {
        let s = activeSeries.remove(at: index)
        if !s.waitingMoveButtons.isEmpty {
            activeMoves.removeAll { s.waitingMoveButtons.contains($0.buttonID) }
        }
        if !s.waitingAnimTargets.isEmpty {
            stopButtonAnimations(s.waitingAnimTargets)
        }
        if s.didUndoableChange, let base = s.undoBase {
            registerUndo(from: base, action: "系列按钮")
        }
        updateTimer()
        objectWillChange.send()
    }

    /// 推进所有正在运行的系列按钮（同步步骤立刻连跑，遇到异步移动/动画则等待其完成）
    func pumpSeries() {
        var i = 0
        while i < activeSeries.count {
            // 先检查等待中的移动和动画是否都已结束
            let runningMoveButtons = Set(activeMoves.map(\.buttonID))
            activeSeries[i].waitingMoveButtons.formIntersection(runningMoveButtons)
            activeSeries[i].waitingAnimTargets.formIntersection(animating)

            if !activeSeries[i].waitingMoveButtons.isEmpty || !activeSeries[i].waitingAnimTargets.isEmpty {
                i += 1
                continue
            }

            // 当前等待已完成，继续取出后续步骤执行
            var waiting = false
            while !activeSeries[i].queue.isEmpty {
                let bid = activeSeries[i].queue.removeFirst()
                guard let o = sketch[bid], case .button(let spec) = o.definition, spec.isEnabled(in: sketch) else { continue }
                activeSeries[i].executedOrder.append(bid)
                lastSeriesExecuted = activeSeries[i].executedOrder
                switch spec.action {
                case .toggle(let targets):
                    let existing = targets.filter { sketch.contains($0) }
                    if !existing.isEmpty {
                        let willShow = existing.allSatisfy { sketch[$0]?.hidden == true }
                        var s = document.sketch
                        for t in existing { s[t]?.hidden = !willShow }
                        if s != document.sketch {
                            document.sketch = s
                            activeSeries[i].didUndoableChange = true
                        }
                    }
                case .animate(let targets):
                    let valid = Set(targets.filter { tid in sketch[tid].map(canAnimate) ?? false })
                    if !valid.isEmpty {
                        if !animating.isDisjoint(with: valid) {
                            stopButtonAnimations(valid)
                        } else {
                            startButtonAnimations(valid)
                            activeSeries[i].waitingAnimTargets = valid
                            waiting = true
                        }
                    }
                case .move:
                    let r = startMoveButton(bid, recordUndo: false)
                    if r.startedAsync {
                        activeSeries[i].waitingMoveButtons = [bid]
                        activeSeries[i].didUndoableChange = true
                        waiting = true
                    } else if r.changedSync {
                        activeSeries[i].didUndoableChange = true
                    }
                case .series:
                    break
                }
                if waiting { break }
            }

            if !waiting && activeSeries[i].queue.isEmpty {
                let done = activeSeries.remove(at: i)
                lastSeriesExecuted = done.executedOrder
                if done.didUndoableChange, let base = done.undoBase {
                    registerUndo(from: base, action: "系列按钮")
                }
            } else {
                i += 1
            }
        }
    }

    /// 为所选对象在画布可见区域左上方创建操作按钮
    @discardableResult
    func addButton(action: ButtonAction, title: String = "") -> UUID {
        let pos = suggestedButtonPosition(for: selection, action: action, title: title)
        let spec = ButtonSpec(x: pos.x, y: pos.y, title: title, action: action)
        var newID = UUID()
        perform("添加按钮") { s in
            newID = s.add(.button(spec), label: LabelSpec(visible: false))
        }
        let selectKey = SmartKey.pcKeyboard ? "Ctrl" : "⌘"
        status.message = "已添加操作按钮：单击执行，拖动挪位置，\(selectKey) 单击或框选可选中编辑"
        return newID
    }

    /// 新按钮默认放在所选对象包围盒的左上方、画布可见处，尽量避免与已有按钮重叠
    func suggestedButtonPosition(for ids: Set<UUID>, action: ButtonAction, title: String) -> Vec2 {
        let vp = viewport
        let tempSpec = ButtonSpec(x: 0, y: 0, title: title, action: action)
        let tempObj = GeoObject(name: "", definition: .button(tempSpec), label: LabelSpec(visible: false))
        let estRect = SketchRenderer.buttonRect(tempObj, sketch: sketch, active: false, viewport: vp)
        let bw = estRect.width, bh = estRect.height
        let margin: CGFloat = 16

        // 计算所选对象的屏幕包围盒
        var sub = sketch
        for i in sub.objects.indices where !ids.contains(sub.objects[i].id) {
            sub.objects[i].hidden = true
        }
        let renderer = SketchRenderer(sketch: sub, geometry: geometry, viewport: vp, showHidden: false, showInk: showInk, showButtons: true)
        var sx: CGFloat = margin
        var sy: CGFloat = max(bh + margin, vp.size.height - margin)
        if let box = renderer.contentBounds() {
            sx = box.minX
            sy = box.maxY + bh + 14
        }
        // 夹紧在画布可见区域内（屏幕坐标 y 向上，sy 是按钮上边缘）
        let maxX = max(margin, vp.size.width - bw - margin)
        let minY = min(vp.size.height - margin, bh + margin)
        let maxY = max(minY, vp.size.height - margin)
        sx = min(max(sx, margin), maxX)
        sy = min(max(sy, minY), maxY)

        // 避开已有按钮的完全重叠
        let existingRects = sketch.objects.filter { $0.kind == .button && !$0.hidden }.map {
            SketchRenderer.buttonRect($0, sketch: sketch, active: activeButtons.contains($0.id), viewport: vp)
        }
        for _ in 0..<12 {
            let cand = CGRect(x: sx, y: sy - bh, width: bw, height: bh)
            guard existingRects.contains(where: { $0.intersects(cand) }) else { break }
            if sy - (bh + 8) >= minY {
                sy -= bh + 8
            } else if sx + bw + 8 <= maxX {
                sx += bw + 8
                sy = maxY
            } else {
                break
            }
        }
        return vp.toWorld(CGPoint(x: sx, y: sy))
    }

    /// 恰好选中两个点且第一个是自由点时，返回 (自由点, 目标点)
    var moveButtonPair: (from: GeoObject, to: GeoObject)? {
        let objs = orderedSelectedObjects
        guard objs.count == 2, objs[0].kind == .point, objs[1].kind == .point,
              case .freePoint = objs[0].definition else { return nil }
        return (objs[0], objs[1])
    }
}
