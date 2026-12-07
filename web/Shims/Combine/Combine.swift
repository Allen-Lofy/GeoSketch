// 只够共用代码用的 Combine：objectWillChange、@Published、sink
@_exported import Foundation

public final class AnyCancellable: Hashable {
    private let stop: () -> Void
    public init(_ f: @escaping () -> Void) { stop = f }
    public func cancel() { stop() }
    public func store(in s: inout Set<AnyCancellable>) { s.insert(self) }
    public static func == (a: AnyCancellable, b: AnyCancellable) -> Bool { a === b }
    public func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}
public final class ObservableObjectPublisher {
    private var subs: [Int: () -> Void] = [:], next = 0
    public init() {}
    public func send() { for f in subs.values { f() } }
    public func sink(_ f: @escaping (()) -> Void) -> AnyCancellable {
        next += 1
        let id = next
        subs[id] = { f(()) }
        return AnyCancellable { [weak self] in self?.subs[id] = nil }
    }
}
nonisolated(unsafe) private var publishers: [ObjectIdentifier: ObservableObjectPublisher] = [:]
public protocol ObservableObject: AnyObject {}
extension ObservableObject {
    public var objectWillChange: ObservableObjectPublisher {
        let k = ObjectIdentifier(self)
        if let p = publishers[k] { return p }
        let p = ObservableObjectPublisher()
        publishers[k] = p
        return p
    }
}
@propertyWrapper public struct Published<Value> {
    private var value: Value
    public init(wrappedValue: Value) { value = wrappedValue }
    @available(*, unavailable) public var wrappedValue: Value { get { fatalError() } set { fatalError() } }
    public static subscript<O: ObservableObject>(_enclosingInstance o: O, wrapped w: ReferenceWritableKeyPath<O, Value>,
                                                 storage s: ReferenceWritableKeyPath<O, Published<Value>>) -> Value {
        get { o[keyPath: s].value }
        set { o.objectWillChange.send(); o[keyPath: s].value = newValue }
    }
}
