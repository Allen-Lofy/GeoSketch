import SwiftUI
import GeoKernel

/// 引导要指的地方：工具栏里的格子、按钮、面板里的工作区……各自报上位置
struct GuideAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { a, _ in a } }
}

extension View {
    func guideAnchor(_ id: String) -> some View {
        // transform 而不是直接设：里面的格子、按钮也各自报位置，不能盖掉
        transformAnchorPreference(key: GuideAnchors.self, value: .bounds) { $0[id] = $1 }
    }
}

@MainActor
final class Guide: ObservableObject {
    @Published private(set) var steps: [GuideStep] = []
    @Published private(set) var index = 0
    /// 演示走到第几拍
    @Published private(set) var beat = 0
    private var timer: Task<Void, Never>?
    var step: GuideStep? { steps.indices.contains(index) ? steps[index] : nil }
    /// 工作区那一步要开着面板
    var showsPanel: Bool { step?.id == .workspace }

    func start(asks: Bool = false) {
        steps = GuideStep.steps(asks: asks); index = 0
        play()
    }

    /// 问完了：接着走引导。换了工作区，后面几步按新的工具栏重新算
    func answer(_ yes: Bool) {
        if yes { GuideStep.adopt() }
        start()
    }

    func go(_ d: Int) {
        guard index + d < steps.count else { return end() }
        index = max(0, index + d)
        play()
    }

    func end() {
        timer?.cancel()
        steps = []; index = 0; beat = 0
        GuideStep.demo(0)
    }

    private func play() {
        timer?.cancel()
        beat = 0
        GuideStep.demo(0)
        guard let kind = step?.id else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {   // 不播动画，直接是结果
            beat = 9
            if kind == .workspace { GuideStep.demo(2) }
            return
        }
        timer = Task { [weak self] in
            for b in 1...4 {
                try? await Task.sleep(for: .milliseconds(b == 1 ? 750 : 950))
                guard !Task.isCancelled, let self else { return }
                self.beat = b
                if kind == .workspace { if b == 1 { GuideStep.demo(1) } else if b == 4 { GuideStep.demo(2) } }
            }
        }
    }
}

/// 盖在窗口上的引导：把要讲的地方照亮，小手示范一遍
struct GuideOverlay: View {
    @ObservedObject var guide: Guide
    let anchors: [String: Anchor<CGRect>]
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let step = guide.step {
            GeometryReader { geo in
                let size = geo.size
                let at: (String) -> CGRect? = { k in anchors[k].map { geo[$0] }.flatMap { $0.intersects(CGRect(origin: .zero, size: size)) ? $0 : nil } }
                let hole = spot(step, at, size), hand = pointer(step, at)
                ZStack(alignment: .topLeading) {
                    Shade(hole: hole).fill(Color(red: 0.06, green: 0.08, blue: 0.10).opacity(0.58), style: FillStyle(eoFill: true))
                        .contentShape(Rectangle()).onTapGesture {}
                    RoundedRectangle(cornerRadius: 11).strokeBorder(.white, lineWidth: 2).frame(width: hole.width, height: hole.height).offset(x: hole.minX, y: hole.minY)
                        .opacity(hole.isEmpty ? 0 : 1).allowsHitTesting(false)
                    extras(step, at, size)
                    card(step).frame(width: 340).offset(place(step, hole, size, export: exportX(at, size)))
                    if let hand {
                        Image(systemName: "cursorarrow").font(.system(size: 24)).foregroundStyle(.black).shadow(color: .white, radius: 1).shadow(color: .black.opacity(0.4), radius: 2, y: 2)
                            .scaleEffect(guide.beat == 1 ? 0.85 : 1).offset(x: hand.x, y: hand.y).allowsHitTesting(false)
                    }
                }
                .animation(still ? nil : .easeInOut(duration: 0.6), value: guide.index)
                .animation(still ? nil : .easeInOut(duration: 0.6), value: guide.beat)
            }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
    }

    private struct Shade: Shape {
        var hole: CGRect
        var animatableData: CGRect.AnimatableData { get { hole.animatableData } set { hole.animatableData = newValue } }
        func path(in r: CGRect) -> Path {
            // 往上多画一截：右侧栏一直伸到窗口顶上，也要变暗（顶栏在它上面，不受影响）
            var p = Path(CGRect(x: r.minX, y: r.minY - 200, width: r.width, height: r.height + 200))
            if !hole.isEmpty { p.addRoundedRect(in: hole, cornerSize: CGSize(width: 11, height: 11)) }
            return p
        }
    }

