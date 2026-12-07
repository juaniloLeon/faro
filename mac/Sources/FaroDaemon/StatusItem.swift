import AppKit
import FaroKit

/// Icono de la barra de menús: el faro cambia de color según el aviso más grave (como la bandeja de Windows).
@MainActor
final class StatusController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let onHistory: () -> Void
    private var handlers: [Int: () -> Void] = [:]

    init(onHistory: @escaping () -> Void, onCloseAll: @escaping () -> Void,
         onTest: @escaping (Level) -> Void, onQuit: @escaping () -> Void) {
        self.onHistory = onHistory
        super.init()

        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        addItem("Historial   (⌃⌥F)", key: "", onHistory)
        addItem("Cerrar todos los avisos", key: "", onCloseAll)
        let test = NSMenuItem(title: "Aviso de prueba", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, level) in [("Verde", Level.green), ("Amarillo", .yellow), ("Rojo", .red)] {
            let mi = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = nextTag()
            handlers[mi.tag] = { onTest(level) }
            sub.addItem(mi)
        }
        test.submenu = sub
        menu.addItem(test)
        menu.addItem(.separator())
        addItem("Salir de Faro", key: "q", onQuit)
    }

    private func nextTag() -> Int { handlers.count + 1 }

    private func addItem(_ title: String, key: String, _ handler: @escaping () -> Void) {
        let mi = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
        mi.target = self
        mi.tag = nextTag()
        handlers[mi.tag] = handler
        menu.addItem(mi)
    }

    @objc private func run(_ sender: NSMenuItem) {
        handlers[sender.tag]?()
    }

    @objc private func clicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            item.popUpMenu(menu)
        } else {
            onHistory()
        }
    }

    func update(level: Level?, count: Int) {
        item.button?.image = Self.icon(level)
        item.button?.toolTip = count == 0 ? "Faro · sin avisos" : "Faro · \(count) aviso(s) abiertos"
    }

    /// Mismo dibujo que tools/make-icon.ps1 / Tray.cs, escalado a 18 pt.
    static func icon(_ level: Level?) -> NSImage {
        let size: CGFloat = 18
        let k = size / 32
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * k, y: size - y * k) }
            func poly(_ pts: [NSPoint], _ color: NSColor) {
                color.setFill()
                let path = NSBezierPath()
                path.move(to: pts[0])
                for pt in pts.dropFirst() { path.line(to: pt) }
                path.close()
                path.fill()
            }

            let lamp = NSColor(hex: Theme.hex(for: level ?? .yellow))
            NSColor(hex: 0x1B1D21).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
                         xRadius: 7 * k, yRadius: 7 * k).fill()

            if level != nil {
                let beam = lamp.withAlphaComponent(130.0 / 255)
                poly([p(16, 10), p(2, 4.5), p(2, 15.5)], beam)
                poly([p(16, 10), p(30, 4.5), p(30, 15.5)], beam)
            }
            let white = NSColor(hex: 0xEEEFF2)
            let red = NSColor(hex: Theme.red)
            poly([p(11.5, 28), p(20.5, 28), p(18.8, 14), p(13.2, 14)], white)
            poly([p(12.4, 21), p(19.6, 21), p(19.25, 18), p(12.75, 18)], red)
            poly([p(11.5, 28), p(20.5, 28), p(20.15, 25), p(11.85, 25)], red)
            white.setFill()
            NSRect(x: 12.5 * k, y: size - (12.5 + 1.6) * k, width: 7 * k, height: 1.6 * k).fill()
            lamp.setFill()
            NSBezierPath(ovalIn: NSRect(x: 13 * k, y: size - 13 * k, width: 6 * k, height: 6 * k)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
