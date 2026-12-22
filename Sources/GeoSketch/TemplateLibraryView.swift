import SwiftUI
import AppKit
import GeoKernel

struct TemplateLibraryView<Host: TemplateHost>: View {
    @ObservedObject var editor: Host
    @ObservedObject private var store = TemplateStore.shared
    @State private var naming: NamingTask?
    @State private var nameText = ""
    @State private var confirm: ConfirmTask?
    @State private var saving: SaveTask?
    @AppStorage("collapsedTemplateCategories") private var collapsedRaw = ""

    private enum NamingTask: Identifiable {
        case rename(SketchTemplate), newCategory(SketchTemplate)
        var id: String {
            switch self {
            case .rename(let t): return "rn" + t.id.uuidString
            case .newCategory(let t): return "nc" + t.id.uuidString
            }
        }
    }

    private enum ConfirmTask: Identifiable {
        case delete(SketchTemplate), replace(SketchTemplate), reset(SketchTemplate)
        var id: String {
            switch self {
            case .delete(let t): return "del" + t.id.uuidString
            case .replace(let t): return "rep" + t.id.uuidString
            case .reset(let t): return "reset" + t.id.uuidString
            }
        }
    }

    private struct SaveTask: Identifiable {
        let wholeSketch: Bool
        var id: Bool { wholeSketch }
    }

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    private var space: Bool { editor.isSpaceBoard }
    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: "|").map(String.init)) }
    private func toggle(_ cat: String) {
        var c = collapsed
        if c.contains(cat) { c.remove(cat) } else { c.insert(cat) }
        collapsedRaw = c.sorted().joined(separator: "|")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("存所选为模板") { saving = SaveTask(wholeSketch: false) }
                            .disabled(!editor.hasTemplateSelection)
                        Button(space ? "存整个场景" : "存整个画板") { saving = SaveTask(wholeSketch: true) }
                            .disabled(!editor.hasTemplateContent)
                    }
                    .controlSize(.small)
                    Text("单击缩略图\(space ? "放进场景" : "插入")；右上角 ⋯ 可收藏、编辑、移动分类、重命名、删除。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                let favs = store.favoriteTemplates.filter { !space || $0.isSpace }
                if !favs.isEmpty {
                    section("★ 收藏", favs)
                }
                ForEach(store.categories(space: space), id: \.self) { cat in
                    let items = store.templates(in: cat, space: space)
                    if !items.isEmpty { section(cat, items) }
                }
            }
            .padding(12)
        }
        .sheet(item: $saving) { task in
            SaveTemplateSheet(editor: editor, wholeSketch: task.wholeSketch)
        }
        .alert(alertTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField(namingPlaceholder, text: $nameText)
            Button("确定") { commitNaming() }
            Button("取消", role: .cancel) { naming = nil }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { task in
            switch task {
            case .delete(let t):
                Button("删除模板", role: .destructive) { store.delete(t) }
            case .replace(let t):
                Button("替换") { replace(t) }
            case .reset(let t):
                Button("恢复默认", role: .destructive) { store.resetBuiltin(t) }
            }
            Button("取消", role: .cancel) {}
        } message: { task in
            switch task {
            case .delete: Text("模板文件会被删除，无法撤销。已经插入到画板里的内容不受影响。")
            case .replace: Text("模板的内容会被替换为\(space ? "当前场景" : "当前画板")中所选的对象（自动包含它们依赖的\(space ? "对象" : "点和线")），无法撤销。")
            case .reset: Text("你对这个内置模板做的修改（内容和名字）会被丢弃。")
            }
        }
    }

    // MARK: 命名 / 确认

    private var alertTitle: String {
        switch naming {
        case .rename?: return "重命名模板"
        case .newCategory?: return "移动到新分类"
        case nil: return ""
        }
    }

    private var namingPlaceholder: String {
        if case .newCategory? = naming { return "分类名称" }
        return "模板名称"
    }

    private var confirmTitle: String {
        switch confirm {
        case .delete(let t)?: return "删除模板“\(t.name)”？"
        case .replace(let t)?: return "用所选内容替换模板“\(t.name)”？"
        case .reset(let t)?: return "把“\(t.name)”恢复为默认？"
        case nil: return ""
        }
    }

    private func commitNaming() {
        let text = nameText.trimmingCharacters(in: .whitespaces)
        switch naming {
        case .rename(let t)?:
            store.rename(t, to: text.isEmpty ? "未命名模板" : text)
        case .newCategory(let t)?:
            if !text.isEmpty { store.move(t, to: text) }
        case nil:
            break
        }
        naming = nil
    }

    private func replace(_ t: SketchTemplate) {
        do {
            try store.replaceContent(of: t, with: editor.makeTemplate(name: t.name, wholeSketch: false, category: t.category))
            editor.status.message = "已用所选内容更新模板“\(t.name)”"
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    // MARK: 菜单

    @ViewBuilder
    private func menuItems(_ t: SketchTemplate) -> some View {
        let builtin = store.isBuiltin(t)
        Button(space ? "放进场景" : "插入到画板") { editor.insertTemplate(t) }
        Button(store.isFavorite(t) ? "取消收藏" : "收藏") { store.toggleFavorite(t) }
        Divider()
        Button("编辑模板…") { store.openForEditing(t) }
        Button("用所选内容替换…") { confirm = .replace(t) }
            .disabled(!editor.hasTemplateSelection || t.isSpace != space)
        Button("重命名…") { nameText = t.name; naming = .rename(t) }
        if !builtin {
            Menu("移动到分类") {
                ForEach(store.categories(space: t.isSpace).filter { $0 != t.category }, id: \.self) { cat in
                    Button(cat) { store.move(t, to: cat) }
                }
                Divider()
                Button("新建分类…") { nameText = ""; naming = .newCategory(t) }
            }
        }
        Button("复制") { _ = try? store.duplicate(t) }
        if !builtin {
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([store.url(for: t)]) }
            Divider()
            Button("删除模板…", role: .destructive) { confirm = .delete(t) }
        } else if store.isModified(t) {
            Divider()
            Button("恢复默认…") { confirm = .reset(t) }
        }
    }

    // MARK: 分区

    @ViewBuilder
    private func section(_ title: String, _ items: [SketchTemplate]) -> some View {
        let isCollapsed = collapsed.contains(title)
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { toggle(title) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .foregroundStyle(.secondary)
                Text(title).font(.headline)
                Text("\(items.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "展开" : "折叠")
        if !isCollapsed {
            if items.contains(where: { $0.objects.contains { $0.kind == .solid } }) {
                SolidKeepShapeToggle(settings: editor.settings)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items) { t in
                    TemplateCell(template: t, image: store.thumbnail(for: t),
                                 modified: store.isBuiltin(t) && store.isModified(t),
                                 custom: !store.isBuiltin(t),
                                 space: t.isSpace && !space,
                                 favorite: store.isFavorite(t),
                                 insert: { editor.insertTemplate(t) },
                                 toggleFavorite: { store.toggleFavorite(t) }) {
                        menuItems(t)
                    }
                    .contextMenu { menuItems(t) }
                }
            }
        }
    }
}

/// 插入的立体图形是否保形
private struct SolidKeepShapeToggle: View {
    @ObservedObject var settings: SettingsStore
    var body: some View {
        Toggle("插入的立体图形保形", isOn: $settings.value.solidKeepsShape)
            .toggleStyle(.checkbox).controlSize(.small)
            .help("勾上后拖动只改大小，不变斜、不变形；插入之后也能在右键或属性里改")
    }
}

private struct TemplateCell<MenuContent: View>: View {
    let template: SketchTemplate
    let image: NSImage
    var modified = false
    var custom = false
    /// 二维画板里标出三维的模板
    var space = false
    var favorite = false
    let insert: () -> Void
    let toggleFavorite: () -> Void
    @ViewBuilder let menu: () -> MenuContent
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 5) {
            Button(action: insert) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(1.5, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(hovering ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: hovering ? 2 : 1)
                    )
            }
            .buttonStyle(.plain)
            .help(space ? "单击把“\(template.name)”作为一张三维图放进来" : "单击插入“\(template.name)”")
            .overlay(alignment: .bottomTrailing) {
                if space {
                    Text("三维").font(.system(size: 9)).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 3))
                        .padding(5)
                }
            }
            .overlay(alignment: .topLeading) {
                Button(action: toggleFavorite) {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .font(.system(size: 13))
                        .foregroundStyle(favorite ? Color.yellow : Color.secondary)
                        .shadow(color: .black.opacity(0.25), radius: 1)
                }
                .buttonStyle(.plain)
                .padding(5)
                .opacity(favorite || hovering ? 1 : 0)
                .help(favorite ? "取消收藏" : "收藏")
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    menu()
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 15))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(4)
                .opacity(hovering ? 1 : 0.55)
                .help("收藏、编辑、移动分类、重命名、删除…")
            }
            HStack(spacing: 3) {
                Text(template.name)
                    .font(.caption)
                    .lineLimit(1)
                if modified { badge("已修改") }
                if custom { badge("自定义") }
            }
        }
        .onHover { hovering = $0 }
    }

    private func badge(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 9))
            .padding(.horizontal, 3)
            .background(Color.accentColor.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
    }
}
