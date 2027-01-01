import SwiftUI
import GeoKernel

/// 三维画板右侧：属性、模板两页，和二维画板一样
struct SpaceSidePanel: View {
    let editor: SpaceEditorModel
    let assistant: Assistant
    @Binding var page: SidePage?
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            if page == .assistant {
                SidePageView(page: .assistant, assistant: assistant, close: { page = nil }) {
                    AssistantView(editor: editor, assistant: assistant)
                }
            } else {
                properties
            }
        }
    }

    private var properties: some View {
        VStack(spacing: 0) {
            SpaceSidebarHeader(editor: editor, tab: $tab)
            if tab == 1 { TemplateLibraryView(editor: editor) } else { SpaceInspectorView(editor: editor, openTemplates: { tab = 1 }) }
        }
    }
}

private struct SpaceSidebarHeader: View {
    @ObservedObject var editor: SpaceEditorModel
    @Binding var tab: Int
    var body: some View {
        let objs = editor.selectedObjects
        SidebarHeader(title: objs.isEmpty ? editor.scene.name : objs.count == 1 ? objs[0].name : "选中了 \(objs.count) 个", tab: $tab)
    }
}

/// 三维画板的属性栏：选中对象时显示它的属性和样式；没选中时显示场景、视角、坐标轴
struct SpaceInspectorView: View {
    @ObservedObject var editor: SpaceEditorModel
    var openTemplates: (() -> Void)?

    var body: some View {
        Form {
            let objs = editor.selectedObjects
            if objs.isEmpty {
                SpaceSceneSection(editor: editor)
                if let openTemplates { Section { TemplatesRow(open: openTemplates) } }
            } else if objs.count == 1, let o = objs.first {
                SpaceObjectSection(editor: editor, object: o)
                SpaceSphereSection(editor: editor)
                if let id = editor.selectedNet { SpaceNetSection(editor: editor, id: id) }
                SpaceCoordinateSection(editor: editor)
                SpaceStyleSection(editor: editor, kind: o.definition.kind)
                Section("标注") {
                    Toggle("显示标注", isOn: Binding(get: { o.label.visible },
                                                set: { v in editor.edit([o.id], action: "显示标注") { $0.label.visible = v } }))
                    Button("编辑标注…") { editor.editRequest = LabelEditRequest(target: .object(o.id)) }
                }
            } else {
                Section("对象") {
                    Text("选中了 \(objs.count) 个对象").foregroundStyle(.secondary)
                }
                SpaceCoordinateSection(editor: editor)
                SpaceStyleSection(editor: editor, kind: objs.first?.definition.kind ?? .line)
            }
        }
        .formStyle(.grouped)
    }
}

/// 数值显示：最多 3 位小数，去掉末尾的 0
private func fmt(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 3) }
private func fmt(_ v: Vec3) -> String { "(\(fmt(v.x)), \(fmt(v.y)), \(fmt(v.z)))" }

/// 没选中对象时：场景、视角、坐标轴
private struct SpaceSceneSection: View {
    @ObservedObject var editor: SpaceEditorModel

