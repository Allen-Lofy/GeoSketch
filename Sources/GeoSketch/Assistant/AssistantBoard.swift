import Foundation
import Combine
import GeoKernel

/// 能请 AI 助手帮忙的画板（二维、三维的编辑器）。Mac 版和 Windows 版（网页内核）共用
@MainActor
protocol AssistantHost: ObservableObject {
    var undoManager: UndoManager? { get }
    var selectedNames: [String] { get }
    /// 现在的图形：和提问结束时一样，才能整体撤销
    var assistantState: AssistantState { get }
    func makeAssistantBoard() -> any AssistantBoard
    static var assistantExamples: [String] { get }
}

enum AssistantState: Equatable {
    case plane([GeoObject])
    case space(SpaceBoard)
}

/// AI 在画板上的工具、发给模型的提示。二维是 AssistantCanvas，三维是 AssistantSpace；联网和界面各自做
@MainActor
protocol AssistantBoard: AnyObject {
    typealias Result = AssistantCanvas.Result
    var host: any AssistantHost { get }
    var style: FigureStyle { get set }
    /// 模板库（Windows 版用；Mac 版的模板走 MCP）
    var templates: AssistantCanvas.Templates? { get set }
    /// 改了画板时报一句，界面上显示成小字
    var onStep: (String) -> Void { get set }
    /// 整个画板的构造脚本（和原图对照时用）
    var script: String { get }

    /// 对话重新开始，或者之前的内容没有发出去：下次带上完整的画板
    func forget()
    /// 已经看过图了（和原图对照过）
    func looked()
    /// 开始一次提问，返回发给模型的这一条（画板的现状 + 提问）
    func begin(_ question: String) -> String
    /// 结束：画到外面的缩放到看得全。返回图形改了没有
    @discardableResult func end() -> Bool
    /// 画了不少东西却没看过：返回给模型的检查请求和图
    func review(vision: Bool) -> (text: String, png: Data)?
    /// 不是这里的工具返回 nil
    func execute(_ name: String, _ args: [String: Any]) -> Result?

    static func tools(vision: Bool, templates: Bool) -> [[String: Any]]
    static func instructions(others: String, custom: String?) -> String
}

extension EditorModel: AssistantHost {
    var selectedNames: [String] { selectedObjects.map(\.name) }
    var assistantState: AssistantState { .plane(sketch.objects) }
    func makeAssistantBoard() -> any AssistantBoard { AssistantCanvas(self) }
    static var assistantExamples: [String] {
        ["画三角形 ABC，作它的外接圆和垂心",
         "画 y=x²−2x−3 的图像，标出零点和顶点",
         "正方体 ABCD-A₁B₁C₁D₁，作过 A、C、B₁ 的截面"]
    }
}

extension SpaceEditorModel: AssistantHost {
    var selectedNames: [String] { selectedObjects.map(\.name) }
    var assistantState: AssistantState { .space(board.figuresOnly) }
    func makeAssistantBoard() -> any AssistantBoard { AssistantSpace(self) }
    static var assistantExamples: [String] {
        ["正方体 ABCD-A₁B₁C₁D₁，作过 A、C、B₁ 的截面",
         "PA ⊥ 底面的四棱锥，标出二面角 P-CD-A",
         "画曲面 z = x² − y²，再让视角转一圈"]
    }
}
