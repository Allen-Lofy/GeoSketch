import SwiftUI
import UniformTypeIdentifiers

/// 管理工具栏：平时工具栏改不了，进了这里才能拖动换位置、点 − 去掉、从“全部工具”里拖进来。
/// 二维、三维工具栏共用；规矩（哪些固定、怎么搬）在 WorkspaceStore。网页版在 manage.js
struct ManagedPalette: View {
    let space: Bool, single: Bool, names: Bool
    let tell: (String) -> Void
    @ObservedObject private var store = WorkspaceStore.shared
    /// 正拖到哪一格的哪边
    @State private var mark: Mark?
    struct Mark: Equatable { var key: String, after: Bool }

    private var board: ToolWorkspace { space ? store.state.spaceBar : store.current }

    var body: some View {
        let w = board, secs = w.layout(single: single), fixed = w.fixedSections > 0 ? secs.count - 1 : 0
        let side = CGSize(width: names ? 52 : 34, height: names ? 46 : 34)
        let columns = Array(repeating: GridItem(.fixed(side.width), spacing: names ? 2 : 4), count: single ? 1 : 2)
        ScrollViewReader { scroll in
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(secs.enumerated()), id: \.offset) { si, sec in
                    if si > 0 { Divider().padding(.horizontal, 10).padding(.top, 2) }
                    if si == fixed, fixed > 0 { Text("自选").font(.system(size: 10)).foregroundStyle(.secondary) }
                    LazyVGrid(columns: columns, spacing: names ? 1 : 4) {
                        ForEach(sec.groups, id: \.self) { g in
                            if si < fixed { face(g, side).opacity(0.38).contentShape(Rectangle()).onTapGesture { tell("标准模式固定这一格。想挪它，点“另存一套”") }.help("标准模式固定这一格") }
                            else { cell(g, side) }
                        }
                        if si >= fixed { slot(si == secs.count - 1 ? nil : si, side) }
                    }
                }
            }
            .padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .top)
            .id("all")
        }
        // 窗口矮时“自选”在最下面看不见，先滚过去
        .onAppear { if fixed > 0 { DispatchQueue.main.async { scroll.scrollTo("all", anchor: .bottom) } } }
        }
        .frame(maxHeight: .infinity)
        .onDrop(of: [.plainText], delegate: PaletteDrop(enter: { _ in }, leave: {}, drop: { raws, _ in put(raws, .end(section: nil)) }))
    }

    private func title(_ raw: String) -> String { space ? SpaceTool(rawValue: raw)?.title ?? "？" : Tool(rawValue: raw)?.shortName ?? "？" }
    private func title(of g: [String]) -> String { g.map(title).joined(separator: "、") }

    @ViewBuilder static func icon(_ raw: String, space: Bool) -> some View {
        if space { if let t = SpaceTool(rawValue: raw) { SpaceToolIcon(tool: t) } else { Text("?") } }
        else if let t = Tool(rawValue: raw) { ToolIcon(tool: t) } else { Text("?") }
    }

    private func face(_ g: [String], _ side: CGSize) -> some View {
        VStack(spacing: 3) {
            Self.icon(g[0], space: space).frame(width: 22, height: 22)
            if names { Text(title(g[0])).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(width: side.width, height: side.height)
        .overlay(alignment: .bottomTrailing) {
            if g.count > 1 {
                Path { p in p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 0, y: 5)); p.closeSubpath() }
                    .fill(Color.secondary).frame(width: 5, height: 5).padding(3)
            }
        }
    }

    private func cell(_ g: [String], _ side: CGSize) -> some View {
        let key = g[0], locked = g.contains(Tool.select.rawValue)
        return face(g, side)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.10)))
            .overlay(alignment: .topTrailing) {
                if !locked {
                    Button { if store.remove(g, space: space) { tell("去掉了“\(title(of: g))”，点“撤销”可以放回来") } } label: {
                        Image(systemName: "minus.circle.fill").font(.system(size: 13)).symbolRenderingMode(.palette).foregroundStyle(.white, .red).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).offset(x: 3, y: -3).help("去掉“\(title(of: g))”").accessibilityLabel("去掉“\(title(of: g))”")
                }
            }
            .overlay(alignment: single ? (mark?.after == true ? .bottom : .top) : (mark?.after == true ? .trailing : .leading)) {
                if mark?.key == key {
                    Capsule().fill(Color.accentColor).frame(width: single ? side.width : 3, height: single ? 3 : side.height).offset(x: single ? 0 : mark!.after ? 3 : -3, y: single ? (mark!.after ? 3 : -3) : 0)
                }
            }
            .contentShape(Rectangle())
            .help(title(of: g))
            .onDrag { PaletteDrop.provider(g) } preview: { Self.icon(key, space: space).frame(width: 24, height: 24).padding(6) }
            .onDrop(of: [.plainText], delegate: PaletteDrop(
                enter: { p in mark = Mark(key: key, after: after(p, side)) },
                leave: { if mark?.key == key { mark = nil } },
                drop: { raws, p in put(raws, after(p, side) ? .after(key) : .before(key)) }))
            .contextMenu { menu(g, locked) }
    }
    private func after(_ p: CGPoint, _ side: CGSize) -> Bool { single ? p.y > side.height / 2 : p.x > side.width / 2 }

    /// 一栏最后的空格：拖到这里放在这一栏的最后
    private func slot(_ section: Int?, _ side: CGSize) -> some View {
        let key = "+\(section ?? -1)", on = mark?.key == key
        return RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Color.accentColor : .secondary.opacity(0.5), style: StrokeStyle(lineWidth: on ? 2 : 1, dash: on ? [] : [4, 3]))
            .overlay { Image(systemName: "plus").font(.system(size: 11)).foregroundStyle(.secondary) }
            .frame(width: side.width, height: 24).contentShape(Rectangle())
            .help("拖到这里，放在这一栏的最后")
            .onDrop(of: [.plainText], delegate: PaletteDrop(enter: { _ in mark = Mark(key: key, after: false) }, leave: { if mark?.key == key { mark = nil } },
                                                           drop: { raws, _ in put(raws, .end(section: section)) }))
    }

    private func put(_ raws: [String], _ spot: WorkspaceStore.Spot) {
        mark = nil
        if !store.move(raws, to: spot, space: space), raws.contains(where: board.isFixed) { tell("“\(title(of: raws))”已经在标准模式固定的部分里了") }
    }

    /// 不用拖也能排
    @ViewBuilder private func menu(_ g: [String], _ locked: Bool) -> some View {
        let cols = single ? 1 : 2
        Button("上移") { store.step(g, by: -cols, space: space) }
        Button("下移") { store.step(g, by: cols, space: space) }
        if !single {
            Button("左移") { store.step(g, by: -1, space: space) }
            Button("右移") { store.step(g, by: 1, space: space) }
        }
        if !locked {
            Divider()
            if let before = store.cell(before: g, space: space) { Button("和前面的“\(title(before[0]))”收成一格") { store.move(g, to: .join(before[0]), space: space) } }
            if g.count > 1 {
                Button("拆开，一个工具一格") { store.split(g, space: space) }
                Menu("只去掉一个") { ForEach(g, id: \.self) { t in Button(title(t)) { store.remove([t], space: space) } } }
            }
            Button("去掉这一格") { store.remove(g, space: space) }
        }
    }
}

