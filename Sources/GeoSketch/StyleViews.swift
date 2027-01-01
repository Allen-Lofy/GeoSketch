import AppKit
import SwiftUI
import GeoKernel

// 样式的界面：属性栏里的卡片、顶栏的菜单、设置里的一页。Mac 和 iPad 共用；网页版在 Inspector.swift、Library.swift

/// 小样图。内容没变就不重画
struct StyleThumb: View {
    let preset: StylePreset, base: StylePreset
    var graph = false
    var size = CGSize(width: 116, height: 76)

    var body: some View {
        Image(nsImage: Self.image(preset, base, graph, size)).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height)
    }

    @MainActor private static var cache: [String: (StylePreset, StylePreset, NSImage)] = [:]
    @MainActor private static func image(_ p: StylePreset, _ b: StylePreset, _ graph: Bool, _ size: CGSize) -> NSImage {
        let key = "\(p.id) \(graph) \(size.width)"
        if let (a, c, img) = cache[key], a == p, c == b { return img }
        // 按两倍宽画再缩小：线和字的比例接近画布上的样子
        let img = NSImage(size: CGSize(width: size.width * 2, height: size.height * 2), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(.white)
            ctx.fill(rect)
            MainActor.assumeIsolated { StyleSample.draw(p, base: b, graph: graph, in: ctx, size: rect.size) }
            return true
        }
        cache[key] = (p, b, img)
        return img
    }
}

