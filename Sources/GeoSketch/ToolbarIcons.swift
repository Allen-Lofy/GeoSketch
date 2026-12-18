import AppKit
import SwiftUI

/// 顶栏、状态栏自己画的图标。路径和网页版 index.html 里的同名按钮一样（22×22 的格子）
enum ToolbarIcon: String {
    /// 平面坐标系、三维坐标轴、三维的地面网格；后面带 off 的是“现在没显示”，多一个小叉
    case axes, axesOff, axes3D, axes3DOff, floor, floorOff
    case freeTransform

    private var paths: String {
        switch self {
        case .axes: return "M3 15.5h16M16.4 12.9l2.6 2.6-2.6 2.6M6.5 19V3M3.9 5.6 6.5 3l2.6 2.6M10.3 14v3M13.8 14v3M5 11.7h3M5 8.6h3"
        case .axesOff: return "M3 15.5h16M16.4 12.9l2.6 2.6-2.6 2.6M6.5 19V3M3.9 5.6 6.5 3l2.6 2.6M12.6 4.6l5 5M17.6 4.6l-5 5"
        case .axes3D: return "M9 12.5V2.5M6.6 4.9 9 2.5l2.4 2.4M9 12.5h10.5M17.1 10.1l2.4 2.4-2.4 2.4M9 12.5l-6 6M3 15.1v3.4h3.4"
        case .axes3DOff: return "M9 12.5V2.5M6.6 4.9 9 2.5l2.4 2.4M9 12.5h10.5M17.1 10.1l2.4 2.4-2.4 2.4M9 12.5l-6 6M3 15.1v3.4h3.4M14.2 3l4.6 4.6M18.8 3l-4.6 4.6"
        case .floor: return "M7.5 6H20l-5.5 10H2zM11.7 6 6.2 16M15.8 6l-5.5 10M5.7 9.3h12.5M3.8 12.7h12.5"
        case .floorOff: return "M7.5 6H20l-5.5 10H2zM8.8 8.8l4.4 4.4M13.2 8.8l-4.4 4.4"
        case .freeTransform: return "M7 5h8M7 17h8M5 7v8M17 7v8M3 3h4v4H3zM15 3h4v4h-4zM3 15h4v4H3zM15 15h4v4h-4z"
        }
    }

    private static var cache: [String: NSImage] = [:]

    @MainActor var image: NSImage {
        if let i = Self.cache[rawValue] { return i }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="19" height="19" viewBox="0 0 22 22" fill="none" stroke="black" \
        stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="\(paths)"/></svg>
        """
        let i = NSImage(data: Data(svg.utf8)) ?? NSImage()
        i.isTemplate = true
        Self.cache[rawValue] = i
        return i
    }
}

extension Label where Title == Text, Icon == Image {
    @MainActor init(_ title: String, icon: ToolbarIcon) {
        self.init { Text(title) } icon: { Image(nsImage: icon.image) }
    }
}
