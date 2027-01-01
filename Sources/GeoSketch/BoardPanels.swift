import SwiftUI

/// 画布四周的东西怎么摆：“构造”“变换”浮窗、输入区和右侧栏的宽度、只看画布。
/// 所有画板共用一份。位置和宽度一直记着；浮窗开没开、只看画布，关掉软件就忘了。Mac、网页共用
@MainActor
final class BoardPanels: ObservableObject {
    static let shared = BoardPanels()
    static let key = "boardPanels"

    struct Saved: Codable, Equatable {
        /// 开着的浮窗（菜单的名字），后面的盖在前面的上面
        var open: [String] = []
        /// 浮窗放在哪：占“画布减去浮窗”的几分之几，窗口变大变小都不会跑出去
        var spots: [String: CGPoint] = [:]
        var input = BoardPanels.inputWidth.ideal
        var side = BoardPanels.sideWidth.ideal
        var bare = false
    }
    struct Range { var min, ideal, max: CGFloat }
    nonisolated static let inputWidth = Range(min: 240, ideal: 288, max: 520)
    nonisolated static let sideWidth = Range(min: 250, ideal: 290, max: 420)
    /// 拉宽两边时至少给画布留这么多；打开输入区后画布比 cozy 还窄，就先收起右侧栏
    nonisolated static let canvasMin: CGFloat = 400, cozy: CGFloat = 560

    @Published private(set) var value: Saved
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = Self.read(defaults)
    }
    private static func read(_ d: UserDefaults) -> Saved {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }
    /// 别的标签页（网页版各是一个网页）改过之后重新读
    func reload() { let v = Self.read(defaults); if v != value { value = v } }
    private func set(_ body: (inout Saved) -> Void) {
        var v = value
        body(&v)
        guard v != value else { return }
        value = v
        if let d = try? JSONEncoder().encode(v) { defaults.set(d, forKey: Self.key) }
    }

    /// 软件刚打开：上次开着的浮窗不再自动出来
    func start() { set { $0.open = []; $0.bare = false } }

    // MARK: 只看画布

    var bare: Bool { value.bare }
    func toggleBare() { set { $0.bare.toggle() } }

    // MARK: 浮窗

    func isOpen(_ menu: String) -> Bool { value.open.contains(menu) }
    func toggle(_ menu: String) { set { if let i = $0.open.firstIndex(of: menu) { $0.open.remove(at: i) } else { $0.open.append(menu) } } }

    /// 没拖过的：构造在画布顶上正中，变换在底下正中，两条一起开也不叠
    func spot(_ menu: String) -> CGPoint { value.spots[menu] ?? CGPoint(x: 0.5, y: menu == Tool.menus[0].title ? 0 : 1) }
    /// 左上角在哪（canvas、bar 是大小）
    func origin(_ menu: String, canvas: CGSize, bar: CGSize) -> CGPoint {
        let s = spot(menu), room = Self.room(canvas, bar)
        return CGPoint(x: Self.edge + (s.x * room.width).rounded(), y: Self.edge + (s.y * room.height).rounded())
    }
    /// 拖到左上角是 p 的地方松手
    func put(_ menu: String, at p: CGPoint, canvas: CGSize, bar: CGSize) {
        let room = Self.room(canvas, bar)
        func part(_ v: CGFloat, _ all: CGFloat) -> CGFloat { all > 0 ? min(1, max(0, (v - Self.edge) / all)) : 0 }
        set {
            $0.spots[menu] = CGPoint(x: part(p.x, room.width), y: part(p.y, room.height))
            // 刚拖过的盖在上面
            if let i = $0.open.firstIndex(of: menu) { $0.open.append($0.open.remove(at: i)) }
        }
    }
    nonisolated static let edge: CGFloat = 8
    private static func room(_ c: CGSize, _ b: CGSize) -> CGSize { CGSize(width: max(0, c.width - b.width - 2 * edge), height: max(0, c.height - b.height - 2 * edge)) }

    /// 一排放不下时折行：一行最多 fit 个工具，每行里还是一段一段的
    nonisolated static func rows<T>(_ groups: [[T]], fit: Int) -> [[[T]]] {
        let all = groups.reduce(0) { $0 + $1.count }
        guard all > fit, fit > 0 else { return [groups] }
        // 每行差不多长，不要最后一行孤零零一个
        let lines = (all + fit - 1) / fit, size = (all + lines - 1) / lines
        var out: [[[T]]] = [[]], n = 0
        for g in groups {
            for (i, t) in g.enumerated() {
                if n == size { out.append([]); n = 0 }
                if i == 0 || n == 0 { out[out.count - 1].append([]) }
                out[out.count - 1][out[out.count - 1].count - 1].append(t)
                n += 1
            }
        }
        return out
    }

    // MARK: 宽度

    /// room：输入区和画布一共有多宽
    func input(in room: CGFloat) -> CGFloat { min(value.input, max(Self.inputWidth.min, room - Self.canvasMin)) }
    func setInput(_ w: CGFloat) { set { $0.input = min(Self.inputWidth.max, max(Self.inputWidth.min, w.rounded())) } }
    func setSide(_ w: CGFloat) { set { $0.side = min(Self.sideWidth.max, max(Self.sideWidth.min, w.rounded())) } }
}
