import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 选着自定义工具时属性栏里的内容。插件工具：它的参数和说明；“自定义工具”入口：全部工具和插件的管理
struct CustomToolSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var store = PluginStore.shared
    @ObservedObject private var workspaces = WorkspaceStore.shared

    var body: some View {
        if let t = editor.customTool, editor.tool.isPlugin {
            tool(t)
            Section { Button("管理自定义工具和插件…") { editor.tool = .custom } }
        } else {
            Section("自定义工具") {
                if store.tools.isEmpty {
                    Text("先作好一个图（比如三角形的外接圆和圆心），选中要的部分，右键“把所选做成自定义工具”。工具栏上会多出一个按钮，以后依次单击已知的点就能作出同样的图。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(store.tools) { t in
                        let shown = workspaces.current.contains(.plugin(t.id))
                        HStack(spacing: 8) {
                            Button { editor.tool = .plugin(t.id) } label: {
                                HStack(spacing: 8) {
                                    ToolIcon(tool: .plugin(t.id)).frame(width: 20, height: 20)
                                    Text(t.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("用这个工具")
                            Button { workspaces.setShown([t.id], !shown) } label: { Image(systemName: shown ? "pin.fill" : "pin") }
                                .buttonStyle(.borderless).foregroundStyle(shown ? Color.accentColor : Color.secondary)
                                .help(shown ? "已放在工具栏上，点一下拿掉" : "放到工具栏上")
                                .accessibilityLabel(shown ? "从工具栏拿掉" : "放到工具栏上")
                        }
                    }
                }
            }
            PluginManager(editor: editor)
        }
    }

    @ViewBuilder
    private func tool(_ t: Plugin.Tool) -> some View {
        Section {
            HStack(spacing: 10) {
                ToolIcon(tool: .plugin(t.id)).frame(width: 26, height: 26)
                Text(t.name).font(.headline)
            }
            LabeledContent("依次选", value: store.inputNames(t).joined(separator: "、"))
            if let h = t.help, !h.isEmpty { Text(h).font(.callout).foregroundStyle(.secondary) }
        }
        if let params = t.params, !params.isEmpty {
            Section("参数") {
                ForEach(params) { ParamRow(tool: t, param: $0) }
                if store.values[t.id] != nil { Button("恢复默认值") { store.resetValues(t) } }
            }
        }
        if store.isMine(t) {
            let points = t.choices()
            if points.count > 1 {
                Section {
                    ForEach(points, id: \.name) { p in
                        Toggle(p.name, isOn: Binding(get: { p.on }, set: { v in
                            editor.cancelSession()
                            store.changeMine { l in if let i = l.firstIndex(where: { $0.id == t.id }) { l[i].setInput(p.name, v) } }
                        }))
                        .disabled(p.on && store.inputNames(t).count == 1)
                    }
                } header: { Text("要单击的点") } footer: {
                    Text(Plugin.Tool.placedHelp).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section {
                TextField("名字", text: change(t, get: { $0.name }, set: { $0.name = $1 }))
                TextField("说明", text: change(t, get: { $0.help ?? "" }, set: { $0.help = $1.isEmpty ? nil : $1 }), prompt: Text("可以不写"))
                Button("删除这个工具", role: .destructive) { editor.removeMyTool(t.id) }
            }
        }
    }
    private func change(_ t: Plugin.Tool, get: @escaping (Plugin.Tool) -> String, set: @escaping (inout Plugin.Tool, String) -> Void) -> Binding<String> {
        Binding(get: { get(t) }, set: { v in store.changeMine { l in if let i = l.firstIndex(where: { $0.id == t.id }) { set(&l[i], v) } } })
    }
}

private struct ParamRow: View {
    let tool: Plugin.Tool, param: Plugin.Param
    @ObservedObject private var store = PluginStore.shared
    @State private var problem: String?

    var body: some View {
        let value = store.value(tool, param)
        if param.kind == .choice {
            Picker(param.shownTitle, selection: Binding(get: { value }, set: { problem = store.setValue(tool, param, $0) })) {
                ForEach(param.options ?? [], id: \.value) { Text($0.title).tag($0.value) }
            }
        } else {
            LabeledContent(param.shownTitle) {
                LiveField(value: value) { problem = store.setValue(tool, param, $0) }.multilineTextAlignment(.trailing)
            }
        }
        if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
    }
}

/// 插件：导入、停用、移除，把自己的工具导出
private struct PluginManager: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var store = PluginStore.shared
    @State private var importing = false
    @State private var plan: PluginPlan?
    @State private var exporting: PluginFile?
    @State private var withTemplates = false
    @State private var withStyles = false
    @State private var withWorkspace = false
    @State private var note: (text: String, bad: Bool)?

    var body: some View {
        Section {
            ForEach(store.installed) { p in
                Toggle(isOn: Binding(get: { !store.off.contains(p.id) }, set: { editor.setPluginEnabled(p.id, $0) })) {
                    Text(p.name + (p.version.map { " \($0)" } ?? ""))
                    Text([p.author, "\(p.tools.count) 个工具"].compactMap { $0 }.joined(separator: "，"))
                }
                .contextMenu { Button("移除", role: .destructive) { editor.removePlugin(p.id) } }
                HStack {
                    if let h = p.help, !h.isEmpty { Text(h).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("移除", role: .destructive) { editor.removePlugin(p.id) }.buttonStyle(.borderless)
                }
            }
            Button("导入插件…") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: PluginFile.types) { r in
                    do {
                        let url = try r.get(), open = url.startAccessingSecurityScopedResource()
                        defer { if open { url.stopAccessingSecurityScopedResource() } }
                        plan = try PluginPlan(Data(contentsOf: url)); note = nil
                    } catch { note = (error.localizedDescription, true) }
                }
                .sheet(item: $plan) { p in
                    PluginInstallSheet(plan: p) { preset in
                        do { note = (try p.install(into: editor, preset: preset), false) } catch { note = (error.localizedDescription, true) }
                    }
                }
            if let note { Text(note.text).font(.callout).foregroundStyle(note.bad ? .red : .secondary) }
        } header: {
            Text("插件")
        } footer: {
            Text(PluginPlan.safety).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("导出成插件") {
            if !store.mine.tools.isEmpty { LabeledContent("我的工具", value: "\(store.mine.tools.count) 个") }
            Toggle("带上我的模板", isOn: $withTemplates)
            Toggle("带上样式、宏和导言区", isOn: $withStyles)
            Toggle("带上现在的工作区", isOn: $withWorkspace)
            Button("导出…") {
                do {
                    let name = store.mine.tools.count == 1 ? store.mine.tools[0].name : store.mine.tools.isEmpty ? "我的设置" : "我的工具"
                    exporting = PluginFile(data: try editor.exportedPlugin(name: name, templates: withTemplates, styles: withStyles, workspace: withWorkspace)); note = nil
                } catch { note = (error.localizedDescription, true) }
            }
            .disabled(store.mine.tools.isEmpty && !withTemplates && !withStyles && !withWorkspace)
            .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting,
                          contentType: PluginFile.types[0], defaultFilename: "GeoSketch 工具.\(Plugin.fileExtension)") { r in
                if case .failure(let e) = r { note = (e.localizedDescription, true) }
            }
        }
    }
}

/// 装之前：里面有什么，会改哪些设置
struct PluginInstallSheet: View {
    let plan: PluginPlan
    let install: (Bool) -> Void
    @State private var preset = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.title).font(.headline)
                if !plan.about.isEmpty { Text(plan.about).font(.callout).foregroundStyle(.secondary) }
                if let h = plan.plugin.help, !h.isEmpty { Text(h).font(.callout) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !plan.plugin.tools.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(plan.plugin.tools) { t in
                                HStack(alignment: .top, spacing: 10) {
                                    Canvas { ctx, size in PluginIcon(t).draw(&ctx, size) }.frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t.name)
                                        if let h = t.help, !h.isEmpty { Text(h).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }
                    }
                    if !plan.changes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("同时改这些设置", isOn: $preset)
                            ForEach(plan.changes, id: \.self) { Text($0).font(.callout).foregroundStyle(preset ? .primary : .tertiary).padding(.leading, 20) }
                            Text("以后移除插件，这些设置不会自动改回来。").font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            Text(PluginPlan.safety).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(plan.replacing == nil ? "安装" : "更新") { dismiss(); install(preset) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

struct PluginFile: FileDocument {
    static let types: [UTType] = [UTType(filenameExtension: Plugin.fileExtension) ?? .json, .json]
    static var readableContentTypes: [UTType] { types }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
