import AppKit
import Carbon.HIToolbox
import FaroKit

/// Atajo global ⌃⌥F (equivale a Ctrl+Alt+F en Windows). No necesita permisos de accesibilidad.
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    nonisolated(unsafe) fileprivate static var action: (() -> Void)?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        GlobalHotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            GlobalHotKey.action?()
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4641_5246) /* 'FARF' */, id: 1)
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}

/// Arranque del daemon: instancia única, servidor de peticiones y componentes de la interfaz.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: NoticeModel!
    private var stack: StackWindow!
    private var status: StatusController!
    private var server: PipeServer?
    private var hotKey: GlobalHotKey?
    private var history: HistoryWindowController?
    private var lockFd: Int32 = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let fd = SingleInstance.acquire(FaroPaths.lock) else {
            NSApp.terminate(nil)
            return
        }
        lockFd = fd

        let model = NoticeModel()
        self.model = model
        stack = StackWindow(model: model)

        status = StatusController(
            onHistory: { model.showHistory() },
            onCloseAll: { model.closeLevelAndBelow(.red) },
            onTest: { model.addTest($0) },
            onQuit: { NSApp.terminate(nil) })

        model.onShowHistory = { [weak self] in self?.openHistory() }
        model.onStop = { NSApp.terminate(nil) }
        model.onChange = { [weak self] in self?.refresh() }
        refresh()

        hotKey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey | optionKey)) {
            MainActor.assumeIsolated { model.showHistory() }
        }

        let server = PipeServer { req in
            await model.handle(req)
        }
        do {
            try server.start()
            self.server = server
            FaroPaths.writeLog("daemon iniciado")
        } catch {
            FaroPaths.writeLog("no pude abrir el socket: \(error.localizedDescription)")
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        server?.stop()
        FaroPaths.writeLog("daemon detenido")
        if lockFd >= 0 { close(lockFd) }
    }

    private func refresh() {
        status?.update(level: model.highest, count: model.cards.count)
        stack?.sync()
    }

    private func openHistory() {
        if history == nil {
            let h = HistoryWindowController()
            h.onClose = { [weak self] in self?.history = nil }
            history = h
        }
        history?.show()
    }
}