/// 拖的是哪一格。拖的时候就在这个程序里，直接记着，不用等系统把文字传过来
struct PaletteDrop: DropDelegate {
    let enter: (CGPoint) -> Void
    let leave: () -> Void
    let drop: ([String], CGPoint) -> Void
    @MainActor private static var raws: [String] = []

    @MainActor static func provider(_ g: [String]) -> NSItemProvider {
        raws = g
        return NSItemProvider(object: g.joined(separator: ",") as NSString)
    }
    func validateDrop(info: DropInfo) -> Bool { MainActor.assumeIsolated { !Self.raws.isEmpty } }
    func dropEntered(info: DropInfo) { enter(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? { enter(info.location); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { leave() }
    func performDrop(info: DropInfo) -> Bool {
        leave()
        return MainActor.assumeIsolated {
            let g = Self.raws
            Self.raws = []
            drop(g, info.location)
            return !g.isEmpty
        }
    }
}

/// 管理工具栏时画布上方的一条：怎么弄、恢复原样、撤销、完成
struct ManageBar: View {
    let space: Bool
    let tell: (String) -> Void
    @ObservedObject private var store = WorkspaceStore.shared

    var body: some View {
        let w = space ? store.state.spaceBar : store.current, fixed = w.fixedSections > 0
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("管理工具栏").font(.system(size: 13, weight: .semibold)).fixedSize()
                ViewThatFits(in: .horizontal) {
                    Text(fixed ? "标准模式上面的部分固定，最下面的“自选”随便改" : space ? "拖动换位置，点 − 去掉" : "拖动换位置，点 − 去掉，从“全部工具”里拖进来").fixedSize()
                    Text(fixed ? "只能改“自选”" : "拖动换位置，点 − 去掉").fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
                if fixed { Button("另存一套") { tell("另存成“\(store.duplicateCurrent())”了，现在哪一格都能改") }.help("以现在这套为底另建一套，想怎么排都行") }
                Button("恢复原样") { store.restoreCurrent(space: space) }.disabled(!store.canRestoreCurrent(space: space))
                    .help(w.builtin || space ? "回到自带的样子" : "回到开始管理之前的样子")
                Button("撤销") { store.undoManaging() }.disabled(!store.canUndo)
                Button("完成") { store.endManaging() }.buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
            }
            if space { pool(w) }
        }
        .frame(maxWidth: space ? 560 : nil)
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .padding(.horizontal, 10).padding(.top, 8)
    }

    /// 三维工具没有“全部工具”面板：没放进来的列在这里
    @ViewBuilder private func pool(_ w: ToolWorkspace) -> some View {
        let rest = w.available.filter { !w.tools.contains($0.id) && $0.id != Tool.select.rawValue }
        if !rest.isEmpty {
            FlowLayout(spacing: 4) {
                Text("没放进来的").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 7)
                ForEach(rest, id: \.id) { t in
                    Button { store.move([t.id], to: .end(section: nil), space: true) } label: {
                        ManagedPalette.icon(t.id, space: true).frame(width: 20, height: 20).padding(5).background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("把“\(t.title)”放进工具栏").onDrag { PaletteDrop.provider([t.id]) }
                }
            }
        }
    }
}
