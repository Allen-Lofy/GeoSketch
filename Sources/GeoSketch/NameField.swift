import SwiftUI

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
            #if os(macOS)
            .onExitCommand { text = object.name; editor.focusCanvas() }
            #endif
            .onDisappear { FieldCommit.end(token) }
    }

    private func commit() {
        FieldCommit.end(token)
        guard text != object.name else { return }
        if !editor.rename(object.id, to: text) { text = object.name }
    }
}
