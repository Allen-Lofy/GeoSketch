import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

extension UTType {
    static let geoSketch = UTType(exportedAs: "local.geosketch.sketch", conformingTo: .json)
}

/// 文档：只保存 Sketch（构造定义 + 视图），几何位置都是计算出来的
final class SketchDocument: ReferenceFileDocument {
    typealias Snapshot = Sketch

    static var readableContentTypes: [UTType] { [.geoSketch] }
    static var writableContentTypes: [UTType] { [.geoSketch] }

    @Published var sketch: Sketch {
        didSet { revision &+= 1 }
    }
    /// 每次修改递增，用于几何缓存失效
    private(set) var revision = 0

    init(sketch: Sketch = Sketch()) {
        self.sketch = sketch
    }

    /// 新建的画板：底色用设置里的
    static func fresh() -> SketchDocument {
        var s = Sketch()
        s.background = SettingsStore.stored().newBackground
        return SketchDocument(sketch: s)
    }

    required init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        sketch = try JSONDecoder().decode(Sketch.self, from: data)
    }

    func snapshot(contentType: UTType) throws -> Sketch { sketch }

    func fileWrapper(snapshot: Sketch, configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(snapshot))
    }
}