    /// 照亮哪里
    private func spot(_ s: GuideStep, _ at: (String) -> CGRect?, _ size: CGSize) -> CGRect {
        let none = CGRect(x: size.width / 2, y: size.height / 2, width: 0, height: 0)
        switch s.id {
        case .ask: return at("tools") ?? none
        case .tools, .tips: return (at("tool:" + s.tool) ?? at("tools"))?.insetBy(dx: -3, dy: -3) ?? none
        case .input: return at("input") ?? none
        case .snap: return (at("canvas") ?? none).insetBy(dx: 2, dy: 2)
        case .workspace: return at("tools").map { t in at("panel").map(t.union) ?? t } ?? none
        case .export: return none                   // 在窗口顶栏上，本来就没有变暗
        }
    }

    private func pointer(_ s: GuideStep, _ at: (String) -> CGRect?) -> CGPoint? {
        func tip(_ r: CGRect?) -> CGPoint? { r.map { CGPoint(x: $0.minX + $0.width * 0.6, y: $0.minY + $0.height * 0.6) } }
        switch s.id {
        case .tools, .tips: return tip(at("tool:" + s.tool))
        case .input: return tip(at("input"))
        case .workspace:
            if guide.beat < 2 { return tip(at("workspace")) }
            return guide.beat < 3 ? tip(at("demo")) : tip(at("tool:" + GuideStep.demoAfter.rawValue)).map { CGPoint(x: $0.x, y: $0.y + 22) }
        default: return nil
        }
    }

    private func place(_ s: GuideStep, _ hole: CGRect, _ size: CGSize, export: CGFloat) -> CGSize {
        let w = 340.0, h = 190.0
        if s.id == .export { return CGSize(width: max(12, min(size.width - w - 12, export - w + 60)), height: 38) }
        if s.id == .snap { return CGSize(width: hole.midX - w / 2, height: max(12, hole.maxY - h - 40)) }
        let extra = guide.beat > 0 && s.id == .tips ? 268.0 : guide.beat > 0 && s.id == .input ? 236 : guide.beat > 0 && s.id == .tools && SettingsStore.shared.value.toolbarFolds ? 176 : 0
        let x = min(hole.maxX + 18 + extra, size.width - w - 12)
        return CGSize(width: x, height: max(16, min(size.height - h - 24, s.id == .workspace || s.id == .ask ? 40 : hole.minY)))
    }

    /// 顶栏上“导出”按钮的横向位置：按钮在系统的工具栏里量不到，从画布右边往回数
    private func exportX(_ at: (String) -> CGRect?, _ size: CGSize) -> CGFloat {
        let s = SettingsStore.shared.value
        return (at("canvas")?.maxX ?? size.width) - (s.toolbarInspector ? 112 : 72) - (s.toolbarHelp ? 40 : 0)
    }

