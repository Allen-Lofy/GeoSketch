import SwiftUI
import UIKit
import GeoKernel

// 浮在画布上的界面：常用栏、全部工具、拇指键、步骤条、操作条

/// 浮动面板统一的底：不透明的底色加一条细边，压在图上也看得清
struct FloatingPanel: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 5))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
    }
}
extension View { func floating(_ r: CGFloat) -> some View { modifier(FloatingPanel(radius: r)) } }

extension Tool {
    /// 图标下面的短名字：iPad 没有悬停提示，名字要一直看得见
    var shortTitle: String {
        switch self {
        case .select: return "选择"
        case .fixedSegment: return "定长线段"
        case .vectorAt: return "相等向量"
        case .circle: return "圆"
        case .circleRadius: return "定半径圆"
        case .circle3: return "三点圆"
        case .arc: return "圆弧"
        case .divide: return "等分点"
        case .perpBisector: return "中垂线"
        case .triangleCenters: return "三角形心"
        case .harmonic: return "调和点"
        case .ellipse: return "椭圆"
        case .hyperbola: return "双曲线"
        case .parabola: return "抛物线"
        case .function: return "函数"
        case .functionPoints: return "零点极值"
        case .region: return "定积分"
        case .fill: return "填充"
        case .trim: return "修剪"
        case .freeTransform: return "自由变换"
        case .matrix: return "矩阵"
        case .slider: return "滑块"
        case .text: return "文字"
        case .ink: return "手写"
        default: return title
        }
    }
}

/// 图标 + 名字的工具按钮
struct ToolFace: View {
    let tool: Tool
    var on = false
    var group = false
    var height: CGFloat = 54
    var width: CGFloat = 62
    /// 常用栏里只放图标；弹出的同组工具、全部工具里带名字
    var titled = true
    /// 曲线面板开着（它不是工具，描边表示）
    var open = false

