// 网页版用的“Foundation”：精简版 FoundationEssentials，加上共用代码用到的几样东西。
// 完整的 Foundation 会带上约 38 MB 的国际化数据。
@_exported import FoundationEssentials
@_exported import WASILibc

public final class NSLock { public init() {}; public func lock() {}; public func unlock() {} }   // 单线程

extension Error { public var localizedDescription: String { (self as? any LocalizedError)?.errorDescription ?? "\(self)" } }

// MARK: 字符串

public struct CharacterSet: Sendable {
    let has: @Sendable (Character) -> Bool
    public static let whitespaces = CharacterSet(has: { $0.isWhitespace && !$0.isNewline })
    public static let whitespacesAndNewlines = CharacterSet(has: { $0.isWhitespace })
    public init(charactersIn s: String) { let all = Set(s); has = { all.contains($0) } }
    init(has: @escaping @Sendable (Character) -> Bool) { self.has = has }
    public static let newlines = CharacterSet(has: { $0.isNewline })
}
extension StringProtocol {
    public func trimmingCharacters(in s: CharacterSet) -> String {
        var t = Substring(self)
        while let c = t.first, s.has(c) { t.removeFirst() }
        while let c = t.last, s.has(c) { t.removeLast() }
        return String(t)
    }
    public func components(separatedBy s: CharacterSet) -> [String] { String(self).split(omittingEmptySubsequences: false, whereSeparator: s.has).map(String.init) }
    public func components(separatedBy p: String) -> [String] {
        var out: [String] = [], rest = Substring(String(self))
        while !p.isEmpty, let r = rest.range(of: p) { out.append(String(rest[..<r.lowerBound])); rest = rest[r.upperBound...] }
        return out + [String(rest)]
    }
    public func range(of p: String, range r: Range<Index>? = nil) -> Range<Index>? {
        var i = r?.lowerBound ?? startIndex
        let end = r?.upperBound ?? endIndex
        while i <= end {
            let s = self[i..<end]
            if s.hasPrefix(p) { return i..<s.index(i, offsetBy: p.count) }
            guard i < end else { return nil }
            i = index(after: i)
        }
        return nil
    }
    public func replacingOccurrences(of p: String, with q: String) -> String { components(separatedBy: p).joined(separator: q) }
    public func localizedCaseInsensitiveContains(_ p: String) -> Bool { lowercased().range(of: p.lowercased()) != nil }
}
private func formatted(_ f: String, _ a: [any CVarArg]) -> String {
    var b = [CChar](repeating: 0, count: 1024)
    let cap = b.count
    let n = Int(withVaList(a) { v in vsnprintf(&b, cap, f, v) })
    return String(decoding: b[0..<max(0, min(n, cap - 1))].map { UInt8(bitPattern: $0) }, as: UTF8.self)
}
extension String {
    public init(format f: String, _ a: any CVarArg...) { self = formatted(f, a) }
}

public struct NSRange { public init(_ r: PartialRangeFrom<String.Index>, in s: String) {} }
/// 只支持“全文替换”这一种用法
public struct NSRegularExpression {
    let regex: Regex<AnyRegexOutput>
    public init(pattern: String) throws { regex = try Regex(pattern) }
    public func stringByReplacingMatches(in t: String, range: NSRange, withTemplate template: String) -> String {
        t.replacing(regex) { m in
            var s = template
            for i in 1..<m.output.count { s = s.replacingOccurrences(of: "$\(i)", with: String(m.output[i].substring ?? "")) }
            return s
        }
    }
}

// MARK: JSON（任意结构）

public struct NSNull: Sendable { public init() {} }

