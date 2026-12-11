import Foundation
import JavaScriptCore

/// Giac（计算机代数系统，GPL）：用作者发布的 WebAssembly 版，跑在系统自带的 JavaScriptCore 里。
/// 文件在 Contents/Resources/Giac（源码仓库 Resources/Giac）。在自己的后台队列里加载和计算，启动时预先加载
final class GiacCAS: @unchecked Sendable {
    static let shared = GiacCAS()
    /// Mac 版第一次用时同步加载，结果（包括加载失败的 nil）都可以缓存
    let ready = true
    private let queue = DispatchQueue(label: "giac")
    private var context: JSContext?
    private var failed = false

    /// 在后台先加载好（约 0.4 秒），第一次用时就不用等
    func preload() { queue.async { _ = self.loaded() } }

    /// 同步求值，返回 Giac 的输出文字；加载失败时为 nil
    func eval(_ command: String) -> String? {
        queue.sync {
            guard let c = loaded() else { return nil }
            c.setObject(command, forKeyedSubscript: "giacInput" as NSString)
            let r = c.evaluateScript("Module.ccall('caseval','string',['string'],[giacInput])")
            return r.flatMap { $0.isString ? $0.toString() : nil }
        }
    }

    private func loaded() -> JSContext? {
        if let context { return context }
        if failed { return nil }
        failed = true
        guard let root = Self.resourceRoot(),
              let bytes = try? Data(contentsOf: root.appendingPathComponent("giac.wasm")),
              let loader = try? String(contentsOf: root.appendingPathComponent("giac-loader.js"), encoding: .utf8),
              let ctx = JSContext() else { return nil }
        // wasm 的字节直接交给 JS（不经过 base64），同步编译、实例化：JavaScriptCore 里没有事件循环可等
        let ptr = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 16)
        bytes.copyBytes(to: ptr.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        guard let typed = JSObjectMakeTypedArrayWithBytesNoCopy(ctx.jsGlobalContextRef, kJSTypedArrayTypeUint8Array, ptr, bytes.count,
                                                                { p, _ in p?.deallocate() }, nil, nil) else { ptr.deallocate(); return nil }
        ctx.setObject(JSValue(jsValueRef: typed, in: ctx), forKeyedSubscript: "giacBytes" as NSString)
        ctx.evaluateScript("""
        var giacReady = false;
        var Module = {
          print: function() {}, printErr: function() {},
          instantiateWasm: function(imports, done) {
            var m = new WebAssembly.Module(giacBytes); var inst = new WebAssembly.Instance(m, imports);
            giacBytes = null; done(inst, m); return inst.exports;
          },
          onRuntimeInitialized: function() { giacReady = true; }
        };
        """)
        ctx.evaluateScript(loader)
        guard ctx.objectForKeyedSubscript("giacReady")?.toBool() == true else { return nil }
        context = ctx
        failed = false
        return ctx
    }

    private static func resourceRoot() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Giac")) }
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Giac"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("giac.wasm").path) }
    }
}
