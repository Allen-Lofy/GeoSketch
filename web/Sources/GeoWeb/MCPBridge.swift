// Windows 版的 MCP（GeoSketch.exe --mcp）：工具代码在 GeoMCP，这里接上画图、设置、模板和文件
import AppKit
import SwiftUI
import GeoKernel
import GeoMCP

@_extern(wasm, module: "geo", name: "file") func hostFile(_ p: UnsafePointer<UInt8>?, _ n: Int32) -> Int32

@MainActor
func installMCP() {
    MCPHost.file = { q in String(decoding: takeBytes(withBytes(q, hostFile)), as: UTF8.self) }
    MCPHost.storage = app.templates
    MCPHost.helper = { q in
        // 网页内核只有一个线程
        try MainActor.assumeIsolated { do { return try HelperTool.handle(q, preferences: .init()) } catch let e as HelperTool.Failure { throw MCPHost.Failure(e.message) } }
    }
}

extension WebTemplates: MCPTemplateStorage {}

extension HelperTool {
    /// 改了就写进本地存储，开着的窗口从 storage 事件知道（见 site/app.js）
    @MainActor
    struct Preferences {
        let settings = SettingsStore.shared, shortcuts = ShortcutStore.shared, workspaces = WorkspaceStore.shared
        func publish() {}
    }
    static func pixels(_ png: Data) -> (Int, Int)? { Clipboard.pixelSize(png) }
    static func pdf(_ e: EditorModel) -> Data? { nil }
    static func platform(_ op: String, _ req: [String: Any], _ p: @autoclosure () -> Preferences) throws -> [String: Any] {
        throw Failure(message: "Windows 版还没有这个功能")
    }
}

/// 批量出图用到的三维导出，和 Mac 版同名
@MainActor
enum SpaceExporter {
    static func pngData(_ e: SpaceEditorModel, scale: CGFloat) -> Data? { SpaceWebExporter.pngData(e, scale: scale, opaque: true) }
    static func pdfData(_ e: SpaceEditorModel) -> Data? { nil }
    static func svgData(_ e: SpaceEditorModel) -> Data? { SpaceExportCore.svgData(e) }
    static func tikz(_ e: SpaceEditorModel, factor: Double) -> String? { SpaceExportCore.tikz(e, factor: factor) }
}

func autoreleasepool(_ f: () -> Void) { f() }

extension FigureBatch {
    static func write(_ d: Data, to path: String) throws { do { try mcpWrite(d, to: path) } catch let e as MCPHost.Failure { throw Failure(message: "\(e.text)") } }

    static func cell(_ title: String, _ f: Figure) -> Sheet.Cell? {
        switch f {
        case .flat(let e): return Exporter.prepare(e, opaque: true).map { .init(title: title, size: $0.size, draw: $0.draw) }
        case .space(let e): return SpaceExportCore.prepare(e).map { r, rect in
            .init(title: title, size: rect.size) { c in c.translateBy(x: -rect.minX, y: -rect.minY); r.draw(in: c) } }
        }
    }

    /// 总览图：和 Mac 版一样一格一张，直接把每张图画进去，不经过位图
    enum Sheet {
        struct Cell { var title: String, size: CGSize, draw: (CGContext) -> Void }

        @MainActor static func pages(_ cells: [Cell], perPage: Int) -> [Data] {
            stride(from: 0, to: cells.count, by: perPage).compactMap { page(Array(cells[$0..<min(cells.count, $0 + perPage)]), first: $0 + 1, single: cells.count == 1) }
        }

        @MainActor private static func page(_ cells: [Cell], first: Int, single: Bool) -> Data? {
            let l = SheetLayout(cells.map { [$0.size] }, most: CGSize(width: 620, height: 450))
            let c = CGContext(), line = CGColor(srgbRed: 0.8, green: 0.82, blue: 0.86, alpha: 1), ink = CGColor(srgbRed: 0.1, green: 0.3, blue: 0.75, alpha: 1)
            c.setFillColor(.white)
            c.fill(CGRect(origin: .zero, size: l.size))
            for (i, cell) in cells.enumerated() {
                let r = l.box(i, 0)
                c.text(single ? cell.title : "\(first + i)  \(cell.title)", size: 14, style: 1, color: ink, at: CGPoint(x: r.minX + 4, y: r.maxY + 7))
                let s = min(r.width / cell.size.width, r.height / cell.size.height, 3)
                c.saveGState()
                c.beginPath()
                c.clip(to: r)
                c.translateBy(x: r.midX - cell.size.width * s / 2, y: r.midY - cell.size.height * s / 2)
                c.scaleBy(x: s, y: s)
                cell.draw(c)
                c.restoreGState()
                c.setStrokeColor(line)
                c.setLineWidth(1)
                c.setLineDash(phase: 0, lengths: [])
                c.stroke(r.insetBy(dx: 0.5, dy: 0.5))
            }
            return Exporter.rasterize(c, l.size, scale: 1)
        }
    }
}
