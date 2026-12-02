import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 导出 TikZ：选比例 → 预览代码 → 拷贝 / 存储
struct TikZSheet: View {
    @ObservedObject var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tikzFactor") private var percent = 60.0
    @AppStorage("tikzDocumentFont") private var documentFont = false
    @State private var copied = false

    private var result: TikZExporter.Result? {
        let r = SketchRenderer(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport)
        guard let rect = TikZExporter.exportRect(r) else { return nil }
        var opt = TikZExporter.Options()
        opt.factor = percent / 100
        opt.documentFontSize = documentFont
        opt.background = editor.settings.value.exportBackground
        return TikZExporter(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport,
                            rect: rect, options: opt).export()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("导出 TikZ").font(.headline)
            if let res = result {
                HStack(spacing: 10) {
                    Text("大小")
                    Slider(value: $percent, in: 20...150, step: 5).frame(width: 200)
                    Text("\(Int(percent))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    Text(String(format: "约 %.1f × %.1f cm", res.size.width, res.size.height))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Toggle("标注字号跟随文档正文（不随大小缩放）", isOn: $documentFont)
                Text("线宽、点的大小、标注字号和图形一起等比缩放；100% 与导出的 PDF 一样大。60% 时标注约为五号字。")
                    .font(.caption).foregroundStyle(.secondary)

                GroupBox("导言区（只需添加一次）") {
                    Text(res.preamble.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView {
                    Text(res.code)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 260)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))

                HStack {
                    Button("存储为独立文档…") { save(res, standalone: true) }
                        .help("带 \\documentclass{standalone} 的完整 .tex，可以直接编译成图片")
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("存储 .tex…") { save(res, standalone: false) }
                    Button(copied ? "已拷贝" : "拷贝代码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(res.code, forType: .string)
                        copied = true
                        editor.status.message = "TikZ 代码已拷贝，粘贴到文档正文即可（导言区需要 \\usepackage{tikz}）"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                Text("画板是空的，没有可导出的内容").foregroundStyle(.secondary)
                HStack { Spacer(); Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(18)
        .frame(width: 640)
    }

    private func save(_ res: TikZExporter.Result, standalone: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        panel.nameFieldStringValue = standalone ? "图形-standalone.tex" : "图形.tex"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var text = res.code
        if standalone {
            var pre = res.preamble.filter { !$0.hasPrefix("%") }
            if res.needsCJK { pre.insert("\\usepackage{ctex}", at: 0) }
            if !documentFont { pre.append("\\usepackage{lmodern}") }
            text = "% 用 \(res.needsCJK ? "xelatex" : "pdflatex") 编译\n\\documentclass[border=2pt]{standalone}\n"
                + pre.joined(separator: "\n") + "\n\\begin{document}\n" + res.code + "\n\\end{document}\n"
        } else {
            text = res.preamble.map { $0.hasPrefix("%") ? $0 : "% 导言区：" + $0 }.joined(separator: "\n") + "\n" + text + "\n"
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            editor.status.message = "已导出到 \(url.lastPathComponent)"
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
