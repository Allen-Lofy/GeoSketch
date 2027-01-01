import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

extension UTType {
    static let geoSketch = UTType(exportedAs: "local.geosketch.sketch", conformingTo: .json)
    /// GeoGebra 的 .ggb：只能打开（转换成 GeoSketch 画板），存盘时另存为 .geosketch
    static let geoGebra = UTType(importedAs: "org.geogebra.ggb", conformingTo: .data)
    /// 装了 GeoGebra 的电脑上，系统可能把 .ggb 认作 GeoGebra 自己声明的类型
    static var geoGebraTypes: [UTType] {
        var t = [geoGebra]
        if let other = UTType(filenameExtension: "ggb"), other != geoGebra { t.append(other) }
        return t
    }
}

/// 文档：只保存 Sketch（构造定义 + 视图），几何位置都是计算出来的
final class SketchDocument: ReferenceFileDocument {
    typealias Snapshot = Sketch

    static var readableContentTypes: [UTType] { [.geoSketch] + UTType.geoGebraTypes }
    static var writableContentTypes: [UTType] { [.geoSketch] }

    @Published private var stored = Sketch() {
        didSet { revision &+= 1; if !changingView { content &+= 1 } }
    }
    /// 画板的内容。每次改完都按条件把图形显示或隐藏，别处不用另外管
    var sketch: Sketch {
        get { stored }
        set {
            var s = newValue
            s.settleConditions()
            stored = s
        }
    }
    /// 每次修改递增，画面平移缩放也算
    private(set) var revision = 0
    /// 图形改了才递增，用于几何缓存失效：平移缩放时图形不变，不用重算
    private(set) var content = 0
    /// 正在平移缩放：只换画面，图形没动
    private(set) var changingView = false
    func setView(_ v: ViewState) {
        guard v != stored.view else { return }
        changingView = true
        stored.view = v
        changingView = false
    }
    /// 从 GeoGebra 文件转换来的：转换结果，窗口打开时显示
    var importReport: GeoGebraImport.Report?

    init(sketch: Sketch = Sketch()) {
        self.sketch = sketch
    }

    /// 新建的三维画板：一个场景，课本斜二测视角，显示坐标轴和网格
    static func fresh3D() -> SketchDocument { space([SpaceEditorModel.freshScene()]) }
    static func space(_ scenes: [SpaceScene]) -> SketchDocument {
        var s = Sketch()
        s.space = SpaceBoard(scenes: scenes)
        return SketchDocument(sketch: s)
    }

    /// 新建的画板：底色用设置里的
    static func fresh() -> SketchDocument {
        var s = Sketch()
        let prefs = SettingsStore.stored()
        s.background = prefs.newBackground
        s.look = prefs.freshLook
        return SketchDocument(sketch: s)
    }

    required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if UTType.geoGebraTypes.contains(where: { configuration.contentType.conforms(to: $0) })
            || configuration.file.filename?.lowercased().hasSuffix(".ggb") == true {
            do {
                (sketch, importReport) = try GeoGebraFile.sketch(from: data)
            } catch {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "\(error)"])
            }
            return
        }
        sketch = try JSONDecoder().decode(Sketch.self, from: data)
    }

    func snapshot(contentType: UTType) throws -> Sketch { sketch }

    func fileWrapper(snapshot: Sketch, configuration: WriteConfiguration) throws -> FileWrapper {
        // 绝不把画板写进 GeoGebra 文件
        if UTType.geoGebraTypes.contains(where: { configuration.contentType.conforms(to: $0) }) {
            throw CocoaError(.fileWriteUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "不能存回 GeoGebra 文件，请用“存储为…”存成 GeoSketch 画板"])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(snapshot))
    }
}


#if os(macOS)
extension SketchDocument {
    /// 打开的 .ggb 变成未存盘的新画板：不然“存储”会把 GeoSketch 画板写进原来的 GeoGebra 文件
    @MainActor
    static func detachGeoGebraDocuments() {
        for d in NSDocumentController.shared.documents {
            guard let url = d.fileURL, url.pathExtension.lowercased() == "ggb" else { continue }
            d.fileType = UTType.geoSketch.identifier
            d.fileURL = nil
            d.displayName = url.deletingPathExtension().lastPathComponent
            // 算作“有改动、没存盘”：系统会自动备份内容，关闭时也会问要不要存。
            // 不这样的话，退出再打开时窗口会被恢复出来，里面却是空白的
            d.updateChangeCount(.changeDone)
        }
    }
}
#endif
