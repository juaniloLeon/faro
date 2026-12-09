import SwiftUI
import AppKit
import FaroKit

@MainActor
final class HistoryModel: ObservableObject {
    @Published var showAll = false
    @Published private(set) var entries: [HistoryEntry] = []

    func reload() {
        entries = HistoryStore.load()
    }

    /// Por defecto solo los completados (verdes), como en Windows.
    var visible: [HistoryEntry] {
        showAll ? entries : entries.filter { $0.kind == "Notice" && $0.level == "Green" }
    }

    func clear() {
        HistoryStore.clear()
        reload()
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(dayGroups, id: \.day) { group in
                        Text(dayTitle(group.day))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Theme.muted)
                            .padding(.leading, 2)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                        ForEach(group.entries) { entry in
                            EntryView(entry: entry)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .frame(minWidth: 540, minHeight: 680)
        .background(Theme.historyBg)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.showAll ? "Todos los avisos" : "Completados")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Theme.textMain)
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted)
            }
            Spacer(minLength: 12)
            Button(model.showAll ? "Solo completados" : "Ver todo") { model.showAll.toggle() }
                .buttonStyle(FlatButtonStyle())
            Button("Vaciar") { confirmClear() }
                .buttonStyle(FlatButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var summary: String {
        let n = model.visible.count
        return n == 0 ? "Nada por aquí todavía" : "\(n) · más recientes arriba"
    }

    private struct DayGroup { let day: Date; let entries: [HistoryEntry] }

    private var dayGroups: [DayGroup] {
        var groups: [DayGroup] = []
        for e in model.visible {
            let day = Calendar.current.startOfDay(for: e.time)
            if let last = groups.last, last.day == day {
                groups[groups.count - 1] = DayGroup(day: day, entries: last.entries + [e])
            } else {
                groups.append(DayGroup(day: day, entries: [e]))
            }
        }
        return groups
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Hoy" }
        if cal.isDateInYesterday(day) { return "Ayer" }
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "EEEE d MMM"
        return f.string(from: day).capitalized
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "¿Vaciar todo el historial?"
        alert.addButton(withTitle: "Vaciar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn { model.clear() }
    }
}

private struct EntryView: View {
    let entry: HistoryEntry

    var body: some View {
        let secret = entry.kind != "Notice"
        let level = Level.parse(entry.level.lowercased())
        let color = secret ? Color(hex: Theme.purple) : Theme.color(level)
        let label = secret ? "Secreto" : Theme.label(level)
        let exists = WindowActivator.exists(entry.hwnd)

        HStack(spacing: 0) {
            Rectangle()
                .fill(color.opacity(0.25))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                        .padding(.trailing, 8)
                    Text(entry.source.map { $0.isEmpty ? label : "\(label) · \($0)" } ?? label)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(NoticeModel.hhmm(entry.time))
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted)
                }
                Text(entry.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.textMain)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                if let body = entry.body, !body.isEmpty {
                    Text(body)
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.textBody)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                }
                if exists {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Button("Ir a la ventana  ↗") { _ = WindowActivator.activate(entry.hwnd) }
                            .buttonStyle(FlatButtonStyle())
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.entryBg))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.bottom, 6)
    }
}

/// Ventana del historial (equivale a HistoryWindow.xaml).
@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model = HistoryModel()
    var onClose: (() -> Void)?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Faro · historial"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(hex: 0x141619)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HistoryView(model: model))
        window.setContentSize(NSSize(width: 540, height: 680))
        window.center()
        window.delegate = self
    }

    func show() {
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