/// 什么都不选时，属性栏最上面：点一下整块换
struct BoardStyleSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        let now = editor.boardStyle
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 5)], spacing: 5) {
                ForEach(settings.value.styles) { p in
                    let on = p.id == now.id
                    Button { editor.applyStyle(p.id) } label: {
                        Text(p.name).font(.callout).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(on ? Color.white : .primary)
                            .padding(.horizontal, 4).padding(.vertical, 5).frame(maxWidth: .infinity)
                            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor : Color.secondary.opacity(0.13)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(p.note.map { "\(p.name)：\($0)" } ?? p.name)
                    .accessibilityLabel("样式：\(p.name)").accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu { Button("连单独改过的一起换") { editor.applyStyle(p.id, force: true) } }
                }
            }
        } header: {
            HStack {
                Text("样式")
                Spacer()
                Menu { StyleActions(editor: editor) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        } footer: {
            Text("整块画板一起换。单独改过颜色、粗细的对象不动。").font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 样式菜单里除了选哪套以外的几项
struct StyleActions: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        Button("全部换成“\(editor.boardStyle.name)”，连单独改过的") { editor.applyStyle(editor.boardStyle.id, force: true) }
            .disabled(editor.prefs.style(editor.boardStyle.id) == nil)
        Button("把这块画板存成新样式") { StyleNavigation.shared.show(editor.saveBoardStyle()) }
        Button("编辑样式…") { StyleNavigation.shared.show(editor.boardStyle.id) }
    }
}

/// 顶栏的样式菜单
struct StyleMenu: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Menu {
            Picker("样式", selection: Binding(get: { editor.boardStyle.id }, set: { editor.applyStyle($0) })) {
                ForEach(settings.value.styles) { p in Text(p.note.map { "\(p.name)：\($0)" } ?? p.name).tag(p.id) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            StyleActions(editor: editor)
        } label: { Label("样式", systemImage: "paintpalette") }
            .menuIndicator(.hidden)
            .help("样式：整块画板的线宽、点、颜色、填充一起换。现在是“\(editor.boardStyle.name)”")
    }
}

/// 打开设置里的样式页时先选中哪一套
@MainActor
final class StyleNavigation: ObservableObject {
    static let shared = StyleNavigation()
    @Published var focus: String?
    /// 怎么打开设置（Mac 是设置窗口，iPad 是弹出的设置）
    var open: () -> Void = {}
    func show(_ id: String) { focus = id; open() }
}

/// 设置 → 样式：左边选，右边逐类调
struct StylePane: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject private var nav = StyleNavigation.shared
    @State private var selected = StylePreset.plainID
    @State private var confirmDelete = false
    @State private var open: Set<StyleClass> = []

    private var preset: StylePreset { settings.value.style(selected) ?? settings.value.styles[0] }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(settings.value.styles) { p in row(p) }
                    }
                    .padding(8)
                }
                Divider()
                HStack(spacing: 4) {
                    Button { selected = settings.value.newStyle(from: preset) } label: { Image(systemName: "plus").frame(width: 18, height: 18) }
                        .help("新建样式（以选中的为底）")
                    Button { confirmDelete = true } label: { Image(systemName: "minus").frame(width: 18, height: 18) }
                        .disabled(preset.builtin).help("删除选中的样式")
                    Spacer()
                    Button("还原") { settings.value.removeStyle(preset.id) }
                        .disabled(!settings.value.isStyleModified(preset.id)).help("自带的样式恢复成原来的样子")
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 166)
            Divider()
            detail(preset)
        }
        .onAppear { if nav.focus == nil { selected = settings.value.newLook } }
        .onChange(of: nav.focus, initial: true) { if let f = nav.focus { if settings.value.style(f) != nil { selected = f }; nav.focus = nil } }
        .confirmationDialog("删除样式“\(preset.name)”？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) { settings.value.removeStyle(preset.id); selected = StylePreset.plainID }
        } message: { Text("用了这套样式的画板不会变。") }
    }

    private func row(_ p: StylePreset) -> some View {
        let on = p.id == preset.id
        return Button { selected = p.id } label: {
            VStack(spacing: 4) {
                StyleThumb(preset: p, base: settings.value.baseStyle, size: CGSize(width: 132, height: 80)).clipShape(RoundedRectangle(cornerRadius: 5))
                HStack(spacing: 4) {
                    Text(p.name).lineLimit(1).fontWeight(on ? .semibold : .regular)
                    if settings.value.isStyleModified(p.id) { Image(systemName: "pencil").foregroundStyle(.secondary).help("改过") }
                }
            }
            .padding(6).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.16) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func edit(_ body: (inout StylePreset) -> Void) {
        var p = preset
        body(&p)
        settings.value.saveStyle(p)
    }

    private func detail(_ p: StylePreset) -> some View {
        let base = settings.value.baseStyle, full = p.over(base), was = StylePreset.builtins.first { $0.id == p.id }
        return Form {
            Section {
                HStack(spacing: 10) {
                    StyleThumb(preset: p, base: base, size: CGSize(width: 220, height: 140))
                    StyleThumb(preset: p, base: base, graph: true, size: CGSize(width: 220, height: 140))
                }
                .frame(maxWidth: .infinity)
                if p.builtin { Text(p.note ?? "").foregroundStyle(.secondary) } else {
                    TextField("名字", text: Binding(get: { p.name }, set: { v in if !v.trimmingCharacters(in: .whitespaces).isEmpty { edit { $0.name = v } } }))
                }
                Toggle("新画板用这一套", isOn: Binding(get: { settings.value.newLook == p.id }, set: { settings.value.newLook = $0 ? p.id : StylePreset.plainID }))
                    .disabled(settings.value.newLook == p.id && p.id == StylePreset.plainID)
                NumberField(title: "标签的字号", value: Binding(get: { full.labelSize ?? LabelSpec.standardSize }, set: { v in edit { $0.labelSize = v } }),
                            range: 8...48, step: 1, limits: 4...120)
            } footer: {
                Text("已经用了这套样式的画板，要再点一次样式名才会跟着变。").font(.caption).foregroundStyle(.secondary)
            }
            Section("一起调") {
                together("所有的线") {
                    Button("细一点") { edit { $0.scaleWidths(1 / 1.15, base: base) } }
                    Button("粗一点") { edit { $0.scaleWidths(1.15, base: base) } }
                }
                together("所有的点") {
                    Button("小一点") { edit { $0.scalePoints(1 / 1.15, base: base) } }
                    Button("大一点") { edit { $0.scalePoints(1.15, base: base) } }
                    Button(full.shown(.point).dot == false ? "画圆点" : "只留字母") { let on = full.shown(.point).dot == false; edit { $0[.point].dot = on; $0[.made].dot = on } }
                }
                together("颜色和填充") {
                    Button("全部黑色") { edit { $0.recolor(RGBA(0, 0, 0)) } }
                    Button("按种类分颜色") { edit { $0.recolor(nil) } }
                    Button("都不填充") { edit { $0.noFill() } }
                }
            }
            Section("分开调") {
                ForEach(StyleClass.allCases, id: \.self) { c in
                    let now = full.shown(c)
                    DisclosureGroup(isExpanded: Binding(get: { open.contains(c) }, set: { if $0 { open.insert(c) } else { open.remove(c) } })) {
                        ForEach(c.fields, id: \.self) { f in
                            StyleFieldRow(field: f, look: now, unit: settings.value.lineWidthUnit) { body in edit { body(&$0[c]) } }
                        }
                        if p[c] != (was?[c] ?? Look()) {
                            Button(was == nil ? "这一类改回软件默认的样子" : "这一类改回自带的样子") { edit { $0[c] = was?[c] ?? Look() } }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(c.title)
                            Spacer()
                            Text(c.summary(now, unit: settings.value.lineWidthUnit)).foregroundStyle(.secondary).lineLimit(1)
                            Swatch(color: now.color ?? .black).frame(width: 26, height: 14)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if open.contains(c) { open.remove(c) } else { open.insert(c) } }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func together(_ title: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        LabeledContent(title) { HStack(spacing: 6) { buttons() }.controlSize(.small).buttonStyle(.bordered) }
    }
}

/// 某一类的一项
private struct StyleFieldRow: View {
    let field: StyleClass.Field, look: Look, unit: LineWidthUnit
    let set: ((inout Look) -> Void) -> Void

    private func number(_ k: WritableKeyPath<Look, Double?>, _ r: ClosedRange<Double>, _ step: Double, _ limits: ClosedRange<Double>) -> some View {
        NumberField(title: field.title, value: Binding(get: { look[keyPath: k] ?? 0 }, set: { v in set { $0[keyPath: k] = v } }), range: r, step: step, limits: limits)
    }
    private func toggle(_ k: WritableKeyPath<Look, Bool?>) -> some View {
        Toggle(field.title, isOn: Binding(get: { look[keyPath: k] ?? false }, set: { v in set { $0[keyPath: k] = v } }))
    }

    var body: some View {
        switch field {
        case .color:
            ColorField(field.title, color: Binding(get: { look.color ?? .black }, set: { v in set { $0.color = v; $0.outline = nil } }), allowsAlpha: false)
        case .width:
            NumberField(title: field.title, value: Binding(get: { unit.display(look.width ?? 0) }, set: { v in set { $0.width = unit.points(v) } }),
                        range: unit.display(0...6), step: unit.display(0.2), limits: unit.display(CreationStyles.lineWidths), unit: unit.rawValue)
        case .dash:
            Picker(field.title, selection: Binding(get: { look.dash ?? .solid }, set: { v in set { $0.dash = v } })) {
                Text("实线").tag(DashStyle.solid)
                Text("虚线").tag(DashStyle.dashed)
                Text("点线").tag(DashStyle.dotted)
            }
            .pickerStyle(.segmented)
        case .pattern:
            Picker(field.title, selection: Binding(get: { look.pattern ?? .solid }, set: { v in set { $0.pattern = v } })) {
                ForEach(FillPattern.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        case .size: number(\.size, 1.5...9, 0.5, CreationStyles.pointSizes)
        case .fill: number(\.fill, 0...1, 0.05, 0...1)
        case .arrow: number(\.arrow, 0.5...3, 0.1, CreationStyles.arrowSizes)
        case .font: number(\.font, 8...48, 1, 4...120)
        case .textScale: number(\.textScale, 0.5...3, 0.05, 0.5...4)
        case .dot: toggle(\.dot)
        case .hollow: toggle(\.hollow)
        case .gridLines: toggle(\.gridLines)
        case .ticks: toggle(\.ticks)
        case .numbers: toggle(\.numbers)
        case .axisArrows: toggle(\.axisArrows)
        }
    }
}
