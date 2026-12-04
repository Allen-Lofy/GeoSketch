import Foundation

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
