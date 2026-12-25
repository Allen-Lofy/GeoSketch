import Foundation

// MARK: - 极简 XML 解析
//
// 只管元素、属性、文字（含 CDATA）；跳过注释、声明、DOCTYPE。用来读 GeoGebra 文件。
// 不用 Foundation 的 XMLParser：网页版（wasm）里没有。

public struct MiniXMLNode: Sendable {
    public var name: String
    public var attributes: [String: String] = [:]
    public var children: [MiniXMLNode] = []
    public var text = ""

    public init(name: String) { self.name = name }

    public subscript(_ key: String) -> String? { attributes[key] }
    public func first(_ name: String) -> MiniXMLNode? { children.first { $0.name == name } }
    public func all(_ name: String) -> [MiniXMLNode] { children.filter { $0.name == name } }
    /// 深度优先找第一个同名的
    public func find(_ name: String) -> MiniXMLNode? {
        for c in children {
            if c.name == name { return c }
            if let f = c.find(name) { return f }
        }
        return nil
    }
}

public enum MiniXML {
    public struct Invalid: LocalizedError, CustomStringConvertible {
        public var description: String
    }

    private static let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">"), slash = UInt8(ascii: "/"), eq = UInt8(ascii: "=")
    private static let dq = UInt8(ascii: "\""), sq = UInt8(ascii: "'")

    public static func parse(_ text: String) throws -> MiniXMLNode {
        let b = Array(text.utf8)
        var i = 0
        var stack = [MiniXMLNode(name: "")]

        func at(_ s: String) -> Bool {
            let u = Array(s.utf8)
            guard i + u.count <= b.count else { return false }
            for k in 0..<u.count where b[i + k] != u[k] { return false }
            return true
        }
        func skip(past s: String) throws {
            let n = s.utf8.count
            while i + n <= b.count {
                if at(s) { i += n; return }
                i += 1
            }
            throw Invalid(description: "XML 不完整")
        }
        func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
        func spaces() { while i < b.count, isSpace(b[i]) { i += 1 } }
        func name() -> String {
            let s = i
            while i < b.count, !isSpace(b[i]), b[i] != gt, b[i] != slash, b[i] != eq { i += 1 }
            return String(decoding: b[s..<i], as: UTF8.self)
        }
        func close() {
            let done = stack.removeLast()
            stack[stack.count - 1].children.append(done)
        }

        while i < b.count {
            if b[i] != lt {
                let s = i
                while i < b.count, b[i] != lt { i += 1 }
                stack[stack.count - 1].text += decode(String(decoding: b[s..<i], as: UTF8.self))
                continue
            }
            if at("<!--") { try skip(past: "-->"); continue }
            if at("<![CDATA[") {
                i += 9
                let s = i
                try skip(past: "]]>")
                stack[stack.count - 1].text += String(decoding: b[s..<(i - 3)], as: UTF8.self)
                continue
            }
            if at("<?") || at("<!") { try skip(past: ">"); continue }
            if at("</") {
                i += 2
                _ = name()
                try skip(past: ">")
                guard stack.count > 1 else { throw Invalid(description: "XML 的标签不配对") }
                close()
                continue
            }
            i += 1
            stack.append(MiniXMLNode(name: name()))
            while true {
                spaces()
                guard i < b.count else { throw Invalid(description: "XML 不完整") }
                if b[i] == gt { i += 1; break }
                if b[i] == slash { i += 1; spaces(); if i < b.count, b[i] == gt { i += 1 }; close(); break }
                let key = name()
                guard !key.isEmpty else { throw Invalid(description: "XML 的属性写错了") }
                spaces()
                guard i < b.count, b[i] == eq else { stack[stack.count - 1].attributes[key] = ""; continue }
                i += 1
                spaces()
                guard i < b.count, b[i] == dq || b[i] == sq else { throw Invalid(description: "XML 的属性值没有引号") }
                let q = b[i]
                i += 1
                let s = i
                while i < b.count, b[i] != q { i += 1 }
                guard i < b.count else { throw Invalid(description: "XML 不完整") }
                stack[stack.count - 1].attributes[key] = decode(String(decoding: b[s..<i], as: UTF8.self))
                i += 1
            }
        }
        while stack.count > 1 { close() }   // 没写结束标签的，按到文件末尾结束
        guard let root = stack[0].children.first else { throw Invalid(description: "这不是 XML") }
        return root
    }

    /// &lt; &amp; &#20013; 这类转义
    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest.index(after: amp)
            guard let semi = rest[after...].prefix(12).firstIndex(of: ";") else {
                out += "&"
                rest = rest[after...]
                continue
            }
            let ent = rest[after..<semi]
            switch ent {
            case "lt": out += "<"
            case "gt": out += ">"
            case "amp": out += "&"
            case "quot": out += "\""
            case "apos": out += "'"
            default:
                var v: UInt32?
                if ent.hasPrefix("#x") || ent.hasPrefix("#X") { v = UInt32(ent.dropFirst(2), radix: 16) } else if ent.hasPrefix("#") { v = UInt32(ent.dropFirst()) }
                if let v, let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) } else { out += "&" + ent + ";" }
            }
            rest = rest[rest.index(after: semi)...]
        }
        return out + rest
    }
}