public enum JSONSerialization {
    public struct WritingOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let prettyPrinted = WritingOptions(rawValue: 1), sortedKeys = WritingOptions(rawValue: 2) }
    struct Bad: Error {}

    private enum Node: Codable {
        case null, bool(Bool), number(Double), string(String), array([Node]), object([String: Node])
        init(from d: any Decoder) throws {
            let c = try d.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let b = try? c.decode(Bool.self) { self = .bool(b) }
            else if let n = try? c.decode(Double.self) { self = .number(n) }
            else if let s = try? c.decode(String.self) { self = .string(s) }
            else if let a = try? c.decode([Node].self) { self = .array(a) }
            else { self = .object(try c.decode([String: Node].self)) }
        }
        func encode(to e: any Encoder) throws {
            var c = e.singleValueContainer()
            switch self {
            case .null: try c.encodeNil()
            case .bool(let b): try c.encode(b)
            case .number(let n): if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
            case .string(let s): try c.encode(s)
            case .array(let a): try c.encode(a)
            case .object(let o): try c.encode(o)
            }
        }
        var any: Any {
            switch self {
            case .null: return NSNull()
            case .bool(let b): return b
            case .number(let n): return n
            case .string(let s): return s
            case .array(let a): return a.map(\.any)
            case .object(let o): return o.mapValues(\.any)
            }
        }
        init?(_ v: Any) {
            switch v {
            case is NSNull: self = .null
            case let b as Bool: self = .bool(b)
            case let n as Double: guard n.isFinite else { return nil }; self = .number(n)
            case let n as Int: self = .number(Double(n))
            case let s as String: self = .string(s)
            case let a as [Any]: var out: [Node] = []; for x in a { guard let n = Node(x) else { return nil }; out.append(n) }; self = .array(out)
            case let o as [String: Any]: var out: [String: Node] = [:]; for (k, x) in o { guard let n = Node(x) else { return nil }; out[k] = n }; self = .object(out)
            default: return nil
            }
        }
    }
    public static func jsonObject(with d: Data) throws -> Any { try JSONDecoder().decode(Node.self, from: d).any }
    public static func isValidJSONObject(_ v: Any) -> Bool { (v is [Any] || v is [String: Any]) && Node(v) != nil }
    public static func data(withJSONObject v: Any, options: WritingOptions = []) throws -> Data {
        guard let n = Node(v) else { throw Bad() }
        let e = JSONEncoder()
        if options.contains(.prettyPrinted) { e.outputFormatting.insert(.prettyPrinted) }
        if options.contains(.sortedKeys) { e.outputFormatting.insert(.sortedKeys) }
        return try e.encode(n)
    }
}

// MARK: 偏好（由网页存进 localStorage）

public final class UserDefaults: @unchecked Sendable {
    public static let standard = UserDefaults()
    /// 键 → JSON 文字；变化时调用 onChange
    public var storage: [String: String] = [:]
    public var onChange: ((String, String?) -> Void)?
    public init() {}
    /// 只在内存里的一份（设置页的草稿用）：不接 onChange，不写进浏览器存储
    public convenience init?(suiteName: String?) { self.init() }
    public func removePersistentDomain(forName: String) { storage = [:] }
    private struct Box<T: Codable>: Codable { var v: T }
    private func get<T: Codable>(_ k: String) -> T? { storage[k].flatMap { try? JSONDecoder().decode(Box<T>.self, from: Data($0.utf8)).v } }
    private func put<T: Codable>(_ v: T?, _ k: String) {
        storage[k] = v.flatMap { try? JSONEncoder().encode(Box(v: $0)) }.map { String(decoding: $0, as: UTF8.self) }
        onChange?(k, storage[k])
    }
    public func object(forKey k: String) -> Any? { storage[k] }
    public func data(forKey k: String) -> Data? { get(k) }
    public func string(forKey k: String) -> String? { get(k) }
    public func dictionary(forKey k: String) -> [String: Any]? { (get(k) as [String: String]?) }
    public func set(_ v: Data?, forKey k: String) { put(v, k) }
    public func set(_ v: String, forKey k: String) { put(v, k) }
    public func set(_ v: [String: String], forKey k: String) { put(v, k) }
}

// MARK: 计时（网页每一帧调用 WebClock.run）

