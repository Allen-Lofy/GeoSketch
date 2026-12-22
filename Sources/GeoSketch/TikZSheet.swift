import SwiftUI
import AppKit
import UniformTypeIdentifiers
import GeoKernel

/// 导出 TikZ：选比例 → 预览代码 → 拷贝 / 存储
struct TikZSheet: View {
    @ObservedObject var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tikzFactor") private var percent = 60.0
    @AppStorage("tikzDocumentFont") private var documentFont = false
    /// 导出 TikZ（LaTeX）还是 CeTZ（Typst）
    @AppStorage("tikzFormat") private var format = "tikz"
    @State private var copied = false

    private var cetz: CeTZExporter.Result? {
        let includeButtons = editor.settings.value.exportButtons
        let r = SketchRenderer(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport, showInk: editor.showInk, showButtons: includeButtons)
        guard let rect = TikZExporter.exportRect(r) else { return nil }
        var opt = TikZExporter.Options(settings: editor.settings)
        opt.factor = percent / 100
        opt.documentFontSize = documentFont
        opt.background = editor.settings.value.exportBackground
        return CeTZExporter(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport, rect: rect, options: opt, showInk: editor.showInk, showButtons: includeButtons).export()
    }

    private var result: TikZExporter.Result? {
        let includeButtons = editor.settings.value.exportButtons
        let r = SketchRenderer(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport, showInk: editor.showInk, showButtons: includeButtons)
        guard let rect = TikZExporter.exportRect(r) else { return nil }
        var opt = TikZExporter.Options(settings: editor.settings)
        opt.factor = percent / 100
        opt.documentFontSize = documentFont
        opt.background = editor.settings.value.exportBackground
        return TikZExporter(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport,
                            rect: rect, options: opt, showInk: editor.showInk, showButtons: includeButtons).export()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(format == "cetz" ? "导出 CeTZ（Typst）" : "导出 TikZ").font(.headline)
                Spacer()
                Picker("", selection: $format) {
                    Text("TikZ（LaTeX）").tag("tikz")
                    Text("CeTZ（Typst）").tag("cetz")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            }
            if format == "cetz", let res = cetz {
                HStack(spacing: 10) {
                    Text("大小")
                    Slider(value: $percent, in: 20...150, step: 5).frame(width: 200)
                    Text("\(Int(percent))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    Text(String(format: "约 %.1f × %.1f cm", res.size.width, res.size.height))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Toggle("标注字号跟随文档正文（不随大小缩放）", isOn: $documentFont)
                Text("粘贴到 Typst 文档里即可；第一次编译时 Typst 会自己下载 cetz 包。标注的 LaTeX 已经换成 Typst 的数学写法，斜线等图案用 tiling（需要 Typst 0.13 以上）。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !res.unknownCommands.isEmpty {
                    Text("这些 LaTeX 命令没有对应的 Typst 写法，按原样留下了，可能要手改：" + res.unknownCommands.map { "\\" + $0 }.joined(separator: "、"))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if res.iterationCopyCount >= IterationSpec.exportWarnCopies {
                    Text("包含 \(res.iterationCopyCount) 份迭代副本，导出的代码会很长，建议适当减小深度或导出 PDF / SVG。")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if res.longSequenceTerms > SequenceSpec.tikzPointLimit {
                    Text("包含 \(res.longSequenceTerms) 项逐点数列，导出的代码可能较长，可适当减小项数或导出 PDF / SVG。")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    Text(res.code)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 300)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("存储 .typ…") { saveTyp(res.code) }
                    Button(copied ? "已拷贝" : "拷贝代码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(res.code, forType: .string)
                        copied = true
                        editor.status.message = "CeTZ 代码已拷贝，粘贴到 Typst 文档即可"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } else if let res = result {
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
                if res.iterationCopyCount >= IterationSpec.exportWarnCopies {
                    Text("包含 \(res.iterationCopyCount) 份迭代副本，导出的代码会很长，建议适当减小深度或导出 PDF / SVG。")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if res.longSequenceTerms > SequenceSpec.tikzPointLimit {
                    Text("包含 \(res.longSequenceTerms) 项逐点数列，导出的代码可能较长，可适当减小项数或导出 PDF / SVG。")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }

                GroupBox("导言区（只需添加一次）") {
                    if res.hasCustomPreamble {
                        Text("导言区已包含你的自定义宏和附加内容").font(.caption).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        Text(verbatim: res.preamble.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: res.hasCustomPreamble ? 110 : 70)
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
                        editor.status.message = "TikZ 代码已拷贝，粘贴到文档正文即可（请一并添加导言区内容）"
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

    private func saveTyp(_ code: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "typ") ?? .plainText]
        panel.nameFieldStringValue = "图形.typ"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ("#set page(width: auto, height: auto, margin: 4pt)\n" + code + "\n").write(to: url, atomically: true, encoding: .utf8)
            editor.status.message = "已导出到 \(url.lastPathComponent)（typst compile 就能编译成 PDF）"
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func save(_ res: TikZExporter.Result, standalone: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .plainText]
        panel.nameFieldStringValue = standalone ? "图形-standalone.tex" : "图形.tex"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = res.tex(standalone: standalone)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            editor.status.message = "已导出到 \(url.lastPathComponent)"
            dismiss()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
