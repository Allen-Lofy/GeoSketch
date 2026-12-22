import SwiftUI
import AppKit
import GeoKernel

/// 保存为模板：输入名字、选择分类（或新建分类）
struct SaveTemplateSheet<Host: TemplateHost>: View {
    @ObservedObject var editor: Host
    let wholeSketch: Bool
    @ObservedObject private var store = TemplateStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastTemplateCategory") private var lastFlat = "平面几何"
    @AppStorage("lastSpaceTemplateCategory") private var lastSpace = "立体几何"

    @State private var name = ""
    @State private var category = ""
    @State private var newCategory = ""
    @State private var favorite = false

    private var newTag: String { "__new__" }
    private var space: Bool { editor.isSpaceBoard }
    private var categories: [String] { store.categories(space: space) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(wholeSketch ? (space ? "将整个场景存为模板" : "将整个画板存为模板") : "将所选对象存为模板").font(.headline)
            Image(nsImage: TemplateStore.render(editor.makeTemplate(name: name, wholeSketch: wholeSketch, category: ""), size: CGSize(width: 360, height: 200), shrink: 1.3))
                .resizable()
                .aspectRatio(1.8, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            Form {
                TextField("名称", text: $name, prompt: Text(space ? "例如：正四棱锥" : "例如：三角形内切圆"))
                Picker("分类", selection: $category) {
                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                    Divider()
                    Text("新建分类…").tag(newTag)
                }
                if category == newTag {
                    TextField("新分类名称", text: $newCategory, prompt: Text(space ? "例如：截面" : "例如：圆锥曲线"))
                }
                Toggle("加入收藏", isOn: $favorite)
            }
            .formStyle(.columns)
            if !wholeSketch {
                Text("会自动包含所选对象依赖的\(space ? "对象" : "点和线")。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(category == newTag && newCategory.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear {
            let last = space ? lastSpace : lastFlat
            category = categories.contains(last) ? last : space ? "立体几何" : "平面几何"
        }
    }

    private func save() {
        let finalName = name.trimmingCharacters(in: .whitespaces).isEmpty ? "未命名模板" : name.trimmingCharacters(in: .whitespaces)
        let cat = category == newTag ? newCategory.trimmingCharacters(in: .whitespaces) : category
        let t = editor.makeTemplate(name: finalName, wholeSketch: wholeSketch, category: cat)
        do {
            try store.save(t)
            if favorite { store.toggleFavorite(t) }
            if space { lastSpace = cat } else { lastFlat = cat }
            editor.status.message = "已保存模板“\(finalName)”到“\(cat)”"
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
