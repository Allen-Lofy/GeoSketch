import SwiftUI
import GeoKernel

/// 曲面、空间曲线：左边写式子，右边是预览，下面是常用的几种
struct SpaceSurfaceSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    /// 正在改的对象；nil 是新建
    let id: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SurfaceDraft

    init(editor: SpaceEditorModel, id: UUID?) {
        self.editor = editor
        self.id = id
        _draft = State(initialValue: SurfaceDraft(id.flatMap(editor.object)?.definition))
    }

    var body: some View {
        let problem = editor.surfaceProblem(draft.definition)
        VStack(alignment: .leading, spacing: 14) {
            Text(id == nil ? "曲面和空间曲线" : "修改式子").font(.headline)
            Picker("", selection: Binding(get: { draft.form }, set: { draft = SurfaceDraft($0.examples[0].definition) })) {
                ForEach(SpaceSurfaceExample.Form.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(draft.rows, id: \.name) { r in
                        HStack(spacing: 6) {
                            MathText("$\(r.name)=$").frame(width: 34, alignment: .trailing)
                            FormulaField(text: field(r.key), expression: true).textFieldStyle(.roundedBorder)
                        }
                    }
                    Divider()
                    ForEach(draft.ranges, id: \.name) { r in
                        HStack(spacing: 6) {
                            Group { if r.name.count == 1 { MathText("$\(r.name)$") } else { Text(r.name).fixedSize() } }.frame(minWidth: 34, alignment: .trailing)
                            Text("从").foregroundStyle(.secondary)
                            TextField("", text: field(r.from)).textFieldStyle(.roundedBorder)
                            Text("到").foregroundStyle(.secondary)
                            TextField("", text: field(r.to)).textFieldStyle(.roundedBorder)
                        }
                    }
                    Text(problem ?? draft.form.help + "可以用滑块的名字。")
                        .font(.caption).foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 330)
                Image(nsImage: SpacePreset.image(CGSize(width: 270, height: 230)) { editor.drawSurfacePreview(draft.definition, in: $0, size: $1) })
                    .resizable().frame(width: 270, height: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
            }
            .frame(minHeight: 230, alignment: .top)
            if id == nil {
                HStack(spacing: 12) {
                    ForEach(draft.form.examples) { x in
                        Button { draft = SurfaceDraft(x.definition) } label: {
                            VStack(spacing: 5) {
                                Image(nsImage: SpaceSurfaceSheet.thumbnail(x)).resizable().frame(width: 144, height: 100)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(x.definition == draft.definition ? Color.accentColor : Color.secondary.opacity(0.25),
                                                                                            lineWidth: x.definition == draft.definition ? 2 : 1))
                                Text(x.title).font(.system(size: 12)).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(id == nil ? "插入" : "确定") { editor.commitSurface(draft.definition, replacing: id); close() }
                    .keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .padding(18)
        .frame(width: 652)
    }

    private func field(_ k: SurfaceDraft.Key) -> Binding<String> { Binding(get: { draft[keyPath: k] }, set: { draft[keyPath: k] = $0 }) }
    private func close() { editor.activeSheet = nil; dismiss() }

    private static var thumbnails: [String: NSImage] = [:]
    private static func thumbnail(_ x: SpaceSurfaceExample) -> NSImage {
        if let i = thumbnails[x.id] { return i }
        let i = SpacePreset.image(CGSize(width: 144, height: 100)) { x.drawThumbnail(in: $0, size: $1) }
        thumbnails[x.id] = i
        return i
    }
}
