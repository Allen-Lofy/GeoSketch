import SwiftUI
import AppKit
import GeoKernel

/// 保存为模板：输入名字、选择分类（或新建分类）
struct SaveTemplateSheet: View {
    @ObservedObject var editor: EditorModel
    let wholeSketch: Bool
    @ObservedObject private var store = TemplateStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastTemplateCategory") private var lastCategory = "平面几何"

    @State private var name = ""
    @State private var category = ""
    @State private var newCategory = ""
    @State private var favorite = false

    private static let newTag = "__new__"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(wholeSketch ? "将整个画板存为模板" : "将所选对象存为模板").font(.headline)
            Image(nsImage: TemplateStore.render(preview.asSketch, size: CGSize(width: 360, height: 200)))
                .resizable()
                .aspectRatio(1.8, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            Form {
                TextField("名称", text: $name, prompt: Text("例如：三角形内切圆"))
                Picker("分类", selection: $category) {
                    ForEach(store.categories, id: \.self) { Text($0).tag($0) }
                    Divider()
                    Text("新建分类…").tag(Self.newTag)
                }
                if category == Self.newTag {
                    TextField("新分类名称", text: $newCategory, prompt: Text("例如：圆锥曲线"))
                }
                Toggle("加入收藏", isOn: $favorite)
            }
            .formStyle(.columns)
            if !wholeSketch {
                Text("会自动包含所选对象依赖的点和线。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(category == Self.newTag && newCategory.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear {
            category = store.categories.contains(lastCategory) ? lastCategory : "平面几何"
        }
    }

    private var preview: SketchTemplate {
        editor.makeTemplate(name: name, wholeSketch: wholeSketch)
    }

    private func save() {
        let finalName = name.trimmingCharacters(in: .whitespaces).isEmpty ? "未命名模板" : name.trimmingCharacters(in: .whitespaces)
        let cat = category == Self.newTag ? newCategory.trimmingCharacters(in: .whitespaces) : category
        let t = editor.makeTemplate(name: finalName, wholeSketch: wholeSketch, category: cat)
        do {
            try store.save(t)
            if favorite { store.toggleFavorite(t) }
            lastCategory = cat
            editor.status.message = "已保存模板“\(finalName)”到“\(cat)”"
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
