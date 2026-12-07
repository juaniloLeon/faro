import SwiftUI
import AppKit
import FaroKit

enum CardKind { case notice, secretRequest, secretConfirm }

/// Una tarjeta en pantalla (equivale a CardData + CardControl de Windows).
@MainActor
final class CardModel: ObservableObject, Identifiable {
    let id = String(UUID().uuidString.prefix(8)).lowercased()
    let kind: CardKind
    let level: Level
    let title: String
    @Published var body: String?
    let source: String?
    let hwnd: Int64
    let time = Date()
    let secretName: String?
    let reason: String?
    let ttlMinutes: Int

    /// Cuenta atrás de los verdes (en segundos).
    let total: Double
    @Published var remaining: Double
    @Published var hovered = false

    /// Respuesta pendiente para una petición de secreto (se resuelve una sola vez).
    var continuation: CheckedContinuation<FaroResponse, Never>?

    init(kind: CardKind, level: Level, title: String, body: String?, source: String?, hwnd: Int64,
         secretName: String? = nil, reason: String? = nil, ttlMinutes: Int = 60, greenSeconds: Double = 0) {
        self.kind = kind
        self.level = level
        self.title = title
        self.body = body
        self.source = source
        self.hwnd = hwnd
        self.secretName = secretName
        self.reason = reason
        self.ttlMinutes = ttlMinutes
        self.total = (kind == .notice && level == .green) ? greenSeconds : 0
        self.remaining = self.total
    }

    /// Orden en la pila: más alto = más arriba.
    var priority: Int {
        switch kind {
        case .secretRequest: return 5
        case .secretConfirm: return 4
        case .notice: return level.rawValue
        }
    }

    var accent: Color { kind == .notice ? Theme.color(level) : Color(hex: Theme.purple) }

    var headerText: String {
        let label = kind == .notice ? Theme.label(level) : "Secreto"
        guard let source, !source.trimmingCharacters(in: .whitespaces).isEmpty else { return label }
        return "\(label) · \(source)"
    }

    var historyEntry: HistoryEntry {
        let kindName: String
        switch kind {
        case .notice: kindName = "Notice"
        case .secretRequest: kindName = "SecretRequest"
        case .secretConfirm: kindName = "SecretConfirm"
        }
        let levelName: String
        switch level {
        case .green: levelName = "Green"
        case .yellow: levelName = "Yellow"
        case .red: levelName = "Red"
        }
        return HistoryEntry(id: id, kind: kindName, level: levelName, title: title, body: body,
                            source: source, hwnd: hwnd, time: time)
    }
}

/// Lógica de avisos, secretos e historial (espejo de NoticeManager.cs).
@MainActor
final class NoticeModel: ObservableObject {
    @Published private(set) var cards: [CardModel] = []
    @Published private(set) var missed = 0

    /// Rectángulos de las tarjetas en pantalla: el resto de la ventana deja pasar el ratón.
    let regions = HitRegions()

    static let greenSeconds: Double = {
        if let s = ProcessInfo.processInfo.environment["FARO_GREEN_SECONDS"], let v = Double(s), v > 0 { return v }
        return 30
    }()

    var onChange: (() -> Void)?
    var onShowHistory: (() -> Void)?
    var onStop: (() -> Void)?

    private var tickTimer: Timer?
    private var sweepTimer: Timer?

