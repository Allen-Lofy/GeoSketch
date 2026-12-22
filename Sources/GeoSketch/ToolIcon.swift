import SwiftUI

/// 用路径画的工具图标
struct ToolIcon: View {
    let tool: Tool

    var body: some View {
        if tool == .select {
            Image(systemName: "cursorarrow").font(.system(size: 16))
        } else if tool == .text {
            Text("Tx").font(.system(size: 15, weight: .medium, design: .serif)).italic()
        } else {
            Canvas { ctx, size in
                tool.drawIcon(&ctx, size)
            }
        }
    }
}
