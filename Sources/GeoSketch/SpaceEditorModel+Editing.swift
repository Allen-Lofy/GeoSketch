import SwiftUI
import GeoKernel

extension SpaceEditorModel {
    func edit(_ ids: Set<UUID>, action: String, _ body: (inout SpaceObject) -> Void) {
        perform(action) { s in
            for i in s.objects.indices where ids.contains(s.objects[i].id) { body(&s.objects[i]) }
        }
    }

    func styleBinding<T: Equatable>(_ key: WritableKeyPath<Style, T>, fallback: T, action: String) -> Binding<T> {
        Binding(get: { [weak self] in self?.selectedObjects.first?.style[keyPath: key] ?? fallback },
                set: { [weak self] value in
            guard let self else { return }
            self.edit(self.selection, action: action) { $0.style[keyPath: key] = value }
        })
    }

    func setHidden(_ id: UUID, _ hidden: Bool) {
        edit([id], action: hidden ? "隐藏" : "显示") { $0.hidden = hidden }
        if hidden && hover == id { hover = nil }
    }

    @discardableResult
    func rename(_ id: UUID, to raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let old = object(id)?.name, name != old, !name.isEmpty else { return false }
        guard !scene.objects.contains(where: { $0.name == name }) else {
            status.message = "名字“\(name)”已使用"
            return false
        }
        perform("重命名") { s in
            for i in s.objects.indices {
                if s.objects[i].id == id { s.objects[i].name = name }
                if !old.isEmpty { s.objects[i].renameReferences([old: name]) }
            }
        }
        return true
    }

    @discardableResult
    func setPointCoordinates(_ id: UUID, x: String, y: String, z: String) -> Bool {
        guard let o = object(id), case .point = o.definition, !o.locked else { return false }
        do {
            for source in [x, y, z] { _ = try ExprParser.parse(source) }
        } catch {
            status.message = "\(error)"
            return false
        }
        edit([id], action: "修改坐标") { $0.definition = .point(x: x, y: y, z: z) }
        return true
    }

    /// 这个角能不能改度数；图形里没有能动的点时不给输入框
    func canEditAngle(_ id: UUID) -> Bool { SpaceAngleEdit.canEdit(scene, id) }

    @discardableResult
    func setAngle(_ id: UUID, to degrees: Double) -> Bool {
        var s = scene
        do {
            let moved = try SpaceAngleEdit.set(&s, id, to: degrees)
            guard !moved.isEmpty else { return true }
            perform("设角度") { $0 = s }
            let names = moved.compactMap { object($0)?.name }.joined(separator: "、")
            status.message = "改成 \(AxesLayoutFormat.format(degrees, decimals: 2))°，动的是 \(names)"
            return true
        } catch {
            status.message = "\(error)"
            return false
        }
    }

    @discardableResult
    func insertSolid(kind: SolidKind, width: Double = 4, depth: Double = 3, height: Double = 3,
                     radius: Double = 2, topRadius: Double = 1, sides: Int = 4, at p: Vec3) -> UUID {
        let spec = SpaceSolidSpec(kind: kind, origin: p, width: width, depth: depth, height: height,
                                  radius: radius, topRadius: topRadius, sides: sides)
        activeSheet = nil
        let id = create(.solid(spec), action: "插入立体图形")
        // 插好一个立体后回到选择工具：一般接着要在立体上作图，再点画布不该又弹出插入窗口
        tool = .select
        selection = [id]
        return id
    }

    func editSolid(_ id: UUID, action: String = "修改立体图形", _ body: (inout SpaceSolidSpec) -> Void) {
        edit([id], action: action) { o in
            guard case .solid(var spec) = o.definition else { return }
            body(&spec)
            o.definition = .solid(spec)
        }
    }

    func commitLabelEdit(_ req: LabelEditRequest, text: String, fontSize: Double) {
        editRequest = nil
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch req.target {
        case .axisText: break   // 只有二维画板用
        case .newText(let p):
            guard !value.isEmpty else { return }
            create(.text(x: p.x, y: p.y), action: "新建文本",
                   label: LabelSpec(text: value, offset: .zero, fontSize: fontSize))
        case .object(let id):
            if value.isEmpty, object(id)?.definition.kind == .text {
                selection = [id]
                deleteSelection()
            } else {
                edit([id], action: "编辑标注") {
                    $0.label.text = value.isEmpty ? nil : value
                    $0.label.fontSize = fontSize
                    $0.label.visible = true
                }
            }
        }
    }