    init() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(0.1) }
        }
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sweep() }
        }
        sweep()
    }

    var highest: Level? {
        if cards.isEmpty { return nil }
        if cards.contains(where: { $0.kind != .notice }) { return .yellow }
        return cards.map(\.level).max { $0.rawValue < $1.rawValue }
    }

    var needsKeyboard: Bool { cards.contains { $0.kind == .secretRequest } }

    // MARK: - Peticiones de la CLI

    func handle(_ r: FaroRequest) async -> FaroResponse {
        switch r.type {
        case "ping":
            return .success("pong")
        case "notify":
            let id = addNotice(level: Level.parse(r.level), title: r.title ?? "(sin título)",
                               body: r.body, source: r.source, hwnd: r.hwnd)
            return .success(id: id)
        case "secret-request":
            return await requestSecret(r)
        case "secret-used":
            secretUsed(r)
            return .success()
        case "secret-deleted":
            closeSecretCards(r.name)
            return .success()
        case "history":
            showHistory()
            return .success()
        case "close-all":
            closeLevelAndBelow(.red)
            return .success()
        case "stop":
            onStop?()
            return .success()
        default:
            return .fail("tipo desconocido: \(r.type)")
        }
    }

    // MARK: - Avisos

    @discardableResult
    func addNotice(level: Level, title: String, body: String?, source: String?, hwnd: Int64) -> String {
        let card = CardModel(kind: .notice, level: level, title: title, body: body, source: source,
                             hwnd: hwnd, greenSeconds: Self.greenSeconds)
        HistoryStore.append(card.historyEntry)
        insert(card)
        if level == .red { NSSound(named: "Basso")?.play() }
        return card.id
    }

    func addTest(_ level: Level) {
        switch level {
        case .green:
            addNotice(level: .green, title: "Prueba verde", body: "Todo ha ido bien. Me cierro solo en 30 s.", source: "Faro", hwnd: 0)
        case .yellow:
            addNotice(level: .yellow, title: "Prueba amarilla", body: "Necesito que mires algo.", source: "Faro", hwnd: 0)
        case .red:
            addNotice(level: .red, title: "Prueba roja", body: "Algo ha fallado de verdad.", source: "Faro", hwnd: 0)
        }
    }

    func close(_ card: CardModel) {
        guard cards.contains(where: { $0.id == card.id }) else { return }
        withAnimation(.easeIn(duration: 0.17)) {
            cards.removeAll { $0.id == card.id }
        }
        changed()
    }

    func closeLevelAndBelow(_ level: Level) {
        for c in cards where c.kind == .notice && c.level.rawValue <= level.rawValue {
            close(c)
        }
    }

    func goTo(_ card: CardModel) {
        if WindowActivator.activate(card.hwnd) {
            close(card)
        } else {
            card.body = (card.body.map { $0 + "\n\n" } ?? "") + "(la ventana ya no existe)"
        }
    }

    /// Clic en la hora de un aviso: cierra todos los de ese nivel o inferior.
    func closeFromTime(_ card: CardModel) { closeLevelAndBelow(card.level) }

    // MARK: - Secretos

    private func requestSecret(_ r: FaroRequest) async -> FaroResponse {
        do { try SecretStore.validate(r.name) } catch { return .fail(error.localizedDescription) }
        let name = r.name ?? ""
        let ttl = r.ttlMinutes > 0 ? r.ttlMinutes : 60
        let timeout = r.timeoutSeconds > 0 ? r.timeoutSeconds : 540
        let trimmed = (r.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let reasonLine = trimmed.isEmpty ? "" : trimmed + "\n"

        let card = CardModel(kind: .secretRequest, level: .yellow, title: "Introduce \(name)",
                             body: "\(reasonLine)Se guarda cifrado solo para tu usuario y se borra como tarde en \(ttl) min. No pasa por el chat.",
                             source: r.source, hwnd: r.hwnd, secretName: name, reason: r.reason, ttlMinutes: ttl)
        HistoryStore.append(card.historyEntry)

        return await withCheckedContinuation { (k: CheckedContinuation<FaroResponse, Never>) in
            card.continuation = k
            insert(card)
            NSSound(named: "Glass")?.play()
            Task { @MainActor [weak self, weak card] in
                try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
                guard let self, let card else { return }
                self.finishSecret(card, .fail("tiempo agotado sin respuesta del usuario"))
            }
        }
    }

    func submitSecret(_ card: CardModel, value: String) {
        guard let name = card.secretName, !value.isEmpty else { return }
        do {
            let meta = try SecretStore.save(name: name, value: value, ttlMinutes: card.ttlMinutes, reason: card.reason)
            finishSecret(card, .success(Self.hhmm(meta.expires)))
        } catch {
            FaroPaths.writeLog("secret save: \(error.localizedDescription)")
            finishSecret(card, .fail("no se pudo guardar: \(error.localizedDescription)"))
        }
    }

    func cancelSecret(_ card: CardModel) {
        finishSecret(card, .fail("el usuario lo canceló"))
    }

    private func finishSecret(_ card: CardModel, _ response: FaroResponse) {
        guard let k = card.continuation else { return }
        card.continuation = nil
        k.resume(returning: response)
        close(card)
    }

    private func secretUsed(_ r: FaroRequest) {
        guard let name = r.name, !name.isEmpty, let meta = try? SecretStore.meta(name) else { return }
        closeSecretCards(name, kind: .secretConfirm)
        let how = r.exitCode == 0 ? "El comando terminó bien." : "El comando terminó con código \(r.exitCode)."
        let card = CardModel(kind: .secretConfirm, level: .yellow, title: "Se ha usado \(name)",
                             body: "\(how)\n¿Lo borro ya del disco? Si no, se borra solo a las \(Self.hhmm(meta.expires)).",
                             source: r.source, hwnd: r.hwnd, secretName: name)
        insert(card)
    }

    /// "Borrar ya" en la tarjeta de confirmación.
    func deleteSecretNow(_ card: CardModel) {
        if let name = card.secretName { SecretStore.delete(name) }
        close(card)
    }

    private func closeSecretCards(_ name: String?, kind: CardKind? = nil) {
        for c in cards where c.secretName == name && c.kind != .secretRequest && (kind == nil || c.kind == kind) {
            close(c)
        }
    }

    private func sweep() {
        for gone in SecretStore.sweepExpired() {
            FaroPaths.writeLog("secreto \(gone) caducado y borrado")
            closeSecretCards(gone)
        }
    }

    // MARK: - Historial y animación

    func showHistory() {
        missed = 0
        onShowHistory?()
        changed()
    }

    private func tick(_ seconds: Double) {
        for c in cards where c.kind == .notice && c.level == .green && c.total > 0 && !c.hovered {
            c.remaining -= seconds
            if c.remaining <= 0 {
                close(c)
                missed += 1
                changed()
            }
        }
    }

    private func insert(_ card: CardModel) {
        let index = cards.firstIndex { $0.priority < card.priority } ?? cards.count
        withAnimation(.easeOut(duration: 0.22)) {
            cards.insert(card, at: index)
        }
        changed()
    }

    private func changed() {
        onChange?()
    }

    static func hhmm(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// Rectángulos (en coordenadas de SwiftUI) donde hay contenido clicable.
@MainActor
final class HitRegions {
    var rects: [CGRect] = []
}
