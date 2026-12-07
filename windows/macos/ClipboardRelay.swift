import AppKit

// Windows 端每次粘贴发一个请求。只读取 Word/PowerPoint 的原图包。
@main
@MainActor
enum ClipboardRelay {
    static let officeType = NSPasteboard.PasteboardType("com.microsoft.Art--GVML-ClipFormat")
    static let maxBytes = 64 * 1024 * 1024

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 || arguments.count == 3 else {
            fputs("Usage: geosketch-clipboard <request-directory> [test-pasteboard]\n", stderr)
            exit(2)
        }
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let pasteboard = arguments.count == 3
            ? NSPasteboard(name: .init(arguments[2]))
            : .general
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { throw POSIXError(.ENOENT) }

        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename],
            queue: .main
        )
        watcher.setEventHandler {
            if watcher.data.contains(.delete) || watcher.data.contains(.rename) { exit(0) }
            respond(in: folder, from: pasteboard)
        }
        watcher.resume()
        respond(in: folder, from: pasteboard)
        dispatchMain()
    }

    static func respond(in folder: URL, from pasteboard: NSPasteboard) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasSuffix(".request") {
            let id = String(name.dropLast(".request".count))
            guard UUID(uuidString: id) != nil else { continue }
            let request = folder.appendingPathComponent(name)
            let response = folder.appendingPathComponent(id + ".gvml")
            let office = pasteboard.data(forType: officeType) ?? Data()
            try? (office.count <= maxBytes ? office : Data()).write(to: response, options: .atomic)
            try? files.removeItem(at: request)
        }
    }
}