    @ViewBuilder
    private func extras(_ s: GuideStep, _ at: (String) -> CGRect?, _ size: CGSize) -> some View {
        switch s.id {
        case .tools:
            if guide.beat > 0, SettingsStore.shared.value.toolbarFolds, let r = at("tool:" + s.tool),
               let g = workspaces.shown.layout.flatMap(\.groups).first(where: { $0.contains(s.tool) }), g.count > 1 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(g.compactMap(Tool.init(rawValue:))) { t in
                        HStack(spacing: 7) { ToolIcon(tool: t).frame(width: 20, height: 20); Text(t.shortName) }
                            .padding(.horizontal, 8).frame(width: 150, height: 30, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(t.rawValue == s.tool ? 0.18 : 0)))
                    }
                }
                .padding(6).background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
                .offset(x: r.maxX + 10, y: r.minY).transition(.opacity).allowsHitTesting(false)
            }
        case .input:
            if guide.beat > 0, let r = at("input") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(GuideStep.inputDemo.enumerated()), id: \.offset) { i, d in
                        HStack(spacing: 12) {
                            Circle().fill(Color(red: Double(d.color >> 16) / 255, green: Double(d.color >> 8 & 255) / 255, blue: Double(d.color & 255) / 255)).frame(width: 13, height: 13)
                            MathText("$" + d.tex + "$")
                        }
                        .padding(.horizontal, 14).frame(width: 220, height: 46, alignment: .leading).opacity(guide.beat > i ? 1 : 0)
                        if i < 2 { Divider() }
                    }
                }
                .frame(width: 220).background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
                .offset(x: r.maxX + 14, y: r.minY).transition(.opacity).allowsHitTesting(false)
            }
        case .tips:
            if guide.beat > 0, let r = at("tool:" + s.tool), let t = Tool(rawValue: s.tool) {
                ToolHintCard(info: ToolCard(t, shortcuts: .shared)).offset(x: r.maxX + 12, y: max(8, min(r.minY, size.height - 200))).transition(.opacity).allowsHitTesting(false)
            }
        case .snap:
            if let c = at("canvas") {
                SnapDemo(beat: guide.beat).frame(width: 420, height: 220).background(RoundedRectangle(cornerRadius: 12).fill(.white))
                    .offset(x: c.midX - 210, y: max(12, c.minY + (c.height - 190 - 40 - 220) / 2)).allowsHitTesting(false)
            }
        case .workspace:
            if guide.beat == 3, let to = at("tool:" + GuideStep.demoAfter.rawValue) {
                ToolIcon(tool: GuideStep.demoTool).frame(width: 24, height: 24).foregroundStyle(Color.accentColor)
                    .offset(x: to.minX, y: to.maxY - 8).transition(.move(edge: .trailing).combined(with: .opacity)).allowsHitTesting(false)
            }
        case .export:
            Image(systemName: "arrow.up").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                .offset(x: exportX(at, size) - 11, y: 8).allowsHitTesting(false)
        default: EmptyView()
        }
    }

    private func card(_ s: GuideStep) -> some View {
        let asks = s.id == .ask, last = guide.index == guide.steps.count - 1
        return VStack(alignment: .leading, spacing: 8) {
            Text(s.title).font(.system(size: 16, weight: .semibold))
            Text(s.body).font(.system(size: 13)).lineSpacing(3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if asks {
                    Spacer()
                    Button("保持原来的") { guide.answer(false) }
                    Button("换成标准模式") { guide.answer(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    HStack(spacing: 5) {
                        ForEach(guide.steps.indices, id: \.self) { i in
                            Capsule().fill(i == guide.index ? Color.accentColor : .secondary.opacity(0.3)).frame(width: i == guide.index ? 16 : 5, height: 5)
                        }
                    }
                    .accessibilityLabel("第 \(guide.index + 1) 步，共 \(guide.steps.count) 步")
                    Spacer()
                    if !last { Button("跳过") { guide.end() }.buttonStyle(.borderless).keyboardShortcut(.cancelAction) }
                    if guide.index > 0 { Button("上一步") { guide.go(-1) } }
                    Button(last ? "开始画图" : "下一步") { guide.go(1) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 6)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
    }
}

/// 吸附的小示范：点滑到格点上；按住键，线的一头吸到中点
private struct SnapDemo: View {
    let beat: Int

    var body: some View {
        let near = CGPoint(x: 118, y: 92), grid = CGPoint(x: 100, y: 80), mid = CGPoint(x: 300, y: 100), loose = CGPoint(x: 318, y: 122), from = CGPoint(x: 220, y: 180)
        let p = beat >= 1 ? grid : near, q = beat >= 3 ? mid : loose
        ZStack(alignment: .topLeading) {
            Path { g in
                for x in stride(from: 20.0, to: 420, by: 40) { g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x, y: 220)) }
                for y in stride(from: 0.0, to: 220, by: 40) { g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: 420, y: y)) }
            }
            .stroke(Color.black.opacity(0.09))
            Path { g in g.move(to: CGPoint(x: 240, y: 60)); g.addLine(to: CGPoint(x: 360, y: 140)) }.stroke(.black, lineWidth: 2)
            if beat >= 2 { Segment(a: from, b: q).stroke(Color.blue, lineWidth: 2) }
            dot(CGPoint(x: 240, y: 60)); dot(CGPoint(x: 360, y: 140)); dot(p)
            if beat >= 1 { Circle().stroke(.blue, lineWidth: 1.5).frame(width: 20, height: 20).position(grid) }
            if beat >= 2 { dot(from); dot(q) }
            if beat >= 3 {
                Circle().stroke(.blue, lineWidth: 1.5).frame(width: 20, height: 20).position(mid)
                Text("中点").font(.system(size: 13)).foregroundStyle(.blue).position(x: 328, y: 88)
            }
            if beat >= 2 {
                Text("按住 " + SettingsStore.shared.value.relationKey.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(.black.opacity(0.75))).position(x: 340, y: 196)
            }
            Text(beat >= 1 ? "吸到格点" : "").font(.system(size: 13)).foregroundStyle(.blue).position(x: 100, y: 106)
        }
        .environment(\.colorScheme, .light).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func dot(_ p: CGPoint) -> some View { Circle().fill(Color.blue).overlay(Circle().stroke(.black, lineWidth: 1)).frame(width: 9, height: 9).position(p) }

    private struct Segment: Shape {
        var a, b: CGPoint
        var animatableData: CGPoint.AnimatableData { get { b.animatableData } set { b.animatableData = newValue } }
        func path(in _: CGRect) -> Path { var p = Path(); p.move(to: a); p.addLine(to: b); return p }
    }
}
