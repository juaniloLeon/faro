import SwiftUI
import AppKit

/// Contenido de la franja de avisos: pegada al lateral derecho, tarjetas desde arriba y la pastilla abajo.
struct StackRootView: View {
    @ObservedObject var model: NoticeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.cards) { card in
                    CardView(card: card, model: model)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)

            Spacer(minLength: 0)

            if model.missed > 0 {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    PillView(count: model.missed) { model.showHistory() }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .frame(width: StackWindow.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: "stack")
        .onPreferenceChange(HitRectKey.self) { rects in
            model.regions.rects = rects
        }
    }
}

/// Hosting view que deja pasar el ratón por las zonas vacías (como en Windows, donde la ventana es transparente).
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    var regions: HitRegions?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Las tarjetas se miden en coordenadas de SwiftUI (origen arriba-izquierda): convertimos según la orientación de la vista.
        var local = convert(point, from: superview)
        if !isFlipped { local.y = bounds.height - local.y }
        guard let rects = regions?.rects, rects.contains(where: { $0.contains(local) }) else { return nil }
        return super.hitTest(point)
    }
}

/// Panel que no roba el foco al usuario. Solo se puede activar cuando hay que escribir un secreto.
final class StackPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }
}

/// Equivale a StackWindow (Windows): ventana transparente, siempre encima, sin foco, en el borde derecho.
@MainActor
final class StackWindow {
    static let width: CGFloat = 412

    let panel: StackPanel
    private let model: NoticeModel

    init(model: NoticeModel) {
        self.model = model
        panel = StackPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let host = PassthroughHostingView(rootView: StackRootView(model: model))
        host.regions = model.regions
        panel.contentView = host
        reposition()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    func reposition() {
        let frame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        panel.setFrame(NSRect(x: frame.maxX - Self.width, y: frame.minY,
                              width: Self.width, height: frame.height), display: true)
    }

    /// Muestra u oculta la franja según haya avisos, y deja el teclado disponible solo para secretos.
    func sync() {
        let visible = !model.cards.isEmpty || model.missed > 0
        panel.allowKey = model.needsKeyboard
        if visible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
        // No se toma el foco al aparecer: el campo de secreto lo recibe al hacer clic en él.
    }
}
