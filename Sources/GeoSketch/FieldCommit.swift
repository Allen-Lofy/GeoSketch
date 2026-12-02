import SwiftUI

/// 正在编辑、还没生效的输入框。
/// 点画布、执行命令之前先让它生效：等它失去焦点再生效就晚了——那时选中的对象已经换了，
/// 或者拖动已经记下了旧的画板
@MainActor
enum FieldCommit {
    private static var active: (id: UUID, commit: () -> Void)?

    static func begin(_ id: UUID, _ commit: @escaping () -> Void) { active = (id, commit) }
    static func end(_ id: UUID) { if active?.id == id { active = nil } }
    static func isActive(_ id: UUID) -> Bool { active?.id == id }
    static func flush() {
        let a = active
        active = nil
        a?.commit()
    }
}

/// 对象的名称：回车、点画布、点别处、换选别的对象都会生效；Esc 放弃
struct NameField: View {
    @ObservedObject var editor: EditorModel
    let object: GeoObjectName
    @State private var text = ""
    @State private var token = UUID()
    @FocusState private var focused: Bool

    struct GeoObjectName: Equatable { let id: UUID; let name: String }

    var body: some View {
        TextField("名称", text: $text)
            .focused($focused)
            .onAppear { text = object.name }
            .onChange(of: object.name) { _, n in text = n }
            .onChange(of: text) { _, t in
                if t != object.name { FieldCommit.begin(token, commit) } else { FieldCommit.end(token) }
            }
            .onChange(of: focused) { _, f in if !f { commit() } }
            .onSubmit { commit(); editor.focusCanvas() }
            .onExitCommand { text = object.name; editor.focusCanvas() }
            .onDisappear { FieldCommit.end(token) }
    }

    private func commit() {
        FieldCommit.end(token)
        guard text != object.name else { return }
        if !editor.rename(object.id, to: text) { text = object.name }
    }
}