    var body: some View {
        let s = editor.scene
        Section("场景") {
            LabeledContent("名字") {
                TextField("", text: Binding(get: { s.name }, set: { editor.renameScene(editor.currentSceneIndex, to: $0) }))
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("对象", value: "\(s.objects.count) 个")
        }
        Section {
            NumberField(title: "水平转角", value: Binding(get: { editor.view.yaw },
                                                     set: { v in var w = editor.view; w.yaw = v; editor.setView(w) }),
                        range: -180...180, step: 5, unit: "°", decimals: 1)
            NumberField(title: "俯仰角", value: Binding(get: { editor.view.pitch },
                                                    set: { v in var w = editor.view; w.pitch = editor.settings.value.constrainedPitch(v); editor.setView(w) }),
                        range: editor.settings.value.pitchRange, step: 5, unit: "°", decimals: 1)
            NumberField(title: "缩放", value: Binding(get: { editor.view.scale / SpaceEditorModel.baseScale * 100 },
                                                   set: { v in var w = editor.view; w.scale = max(5, v) / 100 * SpaceEditorModel.baseScale; editor.setView(w) }),
                        range: 20...400, step: 10, unit: "%", decimals: 0)
        } header: {
            Text("视角")
        } footer: {
            Text(editor.view.preset == .oblique ? "现在是课本斜二测。拖动画布空白处会切换成自由视角。" : "拖动画布空白处旋转，滚轮或双指捏合缩放，按住空格拖动平移。")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("坐标轴") {
            Toggle("显示坐标轴", isOn: axes(\.showAxes))
            Toggle(isOn: axes(\.showGrid)) { MathText("$xOy$ 平面网格") }
            Toggle("刻度", isOn: axes(\.showTicks))
            if s.axes.showTicks || s.axes.showGrid {
                NumberField(title: "刻度间距", value: axes(\.tickStep), range: 0.5...5, step: 0.5, limits: 0.05...100)
            }
            Toggle("负半轴", isOn: axes(\.negative))
            Toggle("长度随图形调整", isOn: axes(\.auto))
            if !s.axes.auto {
                NumberField(title: "坐标轴长度", value: Binding(get: { s.axes.max.x },
                                                            set: { v in var a = editor.scene.axes; a.max = Vec3(v, v, v); editor.setAxes(a) }),
                            range: 1...10, step: 0.5, limits: 0.5...100)
            }
        }
        Section {
            Picker("看不见的线", selection: axes(\.dashHidden)) {
                Text("画虚线").tag(true)
                Text("不画").tag(false)
            }
            NumberField(title: "平面显示大小", value: axes(\.planeExtent), range: 1...8, step: 0.5, limits: 0.2...100)
        } header: {
            Text("显示")
        } footer: {
            Text("平面画成一块平行四边形，会盖住决定它的几个点；这里调它最小的半边长。")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func axes<T>(_ key: WritableKeyPath<SpaceAxes, T>) -> Binding<T> {
        Binding(get: { editor.scene.axes[keyPath: key] },
                set: { v in var a = editor.scene.axes; a[keyPath: key] = v; editor.setAxes(a) })
    }
}

/// 选中一个对象：类型、名字、坐标 / 长度 / 面积 / 体积
private struct SpaceObjectSection: View {
    @ObservedObject var editor: SpaceEditorModel
    let object: SpaceObject
    @State private var name = ""

    var body: some View {
        let g = editor.geometry[object.id] ?? .undefined
        Section("对象") {
            LabeledContent("类型", value: object.definition.title)
            LabeledContent("名字") {
                TextField("", text: $name)
                    .multilineTextAlignment(.trailing)
                    .onSubmit { if !editor.rename(object.id, to: name) { name = object.name } }
            }
            Toggle("隐藏", isOn: Binding(get: { object.hidden }, set: { editor.setHidden(object.id, $0) }))
        }
        .onAppear { name = object.name }
        .onChange(of: object.id) { _, _ in name = object.name }
        .onChange(of: object.name) { _, n in name = n }

        switch g {
        case .point:
            SpacePointCoordinates(editor: editor, id: object.id)
        case .line(_, let d, let kind):
            // 方向、坐标在下面的“坐标和向量”里
            if kind == .segment || kind == .vector { Section("测量") { LabeledContent("长度", value: fmt(d.length)) } }
        case .polygon(let pts):
            Section("测量") {
                LabeledContent("面积", value: fmt(Self.area(pts)))
            }
        case .angle(let k):
            if editor.canEditAngle(object.id) {
                let r = SpaceAngleEdit.limits(k)
                Section {
                    NumberField(title: "度数", value: Binding(get: { k.value }, set: { editor.setAngle(object.id, to: $0) }),
                                range: r, step: 1, unit: "°")
                } header: {
                    Text("改角度")
                } footer: {
                    Text("图形里能动的点会跟着转，长度尽量不变。").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section("测量") {
                ForEach(k.rows, id: \.0) { r in LabeledContent(r.0, value: r.1) }
            }
        case .plane:
            if case .planePatch(let s) = object.definition { patchSection(s) }
        case .surface:
            if case .surface(let s) = object.definition {
                Section("曲面") {
                    SpaceRows(rows: [.init(title: "", latex: s.latex, text: "")])
                    Button("修改式子和范围…") { editor.activeSheet = .surface(edit: object.id) }
                    NumberField(title: "网格线", value: Binding(get: { Double(s.grid) }, set: { v in
                        editor.edit([object.id], action: "网格线") { if case .surface(var s) = $0.definition { s.grid = Int(v); $0.definition = .surface(s) } }
                    }), range: 0...24, step: 2, limits: 0...48, decimals: 0)
                }
            }
        case .curve(let c):
            Section("曲线") {
                if case .curve(let s) = object.definition {
                    SpaceRows(rows: [.init(title: "", latex: s.latex, text: "")])
                    Button("修改式子和范围…") { editor.activeSheet = .surface(edit: object.id) }
                }
                LabeledContent("长度", value: fmt(c.length))
            }
        case .solid(let mesh):
            if case .solid(let spec) = object.definition { SpaceSolidDims(editor: editor, id: object.id, spec: spec) }
            // 球的表面积、体积在下面的“怎么算”里
            if mesh.ball == nil || !object.definition.isAuxiliarySolid {
                Section("测量") {
                    LabeledContent("体积", value: fmt(mesh.volume))
                    LabeledContent("表面积", value: fmt(mesh.surfaceArea))
                }
            }
        default:
            EmptyView()
        }
    }

    private func patchSection(_ s: SpacePlanePatch) -> some View {
        Section("平面") {
            Picker("朝向", selection: Binding(get: { SpacePlanePatch.Facing(s.normal) }, set: { f in
                if let n = f?.normal { editor.editPatch(object.id, action: "平面朝向") { $0.normal = n } }
            })) {
                ForEach(SpacePlanePatch.Facing.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                if SpacePlanePatch.Facing(s.normal) == nil { Text("倾斜").tag(SpacePlanePatch.Facing?.none) }
            }
            NumberField(title: "长", value: Binding(get: { s.width }, set: { v in editor.editPatch(object.id) { $0.width = max(0.2, v) } }),
                        range: 1...10, step: 0.5, limits: 0.2...1000)
            NumberField(title: "宽", value: Binding(get: { s.depth }, set: { v in editor.editPatch(object.id) { $0.depth = max(0.2, v) } }),
                        range: 1...10, step: 0.5, limits: 0.2...1000)
            NumberField(title: "高度 $z$", value: Binding(get: { s.center.z }, set: { v in editor.editPatch(object.id) { $0.center.z = v } }),
                        range: -5...5, step: 0.5, limits: -1000...1000)
        }
    }

    static func area(_ pts: [Vec3]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var s = Vec3(0, 0, 0)
        for i in 1..<(pts.count - 1) { s = s + (pts[i] - pts[0]).cross(pts[i + 1] - pts[0]) }
        return s.length / 2
    }
}

/// 点的坐标：拖动时面板停着不刷新，这里自己跟着画布走（每秒最多 15 次）
private struct SpacePointCoordinates: View {
    @ObservedObject var editor: SpaceEditorModel
    let id: UUID
    @State private var x = ""
    @State private var y = ""
    @State private var z = ""
    @State private var tick = 0

    var body: some View {
        let _ = tick
        let def = editor.object(id)?.definition
        let point = editor.geometry[id]?.asPoint
        Section {
            if case .point = def {
                coordField("x", $x); coordField("y", $y); coordField("z", $z)
            } else if let point {
                LabeledContent("坐标", value: fmt(point))
            }
        } header: {
            // 挂在标题上：挂在整个 Section 上会给每一行都装一份
            Text("坐标")
                .onAppear { loadCoordinates(def) }
                .onChange(of: id) { _, _ in loadCoordinates(editor.object(id)?.definition) }
                .onChange(of: def) { _, d in loadCoordinates(d) }
                .followsDrag(editor, $tick)
        } footer: {
            if case .point = def {
                Text("可以写表达式或滑块名字，回车生效。").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func coordField(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent {
            TextField("", text: text)
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .monospaced))
                .onSubmit {
                    if !editor.setPointCoordinates(id, x: x, y: y, z: z) { loadCoordinates(editor.object(id)?.definition) }
                }
        } label: { MathText("$\(label)$") }
    }

    private func loadCoordinates(_ def: SpaceDefinition?) {
        if case .point(let px, let py, let pz)? = def { x = px; y = py; z = pz }
    }
}

extension View {
    /// 拖动时面板停着不刷新，这里面的数自己跟着画布走，每秒最多 15 次（body 里要读一下 tick）
    func followsDrag(_ editor: SpaceEditorModel, _ tick: Binding<Int>) -> some View { modifier(SpaceFollowsDrag(editor: editor, tick: tick)) }
}
private struct SpaceFollowsDrag: ViewModifier {
    let editor: SpaceEditorModel
    @Binding var tick: Int
    @State private var last = Date.distantPast
    func body(content: Content) -> some View {
        content.onReceive(editor.canvasChanged) {
            guard editor.isDragging, Date().timeIntervalSince(last) >= 1.0 / 15 else { return }
            last = Date(); tick &+= 1
        }
    }
}

/// 几行公式或说明
private struct SpaceRows: View {
    let rows: [SpaceEditorModel.CoordinateRow]

    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
            VStack(alignment: .leading, spacing: 3) {
                if !r.title.isEmpty { MathText(r.title, size: 10, dim: true).font(.caption) }
                if let t = r.latex {
                    LatexView(latex: t, fontSize: 15, color: .labelColor, leading: true)   // 放不下时自己缩小
                        .frame(maxWidth: .infinity, minHeight: LatexRenderer.shared.item(t, size: 15, color: .black).size.height + 6, alignment: .leading)
                } else {
                    Text(r.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 外接球、内切球、补形：怎么算、算出来是多少
private struct SpaceSphereSection: View {
    @ObservedObject var editor: SpaceEditorModel

    var body: some View {
        let rows = editor.sphereRows()
        if !rows.isEmpty {
            Section("怎么算") {
                SpaceRows(rows: rows)
                if editor.canDrawRadius { Button("在图上画出半径") { editor.drawRadius() } }
            }
        }
    }
}

/// 展开图：剪法、展开程度、播放
private struct SpaceNetSection: View {
    @ObservedObject var editor: SpaceEditorModel
    let id: UUID

    var body: some View {
        let patterns = editor.netPatterns(id), amount = editor.netAmount(id)
        Section {
            if patterns.count > 1 {
                Picker("剪法", selection: Binding(get: { editor.netPattern(id) }, set: { editor.setNet(id, pattern: $0, action: "换剪法") })) {
                    ForEach(patterns, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            NumberField(title: "展开程度", value: Binding(get: { amount * 100 }, set: { editor.setNet(id, amount: $0 / 100) }),
                        range: 0...100, step: 5, limits: 0...100, unit: "%", decimals: 0)
            HStack {
                Button { editor.netTimer == nil ? editor.playNet(id) : editor.stopNet() } label: {
                    Label(editor.netTimer != nil ? "停止" : (amount > 0.5 ? "合上" : "展开"), systemImage: editor.netTimer != nil ? "stop.fill" : "play.fill")
                }
                Button("拷贝平面展开图") { editor.copyNet(id) }
                    .help("拷成普通的线段，粘到二维画板或 Word")
            }
            Toggle("显示原来的立体", isOn: Binding(get: { editor.netShowsSolid(id) }, set: { editor.setNetShowsSolid(id, $0) }))
        } header: {
            Text("展开图")
        } footer: {
            Text("底面不动，其余的面摊开到底面所在的平面。删掉展开图，原来的立体会重新显示。")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 坐标、数量积、法向量（按建的坐标系算）
private struct SpaceCoordinateSection: View {
    @ObservedObject var editor: SpaceEditorModel

    var body: some View {
        let rows = editor.coordinateRows(), frame = editor.activeFrame.object
        let onFrame = editor.selectedObjects.first?.definition.kind == .axes
        if !rows.isEmpty || onFrame {
            Section {
                SpaceRows(rows: rows)
                if onFrame {
                    Toggle("在图上标出点的坐标", isOn: Binding(get: { editor.showsCoordinates }, set: { editor.setShowsCoordinates($0) }))
                }
            } header: {
                Text(frame == nil ? "向量" : "坐标和向量（坐标系 \(frame!.name)）")
            } footer: {
                if frame == nil {
                    Text("按画板的坐标轴算。用“建立空间直角坐标系”（X）可以换成题目里的坐标系。").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// 立体的尺寸（可以直接改）
private struct SpaceSolidDims: View {
    @ObservedObject var editor: SpaceEditorModel
    let id: UUID
    let spec: SpaceSolidSpec

    var body: some View {
        Section("尺寸") {
            switch spec.kind {
            case .cuboid:
                dim("长", \.width); dim("宽", \.depth); dim("高", \.height)
            case .prism, .pyramid:
                Stepper("底面边数：\(spec.sides)", value: Binding(get: { spec.sides },
                                                            set: { v in editor.editSolid(id, action: "底面边数") { $0.sides = min(12, max(3, v)) } }), in: 3...12)
                dim("底面外接圆半径", \.radius); dim("高", \.height)
            case .cylinder, .cone:
                dim("底面半径", \.radius); dim("高", \.height)
            case .frustum:
                dim("下底半径", \.radius); dim("上底半径", \.topRadius); dim("高", \.height)
            case .sphere:
                dim("半径", \.radius)
            }
        }
    }

    private func dim(_ title: String, _ key: WritableKeyPath<SpaceSolidSpec, Double>) -> some View {
        NumberField(title: title, value: Binding(get: { spec[keyPath: key] },
                                                 set: { v in editor.editSolid(id, action: "修改" + title) { $0[keyPath: key] = max(0.05, v) } }),
                    range: 0.5...10, step: 0.5, limits: 0.05...1000)
    }
}

/// 样式：颜色、线宽、线型、点大小、填充（按对象种类显示相关的几项）
private struct SpaceStyleSection: View {
    @ObservedObject var editor: SpaceEditorModel
    let kind: ObjectKind

    var body: some View {
        Section("样式") {
            ColorField("颜色", color: editor.styleBinding(\.color, fallback: .ink, action: "颜色"))
            if kind == .point {
                NumberField(title: "点的大小", value: editor.styleBinding(\.pointSize, fallback: 4, action: "点的大小"),
                            range: 1...10, step: 0.5)
            } else {
                NumberField(title: "线宽", value: editor.styleBinding(\.lineWidth, fallback: 1.5, action: "线宽"),
                            range: 0...6, step: 0.25)
                Picker("线型", selection: editor.styleBinding(\.dash, fallback: .solid, action: "线型")) {
                    Text("实线").tag(DashStyle.solid)
                    Text("虚线").tag(DashStyle.dashed)
                    Text("点线").tag(DashStyle.dotted)
                }
                .pickerStyle(.segmented)
            }
            if kind == .polygon || kind == .solid || kind == .angle || kind == .function {
                NumberField(title: "填充", value: editor.styleBinding(\.fillOpacity, fallback: 0.12, action: "填充"),
                            range: 0...1, step: 0.05)
            }
        }
    }
}