    var body: some View {
        VStack(spacing: 3) {
            ToolIcon(tool: tool).frame(width: titled ? 24 : height * 0.52, height: titled ? 24 : height * 0.52)
            if titled { Text(tool.shortTitle).font(.system(size: 11)).lineLimit(1).fixedSize() }
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: titled ? 11 : 9, style: .continuous).fill(on ? Color.accentColor : .clear))
        .overlay { if open { RoundedRectangle(cornerRadius: titled ? 11 : 9, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        .foregroundStyle(on ? Color.white : open ? Color.accentColor : Color.primary)
        .overlay(alignment: .bottomTrailing) {
            // 右下角小三角：这一格还有同组的工具
            if group {
                Path { p in p.move(to: CGPoint(x: 6, y: 0)); p.addLine(to: CGPoint(x: 6, y: 6)); p.addLine(to: CGPoint(x: 0, y: 6)); p.closeSubpath() }
                    .fill(on ? Color.white.opacity(0.9) : Color.secondary).frame(width: 6, height: 6).padding(titled ? 5 : 3)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 常用栏：工作区里的每一组占一格。单击用；双击、长按弹出同组的工具，选了哪个这一格就换成哪个
struct PadRail: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var state: PadState
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @ObservedObject private var plugins = PluginStore.shared
    @State private var shown: [String: Tool] = [:]
    @State private var lastTap: (key: String, at: TimeInterval) = ("", 0)
    let height: CGFloat
    /// iPad mini 这类小屏：格子再小一点
    var compact = false

    struct Slot: Identifiable {
        let tools: [Tool], firstOfSection: Bool
        var id: String { tools[0].rawValue }
    }
    private var slots: [Slot] {
        workspaces.current.layout.flatMap { sec -> [Slot] in
            let gs = sec.groups.map { $0.compactMap(Tool.init(rawValue:)) }.filter { !$0.isEmpty }
            return gs.enumerated().map { Slot(tools: $1, firstOfSection: $0 == 0) }
        }
    }
    private func face(_ s: Slot) -> Tool {
        s.tools.contains(editor.tool) ? editor.tool : shown[s.id].flatMap { s.tools.contains($0) ? $0 : nil } ?? s.tools[0]
    }
    private func use(_ t: Tool, in s: Slot) {
        shown[s.id] = t
        pick(t)
    }
    private func pick(_ t: Tool) {
        editor.tool = t
        state.flyout = nil
        state.showAll = false
    }

    var body: some View {
        let slots = slots, n = CGFloat(slots.count + 1), dividers = CGFloat(slots.filter(\.firstOfSection).count)
        // 放不下时先压矮一点，再不行才滚动
        let big: CGFloat = compact ? 42 : 48, small: CGFloat = compact ? 36 : 40
        let cell = min(big, max(small, (height - 14 - dividers * 5) / n - 2))
        let fits = n * (cell + 2) + dividers * 5 + 12 <= height
        HStack(alignment: .center, spacing: 10) {
            ScrollViewReader { _ in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(Array(slots.enumerated()), id: \.element.id) { i, s in
                            if i > 0, s.firstOfSection { Divider().frame(width: cell - 12).padding(.vertical, 2) }
                            slot(s, cell)
                        }
                        Divider().frame(width: cell - 12).padding(.vertical, 2)
                        Button { state.flyout = nil; state.showAll.toggle() } label: {
                            Image(systemName: "square.grid.3x3.fill").font(.system(size: cell * 0.36))
                                .frame(width: cell, height: cell)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(state.showAll ? Color.accentColor.opacity(0.16) : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("全部工具")
                    }
                    .padding(5)
                }
                .scrollDisabled(fits)
                .frame(width: cell + 10, height: min(height, n * (cell + 2) + dividers * 5 + 12))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .floating(14)
            }
            if state.showAll { AllToolsPanel(editor: editor, height: height, compact: compact, pick: pick) }
            else if let k = state.flyout, let i = slots.firstIndex(where: { $0.id == k }) {
                // 挨着点的那一格，上下不出工具栏的范围
                let s = slots[i], rows = CGFloat((s.tools.count + 3) / 4), h = rows * (compact ? 50 : 56) + 12, total = min(height, n * (cell + 2) + dividers * 5 + 12)
                let y = 5 + CGFloat(i) * (cell + 2) + CGFloat(slots[0...i].filter(\.firstOfSection).count - 1) * 5 + cell / 2
                flyout(s).offset(y: min(max(y, h / 2), total - h / 2) - total / 2)
            }
        }
    }

    private func slot(_ s: Slot, _ cell: CGFloat) -> some View {
        let t = face(s)
        return ToolFace(tool: t, on: editor.tool == t, group: s.tools.count > 1, height: cell, width: cell, titled: false, open: t == .function && editor.isOn(t))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t.title)
            .accessibilityAddTraits(editor.isOn(t) ? [.isButton, .isSelected] : .isButton)
            // 长按要排在单击前面：反过来的话，要等单击判定失败（约 0.75 秒）才轮到长按
            .gesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in
                guard s.tools.count > 1 else { use(t, in: s); return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                state.showAll = false
                state.flyout = s.id
            }.exclusively(before: TapGesture().onEnded {
                let now = ProcessInfo.processInfo.systemUptime
                // 第一下立刻选中，不等第二下
                if s.tools.count > 1, lastTap.key == s.id, now - lastTap.at < 0.4 { state.showAll = false; state.flyout = s.id; lastTap = ("", 0); return }
                lastTap = (s.id, now)
                if state.flyout == s.id { state.flyout = nil } else { use(t, in: s) }
            }))
    }

    private func flyout(_ s: Slot) -> some View {
        let cols = min(4, s.tools.count)
        let w: CGFloat = compact ? 58 : 64
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: 2), count: cols), spacing: 2) {
            ForEach(s.tools) { t in
                Button { use(t, in: s) } label: { ToolFace(tool: t, on: editor.tool == t, height: compact ? 48 : 54, width: w - 2, open: t == .function && editor.isOn(t)) }.buttonStyle(.plain)
            }
        }
        .padding(6)
        .fixedSize()
        .floating(16)
        .transition(.scale(scale: 0.92, anchor: .leading).combined(with: .opacity))
    }
}

