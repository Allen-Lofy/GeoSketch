import AppKit
import GeoKernel

/// 带闭包的菜单项
@MainActor
private final class ClosureItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, _ f: @escaping () -> Void) {
        handler = f
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

extension NSMenu {
    @MainActor
    convenience init(entries: [MenuEntry]) {
        self.init()
        autoenablesItems = false
        for e in entries {
            switch e.kind {
            case .separator:
                addItem(.separator())
            case .action(let f):
                let i = ClosureItem(e.title, f)
                i.isEnabled = e.enabled
                i.state = e.checked ? .on : .off
                if let c = e.swatch {
                    i.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
                        c.nsColor.setFill()
                        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
                        p.fill()
                        NSColor.gray.withAlphaComponent(0.5).setStroke()
                        p.stroke()
                        return true
                    }
                }
                addItem(i)
            case .submenu(let items):
                let i = NSMenuItem(title: e.title, action: nil, keyEquivalent: "")
                i.submenu = NSMenu(entries: items)
                addItem(i)
            }
        }
    }
}
