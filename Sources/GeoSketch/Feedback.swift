import Foundation
import GeoKernel

/// “反馈问题”：拼好 GitHub issue 的标题和正文，放进网址里打开（不需要服务器）。
/// 附带什么由用户勾选，发送前给他们看一眼；issue 是公开的，联系方式也会公开（表单里会提醒）
enum Feedback {
    static let newIssue = "https://github.com/Allen-Lofy/GeoSketch/issues/new"
    /// 网址太长浏览器、GitHub 会拒绝：正文控制在这个长度以内（编码之后）
    static let maxEncoded = 7000

    struct Form: Equatable {
        var text = ""
        var contact = ""
        var version = true
        var system = true
        var script = true
        var screenshot = false
    }

    /// 发送前给用户看的正文；screenshotNote 是截图要怎么附上的说明（各平台不同）
    static func body(_ f: Form, version: String, system: String, script: String?, screenshotNote: String) -> String {
        var parts = ["## 问题描述", f.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（请填写）" : f.text]
        if !f.contact.trimmingCharacters(in: .whitespaces).isEmpty { parts += ["## 联系方式", f.contact] }
        var env: [String] = []
        if f.version { env.append("- GeoSketch：\(version)") }
        if f.system { env.append("- 系统：\(system)") }
        if !env.isEmpty { parts += ["## 环境"] + env }
        if f.script, let script, !script.isEmpty { parts += ["## 当前图形的构造脚本", "```", script, "```"] }
        if f.screenshot { parts += ["## 截图", screenshotNote] }
        return parts.joined(separator: "\n\n")
    }

    /// 标题：描述的第一行，最多 60 个字
    static func title(_ f: Form) -> String {
        let first = f.text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return first.isEmpty ? "问题反馈" : String(first.prefix(60))
    }

    /// 打开的网址。构造脚本太长时只放前面一部分，正文里写明
    static func url(_ f: Form, version: String, system: String, script: String?, screenshotNote: String) -> URL? {
        var script = script
        var b = body(f, version: version, system: system, script: script, screenshotNote: screenshotNote)
        while encoded(b).count > maxEncoded, let s = script, !s.isEmpty {
            var lines = s.split(separator: "\n", omittingEmptySubsequences: false)
            lines.removeLast(max(1, lines.count / 4))
            script = lines.isEmpty ? nil : lines.joined(separator: "\n") + "\n…（太长，只放了前 \(lines.count) 行）"
            if lines.isEmpty { break }
            b = body(f, version: version, system: system, script: script, screenshotNote: screenshotNote)
        }
        return URL(string: newIssue + "?title=" + encoded(title(f)) + "&body=" + encoded(b))
    }

    /// 网址里的参数编码（只保留不会出问题的字符）
    static func encoded(_ s: String) -> String {
        let keep = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var out = ""
        for b in s.utf8 {
            let c = Character(Unicode.Scalar(b))
            if b < 128, keep.contains(c) { out.append(c) } else { out += "%" + String(b, radix: 16, uppercase: true).leftPadded(2) }
        }
        return out
    }

    /// 当前图形的构造脚本
    static func script(_ sketch: Sketch) -> String? {
        let objects = sketch.objects.filter { $0.kind != .image }
        return objects.isEmpty ? nil : ConstructionScript.export(objects)
    }
}

private extension String {
    func leftPadded(_ n: Int) -> String { count >= n ? self : String(repeating: "0", count: n - count) + self }
}
