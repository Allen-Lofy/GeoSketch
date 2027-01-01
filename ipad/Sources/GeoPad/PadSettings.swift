import SwiftUI
import UIKit
import GeoKernel

/// iPad 的设置：工作区（常用栏放哪些工具、怎么合并成组）、吸附、公式输入。
/// 和电脑上不同，这里改了马上生效，不用点“保存”
struct PadSettingsView: View {
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRestore = false
    @State private var path: [String] = []
    private static let stylePage = "\u{0}样式"

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    ForEach(workspaces.all) { w in
                        HStack(spacing: 12) {
                            Button { workspaces.currentID = w.id } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                        .opacity(w.id == workspaces.currentID ? 1 : 0)
                                    Text(w.name).foregroundStyle(Color.primary)
                                    if workspaces.state.isModified(w.id) { Text("已改").font(.caption).foregroundStyle(.secondary) }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Button("编辑") { path.append(w.id) }.buttonStyle(.borderless)
                        }
                    }
                    Button("新建工作区") {
                        var id = ""
                        let cur = workspaces.current
                        workspaces.change { id = $0.create(name: cur.name + " 副本", tools: cur.tools, sections: cur.sections) }
                        workspaces.currentID = id
                        path.append(id)
                    }
                    Button("恢复自带工作区…") { confirmRestore = true }.disabled(!workspaces.state.builtinsChanged)
                } header: {
                    Text("工作区")
                } footer: {
                    Text("左边常用栏的每一格是一组：点一下用，点两下或长按换成同组的其他工具。在“编辑”里拖动图标来合并、拆分、隐藏。")
                }

                Section {
                    LabeledContent("吸附范围") {
                        HStack {
                            Slider(value: $settings.value.snapStrength, in: AppSettings.strengthRange, step: 0.25).frame(width: 200)
                            Text(String(format: "%.2g 倍", settings.value.snapStrength)).monospacedDigit().frame(width: 52, alignment: .trailing)
                        }
                    }
                    Toggle("吸到线、圆和交点上", isOn: $settings.value.snapAttach)
                    Toggle("吸到网格", isOn: $settings.value.snapGrid)
                    Toggle("吸到坐标轴", isOn: $settings.value.snapAxes)
                    Toggle("和别的点水平、竖直对齐", isOn: $settings.value.snapAlign)
                    Toggle("中点、垂足、三角形的心", isOn: $settings.value.smartSnap)
                    Toggle("吸上以后保持关系", isOn: $settings.value.smartRelations)
                } header: {
                    Text("吸附")
                } footer: {
                    Text("用放大镜瞄准时范围会自动缩小。作图时按住左下角的“不吸附”可以临时关掉。")
                }

                Section {
                    NavigationLink(value: Self.stylePage) { LabeledContent("样式", value: settings.value.style(settings.value.newLook)?.name ?? "") }
                } footer: { Text("线宽、点、颜色、填充的整套搭配。自带四套，可以改，也可以自己建。") }

                Section("画板与导出") {
                    Picker("二维标尺", selection: $settings.value.rulerUnit) {
                        ForEach(RulerUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Stepper(String(format: "每个数学单位 %.1f mm", settings.value.mmPerUnit), value: $settings.value.mmPerUnit, in: 0.1...100, step: 0.1)
                    Toggle("限制三维下方视角（俯仰角不低于 0°）", isOn: $settings.value.limitLowerView)
                }
                Section("标签") {
                    Picker("字的粗细", selection: $settings.value.textWeight) { ForEach(TextWeight.allCases, id: \.self) { Text($0.title).tag($0) } }
                }
                Section("公式输入") {
                    Toggle("可视化编辑", isOn: $settings.value.visualFormula)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            // 文稿窗口的“返回文稿列表”会跟到弹出的设置里来，这里不要
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .navigationDestination(for: String.self) { id in
                if id == Self.stylePage { StylePane(settings: settings).navigationTitle("样式").navigationBarTitleDisplayMode(.inline) } else { PadWorkspaceEditor(id: id) }
            }
            .onAppear { if StyleNavigation.shared.focus != nil { path = [Self.stylePage] } }
            .confirmationDialog("恢复自带工作区？", isPresented: $confirmRestore) {
                Button("恢复", role: .destructive) { workspaces.change { $0.restoreBuiltins() } }
            } message: {
                Text("自带工作区的改名、增减工具和删除都会还原；自己新建的工作区不受影响。")
            }
        }
    }
}

/// 一个工作区的分栏、分组：拖动图标。用的是电脑版同一个编辑器
private struct PadWorkspaceEditor: View {
    let id: String
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        if let w = workspaces.state[id] {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("工作区名称", text: Binding(get: { w.name }, set: { n in
                        let name = n.trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty { workspaces.change { $0.update(id) { $0.name = name } } }
                    }))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    if id == workspaces.currentID {
                        Text("正在用").foregroundStyle(.secondary)
                    } else {
                        Button("用这个") { workspaces.currentID = id }
                    }
                    Spacer()
                    Button("删除", role: .destructive) { confirmDelete = true }.disabled(workspaces.all.count < 2)
                }
                SectionEditor(store: workspaces, workspaceID: id)
                Text("拖到图标前面插入，拖到 + 另起一组，拖到右边“未用的工具”隐藏。改了马上生效。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
            .navigationTitle(w.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("删除“\(w.name)”？", isPresented: $confirmDelete) {
                Button("删除", role: .destructive) {
                    workspaces.change { $0.delete(id) }
                    dismiss()
                }
            }
        } else {
            ContentUnavailableView("这个工作区已经删除", systemImage: "square.dashed")
        }
    }
}