/// 全部工具，按类别排
struct AllToolsPanel: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @ObservedObject private var plugins = PluginStore.shared
    @State private var editing = false
    let height: CGFloat
    var compact = false
    let pick: (Tool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editing ? "点一下加进或移出常用栏" : "全部工具").font(.headline)
                Spacer()
                if !editing {
                    Menu {
                        Picker("工作区", selection: $workspaces.currentID) { ForEach(workspaces.all) { Text($0.name).tag($0.id) } }
                    } label: { Text(workspaces.current.name).lineLimit(1) }
                }
                Button(editing ? "好了" : "调整") { editing.toggle() }.padding(.leading, 14)
            }
            .frame(height: 46).padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    let groups = Tool.groups.enumerated().map { (Tool.groupTitles[$0], $1) } + PluginRegistry.groups.map { ($0.title, $0.tools) }
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                        let tools = g.1
                        Text(g.0).font(.footnote).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 5)
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(compact ? 58 : 64), spacing: 2), count: 7), alignment: .leading, spacing: 1) {
                            ForEach(tools.filter { $0 != .select }) { t in
                                Button { editing ? toggle(t) : pick(t) } label: {
                                    ToolFace(tool: t, on: !editing && editor.tool == t, height: compact ? 48 : 52, width: compact ? 56 : 62, open: !editing && t == .function && editor.isOn(t))
                                        .overlay(alignment: .topTrailing) {
                                            if editing {
                                                let on = workspaces.current.contains(t)
                                                Image(systemName: on ? "minus.circle.fill" : "plus.circle.fill")
                                                    .symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.accentColor : Color.gray)
                                                    .font(.system(size: 17)).padding(2)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: compact ? 442 : 484, height: min(height, 660))
        .floating(18)
        .transition(.scale(scale: 0.96, anchor: .leading).combined(with: .opacity))
    }

    private func toggle(_ t: Tool) {
        let id = workspaces.currentID
        workspaces.change { st in
            st.update(id) { w in
                if let i = w.tools.firstIndex(of: t.rawValue) { w.tools.remove(at: i) } else { w.tools.append(t.rawValue) }
            }
        }
    }
}

/// 拇指键：代替键盘上按住的键。选择时是多选、框选；作图时是暂停吸附
struct ThumbKey: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var state: PadState
    var compact = false
    @State private var lastDown: TimeInterval = 0

    var body: some View {
        let select = editor.tool == .select, on = state.thumb
        VStack(spacing: 2) {
            Text(select ? "多选" : "不吸附").font(.system(size: compact ? 13 : 14, weight: .semibold))
            Text(state.thumbLocked ? "已锁定" : on ? (select ? "点选、框选" : "已暂停") : "按住").font(.system(size: compact ? 10 : 11)).opacity(on ? 1 : 0.6)
        }
        .frame(width: compact ? 64 : 76, height: compact ? 64 : 76)
        .foregroundStyle(on ? Color.white : Color.primary)
        .background(Circle().fill(on ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground)).shadow(color: .black.opacity(0.12), radius: 10, y: 4))
        .overlay(Circle().strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
        .scaleEffect(state.thumbDown ? 1.07 : 1)
        .animation(.easeOut(duration: 0.1), value: state.thumbDown)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
            guard !state.thumbDown else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if state.thumbLocked { state.thumbLocked = false; lastDown = 0 }
            else if now - lastDown < 0.35 { state.thumbLocked = true }
            else { lastDown = now }
            state.thumbDown = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }.onEnded { _ in state.thumbDown = false })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(select ? "多选" : "暂停吸附")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { state.thumbLocked.toggle() }
    }
}

