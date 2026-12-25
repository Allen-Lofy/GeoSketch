import Combine
import Foundation
import GeoKernel

/// 题目栏和从 Word 导入试卷先收起来（2026-12-25），等想好 PPT 式的多页画板再说，见 docs/plan.md。
/// 改成 true 就全部回来；文件里已有的题目一直会保留
enum ProblemFeature { nonisolated(unsafe) static var on = false }

/// 画板旁边的题目栏：题目存在画板文件里，不在画布上，所以缩放、导出图形都和它无关。二维、三维画板共用
@MainActor
protocol ProblemHost: ObservableObject {
    var sketch: Sketch { get }
    /// 用户点开或收起过；nil 是有题目就显示
    var problemOpen: Bool? { get set }
    func setProblem(_ text: String?)
}

extension ProblemHost {
    var showsProblem: Bool { ProblemFeature.on && (problemOpen ?? (sketch.problem != nil)) }
    func toggleProblem() { problemOpen = !showsProblem }
    fileprivate static func cleaned(_ t: String?) -> String? { t.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 } }
}

extension EditorModel: ProblemHost {
    func setProblem(_ text: String?) {
        let t = Self.cleaned(text)
        guard t != sketch.problem else { return }
        perform("修改题目") { $0.problem = t }
    }

    /// 还什么都没画、没写题目的画板：导入的第一道题直接放在这里
    var isBlankBoard: Bool { sketch.objects.isEmpty && sketch.problem == nil && sketch.templateID == nil }

    /// 把一道题放进这张空画板
    func fillBoard(with s: Sketch) {
        perform("导入题目") { $0.problem = s.problem; $0.objects = s.objects }
        selection = []
        problemOpen = nil
    }
}

extension SpaceEditorModel: ProblemHost {
    func setProblem(_ text: String?) {
        let t = Self.cleaned(text), old = sketch.problem
        guard t != old else { return }
        document.sketch.problem = t
        undoManager?.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.setProblem(old) } }
        undoManager?.setActionName("修改题目")
    }
}

/// 一道题 → 一张画板：题目写进题目栏，图片放到画布上（GeoSketch 画的图还原成图形）
@MainActor
enum ProblemBoard {
    static func sketch(_ text: String, _ pictures: [Data]) -> (sketch: Sketch, unusable: Int) {
        var s = SketchDocument.fresh().sketch, unusable = 0, x = 0.0
        s.problem = text.allSatisfy(\.isWhitespace) ? nil : text
        let gap = 1.0
        for d in pictures {
            if let f = Clipboard.Fragment(png: d) {
                let part = Sketch(objects: f.objects)
                let b = SketchRenderer.fittingView(for: part, geometry: Solver.evaluate(part), size: CGSize(width: 400, height: 400))
                let wide = b.map { 400 / $0.scale } ?? 8
                let ids = s.insert(f.objects), delta = Vec2(x + wide / 2, 0) - (b?.center ?? .zero)
                for id in s.freeHandles(for: Set(ids)).intersection(ids) { if let q = s[id]?.definition { s[id]?.definition = q.translated(by: delta) } }
                x += wide + gap
            } else if let (png, size) = Clipboard.normalized(d) {
                // 一个数学单位是 50 点。题里的插图不大，太大的缩到 9×7 格
                let k = min(1 / 50.0, 9 / size.width, 7 / size.height), w = size.width * k
                _ = s.add(.image(ImageSpec(center: Vec2(x + w / 2, 0), width: w, height: size.height * k, data: png)))
                x += w + gap
            } else { unusable += 1 }
        }
        // 整体放到正中
        if x > 0 {
            let shift = Vec2(-(x - gap) / 2, 0)
            for id in s.freeHandles(for: Set(s.objects.map(\.id))) { if let q = s[id]?.definition { s[id]?.definition = q.translated(by: shift) } }
        }
        return (s, unusable)
    }
}