public enum WebClock {
    nonisolated(unsafe) static var jobs: [(id: Int, at: Double, every: Double?, run: () -> Void)] = []
    nonisolated(unsafe) static var next = 0
    public static func now() -> Double { Date().timeIntervalSinceReferenceDate }
    static func add(after s: Double, every: Double? = nil, _ f: @escaping () -> Void) -> Int {
        next += 1
        jobs.append((next, now() + s, every, f))
        return next
    }
    static func cancel(_ id: Int) { jobs.removeAll { $0.id == id } }
    public static func run() {
        let t = now()
        for j in jobs where j.at <= t && jobs.contains(where: { $0.id == j.id }) {
            if let e = j.every, let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i].at = t + e } else { cancel(j.id) }
            j.run()
        }
    }
}
public final class Timer: @unchecked Sendable {
    let interval: Double, repeats: Bool, block: (Timer) -> Void
    var id: Int?
    public init(timeInterval: Double, repeats: Bool, block: @escaping (Timer) -> Void) { interval = timeInterval; self.repeats = repeats; self.block = block }
    public func invalidate() { if let id { WebClock.cancel(id) } }
}
public final class RunLoop: @unchecked Sendable {
    public enum Mode: Sendable { case common, `default` }
    public static let main = RunLoop()
    public func add(_ t: Timer, forMode: Mode) { t.id = WebClock.add(after: t.interval, every: t.repeats ? t.interval : nil) { t.block(t) } }
}
public struct DispatchTime: Sendable { let delay: Double
    public static func now() -> DispatchTime { DispatchTime(delay: 0) }
    public static func + (a: DispatchTime, b: Double) -> DispatchTime { DispatchTime(delay: a.delay + b) } }
public final class DispatchQueue: @unchecked Sendable {
    public static let main = DispatchQueue()
    public func async(_ f: @escaping @MainActor () -> Void) { asyncAfter(deadline: .now(), f) }
    public func asyncAfter(deadline d: DispatchTime, _ f: @escaping @MainActor () -> Void) {
        nonisolated(unsafe) let g = f
        _ = WebClock.add(after: d.delay) { MainActor.assumeIsolated { g() } }
    }
}

// MARK: 撤销

/// 一次操作里登记的都算一步；撤销时登记的进重做栈
public final class UndoManager: @unchecked Sendable {
    public private(set) var undoStack: [(name: String, run: () -> Void)] = [], redoStack: [(name: String, run: () -> Void)] = []
    private enum Phase { case normal, undoing, redoing }
    private var phase = Phase.normal
    public var onChange: (() -> Void)?
    public init() {}
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isUndoing: Bool { phase == .undoing }
    public var isRedoing: Bool { phase == .redoing }
    public func registerUndo<T: AnyObject>(withTarget t: T, handler: @escaping (T) -> Void) {
        let item = (name: "", run: { [weak t] in if let t { handler(t) } })
        if phase == .undoing { redoStack.append(item) } else {
            undoStack.append(item)
            if phase == .normal { redoStack = [] }
            if undoStack.count > 300 { undoStack.removeFirst() }
        }
        onChange?()
    }
    public func setActionName(_ s: String) {
        if phase == .undoing { if !redoStack.isEmpty { redoStack[redoStack.count - 1].name = s } }
        else if !undoStack.isEmpty { undoStack[undoStack.count - 1].name = s }
    }
    public func undo() { guard let j = undoStack.popLast() else { return }; phase = .undoing; j.run(); phase = .normal; onChange?() }
    public func redo() { guard let j = redoStack.popLast() else { return }; phase = .redoing; j.run(); phase = .normal; onChange?() }
    public func removeAllActions() { undoStack = []; redoStack = []; onChange?() }
}

// MARK: 几何类型