    // MARK: - 删除向下找子对象，复制向上补足依赖

    private func relatedObjects(descendants: Bool) -> Set<UUID> {
        let s = scene
        var links: [UUID: Set<UUID>] = [:]
        for o in s.objects {
            for p in o.parents(in: s, includeLabel: !descendants) {
                if descendants { links[p, default: []].insert(o.id) }
                else { links[o.id, default: []].insert(p) }
            }
        }
        var ids = selection, work = Array(ids)
        while let id = work.popLast() {
            for next in links[id] ?? [] where ids.insert(next).inserted { work.append(next) }
        }
        return ids
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        cancelSession()
        let ids = relatedObjects(descendants: true), shown = solidsBehindNets(ids)
        perform("删除") { s in
            s.objects.removeAll { ids.contains($0.id) }
            for i in s.objects.indices where shown.contains(s.objects[i].id) { s.objects[i].hidden = false }
        }
        selection = []
    }

    /// 拷贝时画出来的样子：选中了就只有所选的（不带坐标轴、网格），什么都没选是整个场景
    var picked: SpaceScene {
        guard !selection.isEmpty else { return scene }
        var s = scene
        for i in s.objects.indices where !selection.contains(s.objects[i].id) { s.objects[i].hidden = true }
        s.axes.showAxes = false
        s.axes.showGrid = false
        return s
    }

    func copySelection() -> String {
        guard !selection.isEmpty else { return "" }
        let ids = relatedObjects(descendants: false)
        var s = scene
        s.objects.removeAll { !ids.contains($0.id) }
        return ConstructionScript.export(SpaceBoard(scenes: [s]))
    }

    func makeTemplate(name: String, wholeSketch: Bool, category: String) -> SketchTemplate {
        var s = board.scenes[board.current]
        if !wholeSketch {
            let ids = relatedObjects(descendants: false)
            s.objects.removeAll { !ids.contains($0.id) }
            s.motion.removeAll { $0.target.map { !ids.contains($0) } ?? false }
        }
        return SketchTemplate(name: name, category: category, space: s.textRelative(to: viewSize))
    }

    /// 脚本解析时已重新分配编号。粘贴到当前场景，只需对重名对象同步改写表达式。
    @discardableResult
    func paste(_ text: String) -> Bool {
        // 拷贝来的整个场景：加成新场景
        if let f = Clipboard.Fragment(text: text) {
            if let script = f.script { return paste(script) }
            let scenes = SpaceFigure.scenes(in: f, size: viewSize)
            guard !scenes.isEmpty else {
                status.message = "这是二维图形，请粘贴到二维画板"
                return false
            }
            addScenes(scenes)
            status.message = "已粘贴为新场景“\(scene.name)”"
            return true
        }
        do {
            let parsed = try ConstructionScript.parseSpace(text)
            guard parsed.scenes.indices.contains(parsed.current) else { return false }
            let objects = parsed.scenes[parsed.current].objects
            guard !objects.isEmpty else { return false }
            insert(objects, action: "粘贴")
            return true
        } catch {
            status.message = "\(error)"
            return false
        }
    }

    /// 加进当前场景，重名的改名并同步改写表达式
    func insert(_ list: [SpaceObject], motion: [SpaceTrack] = [], action: String) {
        var objects = list
        cancelSession()
        let s = scene
        var used = Set(s.objects.map(\.name)), map: [String: String] = [:]
        var reserved = Set(objects.map(\.name))
        for i in objects.indices {
            let name = objects[i].name
            if used.contains(name) || name.isEmpty {
                let newName = s.nextName(for: objects[i].definition, excluding: reserved)
                if !name.isEmpty { map[name] = newName }
                objects[i].name = newName
                reserved.insert(newName)
            }
            used.insert(objects[i].name)
        }
        for i in objects.indices { objects[i].renameReferences(map) }
        perform(action) { $0.objects += objects; $0.motion += motion }
        selection = Set(objects.map(\.id))
    }
}
