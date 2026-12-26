// 插件程序在网页里运行、选文件、存文件。真正的活在 site/plugin.js：内核把要做的事排好，state.pluginAsk 加一，网页来取
import AppKit
import GeoKernel

struct PluginAsk: Codable {
    var job: PluginHost.Job?
    /// 要选的文件的扩展名
    var types: [String]?
}

extension PluginHost {
    static var asks: [PluginAsk] = []
    static var askCount = 0
    static var picked: ((String, Data) -> Void)?

    private static func ask(_ a: PluginAsk) { asks.append(a); askCount += 1; app.uiDirty = true }
    static func platformRun(_ j: Job) { ask(.init(job: j)) }
    static func pick(_ types: [String], _ done: @escaping (String, Data) -> Void) { picked = done; ask(.init(types: types)) }
    static func save(_ name: String, _ data: Data) -> Bool { app.download(name, "application/octet-stream", data); return true }
}

/// 运行之前填参数（对应 Mac 版 PluginRunSheet）
@MainActor
func pluginRunSheet(_ id: String, _ c: Plugin.Command, _ file: PluginInput.File?, _ e: EditorModel, close: @escaping () -> Void) -> SheetModel {
    let store = PluginStore.shared
    var bad: [String: String] = [:]
    let m = SheetModel(id, c.name, close: close, build: { p in
        if !c.help.isEmpty { p.caption(c.help) }
        if let file { p.text("文件", file.name) }
        for q in c.params {
            let v = store.value(c.id, q)
            if q.kind == .choice {
                let o = q.options ?? []
                p.picker(q.shownTitle, o.map(\.title), o.firstIndex { $0.value == v } ?? 0) { _ = store.setValue(c, q, o[$0].value) }
            } else { p.field(q.shownTitle, v, live: true) { bad[q.name] = store.setValue(c, q, $0); app.uiDirty = true } }
            if let b = bad[q.name] { p.warn(b) }
        }
    }, enabled: { bad.isEmpty }, ok: { close(); e.runPlugin(c, file: file, asked: true) })
    switch c.kind {
    case .draw: m.okTitle = "运行"
    case .save: m.okTitle = "导出"
    case .open: m.okTitle = "导入"
    }
    return m
}

/// 写自己的程序（对应 Mac 版 PluginCodeSheet）
@MainActor
func pluginCodeSheet(_ id: String, _ c: Plugin.Command?, _ e: EditorModel, close: @escaping () -> Void) -> SheetModel {
    var code = c?.code ?? PluginGuide.sample, last = c.flatMap { PluginStore.shared.problems[$0.id] }
    var wrong: String? { Plugin.Command(code: code).problem }
    func save(run: Bool) {
        guard let made = e.saveMyCommand(c?.id, code: code).command else { return }
        close()
        if run { e.runPlugin(made) }
    }
    let m = SheetModel(id, c.map { "修改“\($0.name)”" } ?? "新建命令", wide: true, close: close, build: { p in
        p.caption("用 JavaScript 写。不会写也没关系：把说明拷贝给 AI，告诉它你想要什么，再把它写的程序粘贴到这里。")
        p.area(code, lines: 18) { code = $0; last = nil; app.uiDirty = true }
        if let w = wrong ?? last { p.warn(w) }
        p.buttons([("拷贝给 AI 的说明", { app.copyText = PluginGuide.text; e.status.message = "说明已拷贝，发给 AI 就行" }), ("只存储", { save(run: false) })])
    }, enabled: { wrong == nil }, ok: { save(run: true) })
    m.okTitle = "存储并运行"
    return m
}
