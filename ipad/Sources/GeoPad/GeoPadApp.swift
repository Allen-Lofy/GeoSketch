import SwiftUI
import GeoKernel

/// 整个 iPad App 的内容；工程里的壳只有一行，直接用它
public struct GeoPadScene: Scene {
    public init() {
        // 公式框不弹系统键盘，弹自己的公式键盘
        VisualMathField.Coordinator.attach = { web, field in PadKeypad.shared.attach(web, field) }
    }
    public var body: some Scene {
        DocumentGroup(newDocument: { SketchDocument.fresh() }) { file in
            if file.document.sketch.space != nil {
                ContentUnavailableView("三维画板还没搬到 iPad", systemImage: "cube.transparent", description: Text("请先在 Mac、Windows 或网页版里打开这个文件。"))
            } else {
                PadEditor(document: file.document)
            }
        }
    }
}
