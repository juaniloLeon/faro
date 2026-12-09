import AppKit

// Sin icono en el Dock ni menú propio: solo la franja de avisos y el icono de la barra de menús.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
