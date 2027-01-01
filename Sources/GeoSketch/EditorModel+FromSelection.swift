import Foundation
import GeoKernel

extension EditorModel {
    /// 菜单或浮窗点工具时，试着用所选对象作图。立即作出或选中已有结果时返回 true。
    @discardableResult func use(_ t: Tool) -> Bool {
        let sameTool = tool == t
        tool = t == .freeTransform && sameTool ? .select : t
        switch t {
        case .midpoint, .divide, .intersection, .perpendicular, .parallel, .perpBisector,
             .angleBisector, .triangleCenters, .harmonic, .angleWithSize, .compass: break
        default: return false
        }

        let objs = orderedSelectedObjects
        guard !objs.isEmpty, objs.count == selection.count,
              objs.allSatisfy({ (!$0.hidden || showHidden) && isUsableAxisLine($0) }) else { return false }
        let points = objs.filter { $0.kind == .point }.map(\.id)
        let ids = objs.map(\.id)
        if let sheet = constructionSheet(t, objects: objs, points: points) {
            if sameTool { cancelSession() }
            if case .valuePrompt(.angle(let a, let v, _)) = sheet { requestAngle(vertex: v, side: a) }
            else { activeSheet = sheet }
            return false
        }

        let oldCount = sketch.objects.count
        var s = sketch
        var action = t.title
        let made: [UUID]
        switch t {
        case .midpoint, .perpBisector:
            var pairs: [(UUID, UUID)] = []
            if points.count == 2, objs.count == 2 { pairs.append((points[0], points[1])) }
            else {
                for o in objs {
                    guard let ends = selectedSegmentEnds(o) ?? endsOnSegment(o.id, in: &s) else { return false }
                    pairs.append(ends)
                }
            }
            made = pairs.map { a, b in
                s.reuseConstruction(pointPairDefinition(t, a, b), reversed: pointPairDefinition(t, b, a))
            }
        case .intersection:
            guard objs.count == 2, objs.allSatisfy({ [.line, .circle, .conic, .arc, .function].contains($0.kind) }) else { return false }
            made = intersectionsFromSelection(ids[0], ids[1], in: &s)
        case .parallel, .perpendicular:
            let lines = objs.filter { $0.kind == .line }
            guard points.count == 1, !lines.isEmpty, lines.count + 1 == objs.count else { return false }
            var results: [UUID] = []
            for line in lines {
                guard let def = pointLineDefinition(t, line: line.id, point: points[0], in: &s) else { return false }
                results.append(s.reuseConstruction(def))
            }
            made = results
        case .angleBisector:
            guard let id = bisectorFromSelection(objs, points: points, in: &s) else { return false }
            made = [id]
        case .harmonic:
            let lines = objs.allSatisfy { $0.kind == .line }
            guard ids.count == 3, lines || points.count == 3 else { return false }
            let (def, name) = harmonicConstruction(ids[0], ids[1], ids[2], lines: lines)
            let (reversed, _) = harmonicConstruction(ids[1], ids[0], ids[2], lines: lines)
            action = name
            made = [s.reuseConstruction(def, reversed: reversed)]
        case .compass:
            if points.count == 3, objs.count == 3 {
                made = [s.reuseCompass(center: points[2], points[0], points[1])]
            } else if points.count == 1, objs.count == 2, let segment = objs.first(where: { $0.kind == .line }),
                      let (a, b) = selectedSegmentEnds(segment) {
                made = [s.reuseCompass(center: points[0], a, b)]
            } else { return false }
        default: return false
        }

        guard !made.isEmpty else { return false }
        if sameTool { cancelSession() }
        perform(action) { $0 = s }
        selection = Set(made)
        finishedConstruction = true
        let message = s.objects.count == oldCount ? "已经有了\(action)" : "作出了\(action)"
        status.message = message + "。接着点画布还能继续作"
        if t == .harmonic, let id = made.first, let warning = harmonicWarning(id, lines: points.isEmpty) {
            status.message = message + "。" + warning
        }
        return true
    }

    private func selectedSegmentEnds(_ o: GeoObject) -> (UUID, UUID)? {
        if case .lineThrough(let a, let b, let k) = o.definition, k.isFinite { return (a, b) }
        return nil
    }