/// 顶上的步骤条：现在该点什么，旁边是退一步、完成。代替 Esc、回车和右键
struct StepBar: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var status: StatusModel

    private var active: Bool { !editor.pending.isEmpty || editor.iterationDraft != nil || !editor.transformSources.isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            if editor.rotating != nil {
                Text("旋转").fontWeight(.semibold)
                Text("在画布上拖动来旋转")
                button("取消") { editor.cancelDragRotation() }
            } else if editor.tool != .select {
                Text(editor.tool.shortTitle).fontWeight(.semibold)
                if let s = status.smartHint { Text(s).foregroundStyle(Color.pink) } else { Text(Self.touch(editor.hint)).foregroundStyle(.secondary).lineLimit(1) }
                if editor.freeTransform != nil {
                    button("还原") { editor.cancelFreeTransform() }
                    button("完成", primary: true) { editor.finishFreeTransform() }
                } else if active {
                    button("退一步") { editor.stepBack() }
                    if editor.tool == .polygon, editor.pending.count >= 3 { button("完成", primary: true, closePolygon) }
                    if editor.tool == .iterate { button("下一步", primary: true) { _ = editor.confirmIterationSources() } }
                }
            } else if let s = status.smartHint { Text(s).foregroundStyle(Color.pink) }
        }
        .font(.system(size: 15))
        .padding(.leading, 18).padding(.trailing, active || editor.freeTransform != nil || editor.rotating != nil ? 6 : 18)
        .frame(height: 44)
        .floating(22)
        .opacity(editor.tool == .select && editor.rotating == nil && status.smartHint == nil ? 0 : 1)
        .fixedSize(horizontal: true, vertical: true)
    }

    private func button(_ t: String, primary: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(t).fontWeight(.medium).padding(.horizontal, 14).frame(height: 34)
                .background(Capsule().fill(primary ? Color.accentColor : Color.primary.opacity(0.08)))
                .foregroundStyle(primary ? Color.white : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func closePolygon() {
        guard let a = editor.pending.first, let p = editor.geometry[a]?.asPoint else { return }
        let s = editor.viewport.toScreen(p)
        editor.mouseDown(at: s, clickCount: 1, shift: false, panning: false)
        editor.mouseUp(at: s)
    }
    /// 共用的提示是按鼠标、键盘写的：只留第一句，换掉叫法
    static func touch(_ s: String) -> String {
        let first = s.split(whereSeparator: { "；;".contains($0) }).first.map(String.init) ?? s
        return first.replacingOccurrences(of: "单击", with: "点").replacingOccurrences(of: "双击", with: "点两下").replacingOccurrences(of: "鼠标", with: "手指")
    }
}

/// 选中对象旁边的操作条，代替右键里最常用的几样
struct SelectionBar: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var state: PadState
    private static let plain: Set<ObjectKind> = [.axes, .image, .button, .iteration]
    private static let noDash: Set<ObjectKind> = plain.union([.point, .text, .slider, .ink])
    static let colors: [(String, RGBA)] = [("黑", .black), ("蓝", RGBA(0.12, 0.44, 0.92)), ("红", RGBA(0.80, 0.16, 0.20)),
                                            ("绿", RGBA(0.13, 0.52, 0.24)), ("橙", RGBA(0.88, 0.48, 0))]

    var body: some View {
        let objs = editor.selectedObjects, ids = Set(objs.map(\.id))
        let styled = objs.filter { !Self.plain.contains($0.kind) }
        let lines = objs.filter { !Self.noDash.contains($0.kind) }
        HStack(spacing: 0) {
            if let f = styled.first {
                ForEach(Self.colors, id: \.0) { name, c in
                    let on = f.style.color == c
                    Button { editor.edit(ids, action: "颜色") { $0.style.color = c } } label: {
                        Circle().fill(Color(uiColor: c.nsColor)).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color(uiColor: c.nsColor), lineWidth: on ? 2 : 0).frame(width: 29, height: 29))
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                            .frame(width: 40, height: 46).contentShape(Rectangle())
                    }
                    .accessibilityLabel(name + "色")
                }
                Divider().frame(height: 24).padding(.horizontal, 4)
            }
            if let l = lines.first {
                let dashed = l.style.dash != .solid
                item(dashed ? "实线" : "虚线") { editor.edit(Set(lines.map(\.id)), action: "线型") { $0.style.dash = dashed ? .solid : .dashed } }
            }
            item("隐藏") { editor.run(.hideSelection); editor.selection = [] }
            item("更多") { state.inspectorTab = 0; state.showInspector = true }
            item("删除", role: .red) { editor.deleteSelection() }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .frame(height: 48)
        .floating(14)
        .fixedSize()
    }
    private func item(_ t: String, role: Color = .primary, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Text(t).font(.system(size: 15)).foregroundStyle(role).padding(.horizontal, 11).frame(height: 46).contentShape(Rectangle()) }
    }

    /// 选中的对象在屏幕上的范围（y 向下）；看不见时为 nil
    static func box(_ editor: EditorModel) -> CGRect? {
        var s = editor.sketch
        for i in s.objects.indices where !editor.selection.contains(s.objects[i].id) { s.objects[i].hidden = true }
        guard !editor.selectedObjects.allSatisfy({ $0.kind == .axes }),
              let r = SketchRenderer(sketch: s, geometry: editor.geometry, viewport: editor.viewport).contentBounds()?.intersection(editor.viewport.bounds),
              !r.isNull else { return nil }
        return CGRect(x: r.minX, y: editor.viewport.size.height - r.maxY, width: r.width, height: r.height)
    }
}