public typealias CGFloat = Double
public struct CGPoint: Equatable, Hashable, Codable, Sendable {
    public var x, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public init() { x = 0; y = 0 }
    public static let zero = CGPoint()
}
public struct CGSize: Equatable, Hashable, Codable, Sendable {
    public var width, height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
    public init(width: Int, height: Int) { self.width = Double(width); self.height = Double(height) }
    public static let zero = CGSize(width: 0, height: 0)
}
public struct CGRect: Equatable, Hashable, Codable, Sendable {
    public var origin: CGPoint, size: CGSize
    public init(origin: CGPoint, size: CGSize) { self.origin = origin; self.size = size }
    public init(x: Double, y: Double, width: Double, height: Double) { origin = CGPoint(x: x, y: y); size = CGSize(width: width, height: height) }
    public init(x: Int, y: Int, width: Int, height: Int) { origin = CGPoint(x: Double(x), y: Double(y)); size = CGSize(width: width, height: height) }
    public static let zero = CGRect(x: 0, y: 0, width: 0, height: 0)
    public static let null = CGRect(x: .infinity, y: .infinity, width: 0, height: 0)
    public var isNull: Bool { origin.x == .infinity || origin.y == .infinity }
    public var isInfinite: Bool { width > 1e300 || height > 1e300 }
    public var isEmpty: Bool { isNull || width <= 0 || height <= 0 }
    public var width: Double { abs(size.width) }
    public var height: Double { abs(size.height) }
    public var minX: Double { min(origin.x, origin.x + size.width) }
    public var maxX: Double { max(origin.x, origin.x + size.width) }
    public var minY: Double { min(origin.y, origin.y + size.height) }
    public var maxY: Double { max(origin.y, origin.y + size.height) }
    public var midX: Double { origin.x + size.width / 2 }
    public var midY: Double { origin.y + size.height / 2 }
    public func insetBy(dx: Double, dy: Double) -> CGRect {
        let r = CGRect(x: minX + dx, y: minY + dy, width: width - 2 * dx, height: height - 2 * dy)
        return r.size.width < 0 || r.size.height < 0 ? .null : r
    }
    public func offsetBy(dx: Double, dy: Double) -> CGRect { isNull ? self : CGRect(x: minX + dx, y: minY + dy, width: width, height: height) }
    public func union(_ o: CGRect) -> CGRect {
        if isNull { return o }
        if o.isNull { return self }
        let x = min(minX, o.minX), y = min(minY, o.minY)
        return CGRect(x: x, y: y, width: max(maxX, o.maxX) - x, height: max(maxY, o.maxY) - y)
    }
    public func intersection(_ o: CGRect) -> CGRect {
        if isNull || o.isNull { return .null }
        let x = max(minX, o.minX), y = max(minY, o.minY), w = min(maxX, o.maxX) - x, h = min(maxY, o.maxY) - y
        return w < 0 || h < 0 ? .null : CGRect(x: x, y: y, width: w, height: h)
    }
    public func intersects(_ o: CGRect) -> Bool { !intersection(o).isNull && intersection(o).width > 0 && intersection(o).height > 0 }
    public func contains(_ p: CGPoint) -> Bool { !isNull && p.x >= minX && p.x < maxX && p.y >= minY && p.y < maxY }
    public func contains(_ o: CGRect) -> Bool { !isNull && union(o) == CGRect(x: minX, y: minY, width: width, height: height) }
    public var integral: CGRect {
        if isNull { return self }
        let x = floor(minX), y = floor(minY)
        return CGRect(x: x, y: y, width: ceil(maxX) - x, height: ceil(maxY) - y)
    }
}
public struct CGAffineTransform: Equatable, Sendable {
    public var a, b, c, d, tx, ty: Double
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) { self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty }
    public static let identity = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)
    public init(translationX x: Double, y: Double) { self.init(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y) }
    public init(rotationAngle t: Double) { self.init(a: cos(t), b: sin(t), c: -sin(t), d: cos(t), tx: 0, ty: 0) }
    public init(scaleX x: Double, y: Double) { self.init(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0) }
    /// 先做 self，再做 o
    public func concatenating(_ o: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(a: a * o.a + b * o.c, b: a * o.b + b * o.d, c: c * o.a + d * o.c, d: c * o.b + d * o.d,
                          tx: tx * o.a + ty * o.c + o.tx, ty: tx * o.b + ty * o.d + o.ty)
    }
    public func translatedBy(x: Double, y: Double) -> CGAffineTransform { CGAffineTransform(translationX: x, y: y).concatenating(self) }
    public func rotated(by t: Double) -> CGAffineTransform { CGAffineTransform(rotationAngle: t).concatenating(self) }
    public func scaledBy(x: Double, y: Double) -> CGAffineTransform { CGAffineTransform(scaleX: x, y: y).concatenating(self) }
    func apply(_ p: CGPoint) -> CGPoint { CGPoint(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty) }
}
extension CGPoint { public func applying(_ t: CGAffineTransform) -> CGPoint { t.apply(self) } }