    /// 平移等变换得到的线段没有单独的端点，用两个随线段动的辅助点。
    private func endsOnSegment(_ id: UUID, in s: inout Sketch) -> (UUID, UUID)? {
        guard geometry[id]?.asLine?.kind.isFinite == true else { return nil }
        func end(_ t: Double) -> UUID {
            let def = Definition.pointOnLine(line: id, t: t)
            return s.objects.first { $0.definition == def }?.id ?? s.add(def, hidden: true)
        }
        return (end(0), end(1))
    }

    private func constructionSheet(_ t: Tool, objects: [GeoObject], points: [UUID]) -> ActiveSheet? {
        switch t {
        case .divide:
            if objects.count == 2, points.count == 2 { return .divide(.points(points[0], points[1])) }
            if objects.count == 1, let target = divideTarget(of: objects[0]) { return .divide(target) }
        case .triangleCenters:
            if objects.count == 3, points.count == 3 { return .triangleCenters(a: points[0], b: points[1], c: points[2]) }
            if objects.count == 1, case .polygon(let p) = objects[0].definition, p.count == 3 {
                return .triangleCenters(a: p[0], b: p[1], c: p[2])
            }
        case .angleWithSize:
            if objects.count == 2, points.count == 2 { return .valuePrompt(.angle(side: points[1], vertex: points[0])) }
        default: break
        }
        return nil
    }

    private func bisectorFromSelection(_ objs: [GeoObject], points: [UUID], in s: inout Sketch) -> UUID? {
        if objs.count == 3, points.count == 3 {
            return s.reuseConstruction(.angleBisector(a: points[0], vertex: points[1], c: points[2]))
        }
        guard objs.count == 2, objs.allSatisfy({ $0.kind == .line }) else { return nil }
        if let (a, b) = selectedSegmentEnds(objs[0]), let (c, d) = selectedSegmentEnds(objs[1]),
           let v = Set([a, b]).intersection([c, d]).first, Set([a, b]) != Set([c, d]) {
            return s.reuseConstruction(.angleBisector(a: a == v ? b : a, vertex: v, c: c == v ? d : c))
        }

        let a = objs[0].id, c = objs[1].id
        guard let hit = intersectionCandidates(a, c).compactMap({ $0 }).first,
              let (u, v) = lineAngleSides(a, c, at: hit) else { return nil }
        return Self.addLineAngle(a, c, u, v, bisect: true, in: &s, reuse: true)
    }

    private func intersectionsFromSelection(_ a: UUID, _ b: UUID, in s: inout Sketch) -> [UUID] {
        let hits = intersectionCandidates(a, b)
        guard hits.contains(where: { $0 != nil }) else { return [] }
        let existing = s.objects.filter { o in
            guard !o.hidden, case .intersection(let x, let y, _) = o.definition else { return false }
            return x == a && y == b || x == b && y == a
        }
        let reversed = existing.contains { o in
            if case .intersection(let x, _, _) = o.definition { return x == b }
            return false
        } ? intersectionCandidates(b, a) : []
        var made: [UUID] = []
        for (i, hit) in hits.enumerated() {
            guard let hit else { continue }
            let def = Definition.intersection(a: a, b: b, branch: i)
            // 交换曲线的次序后，同一个交点的分支编号可能变了。
            let old = existing.first { $0.definition == def } ?? existing.first { o in
                guard !made.contains(o.id), case .intersection(let x, _, let j) = o.definition, x == b,
                      reversed.indices.contains(j), let p = reversed[j] else { return false }
                return p.distance(to: hit) <= geoEpsilon
            }
            made.append(old?.id ?? s.add(def))
        }
        return made
    }
}

private extension Sketch {
    mutating func reuseConstruction(_ def: Definition, reversed: Definition? = nil) -> UUID {
        objects.first { !$0.hidden && ($0.definition == def || $0.definition == reversed) }?.id ?? add(def)
    }

    mutating func reuseCompass(center: UUID, _ a: UUID, _ b: UUID) -> UUID {
        reuseConstruction(.compassCircle(center: center, a: a, b: b), reversed: .compassCircle(center: center, a: b, b: a))
    }
}
