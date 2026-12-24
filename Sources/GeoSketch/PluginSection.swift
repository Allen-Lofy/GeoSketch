import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 选着“自定义工具”时属性栏里的内容：选用哪个工具、改名、导入导出插件
struct CustomToolSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var store = PluginStore.shared
    @State private var importing = false
    @State private var exporting: PluginFile?
    @State private var withTemplates = false
    @State private var note: (text: String, bad: Bool)?

    var body: some View {
        Section("自定义工具") {
            if store.tools.isEmpty {
                Text("先作好一个图（比如三角形的外接圆和圆心），选中要的部分，右键“把所选做成自定义工具”。以后依次单击已知的点就能作出同样的图。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Picker("用哪个", selection: Binding(get: { store.current?.id ?? "" }, set: { store.currentID = $0; editor.pending = [] })) {
                    ForEach(store.mine.tools) { Text($0.name).tag($0.id) }
                    ForEach(store.installed) { p in
                        Section(p.name) { ForEach(p.tools) { Text($0.name).tag($0.id) } }
                    }
                }
            }
            if let t = store.current {
                LabeledContent("依次选", value: t.inputs.joined(separator: "、"))
                if let h = t.help, !h.isEmpty { Text(h).font(.callout).foregroundStyle(.secondary) }
                if store.isMine(t) {
                    TextField("名字", text: Binding(get: { t.name }, set: { v in store.changeMine { l in if let i = l.firstIndex(where: { $0.id == t.id }) { l[i].name = v } } }))
                    Button("删除这个工具", role: .destructive) { store.changeMine { $0.removeAll { $0.id == t.id } } }
                }
            }
        }
        Section {
            ForEach(store.installed) { p in
                LabeledContent {
                    Button("移除", role: .destructive) { store.remove(p.id) }
                } label: {
                    Text(p.name + (p.version.map { " \($0)" } ?? ""))
                    Text([p.author, "\(p.tools.count) 个工具"].compactMap { $0 }.joined(separator: "，"))
                }
            }
            Button("导入插件…") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: PluginFile.types) { r in
                    do {
                        let url = try r.get(), open = url.startAccessingSecurityScopedResource()
                        defer { if open { url.stopAccessingSecurityScopedResource() } }
                        note = (try editor.installPlugin(Data(contentsOf: url)), false)
                    } catch { note = (error.localizedDescription, true) }
                }
            if !store.mine.tools.isEmpty {
                Toggle("导出时带上我的模板", isOn: $withTemplates)
                Button("把我的工具导出成插件…") {
                    do { exporting = PluginFile(data: try editor.exportedPlugin(name: store.mine.tools.count == 1 ? store.mine.tools[0].name : "我的工具", templates: withTemplates)) }
                    catch { note = (error.localizedDescription, true) }
                }
                .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }), document: exporting,
                              contentType: PluginFile.types[0], defaultFilename: "GeoSketch 工具.\(Plugin.fileExtension)") { r in
                    if case .failure(let e) = r { note = (e.localizedDescription, true) }
                }
            }
            if let note { Text(note.text).font(.callout).foregroundStyle(note.bad ? .red : .secondary) }
        } header: {
            Text("插件")
        } footer: {
            Text("插件（.gsplugin）里只有构造和模板，没有程序，不会执行任何代码。").font(.caption).foregroundStyle(.secondary)
        }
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
