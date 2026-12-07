import SwiftUI
import FaroKit

/// Preferencia para registrar dónde está cada tarjeta (ver PassthroughHostingView).
struct HitRectKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

/// Tarjeta de aviso o de secreto. Mismo diseño que CardControl.xaml: franja de color, cabecera, título,
/// cuerpo, botones y, en los verdes, una barra de cuenta atrás.
struct CardView: View {
    @ObservedObject var card: CardModel
    let model: NoticeModel

    @State private var secret = ""
    @State private var timeHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(card.accent)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 0) {
                header
                Text(card.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.textMain)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.trailing, 6)

                if let body = card.body, !body.trimmingCharacters(in: .whitespaces).isEmpty {
                    bodyText(body)
                }

                if card.kind == .secretRequest {
                    SecureField("", text: $secret)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.fieldBg))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.fieldBorder, lineWidth: 1))
                        .padding(.top, 10)
                        .padding(.trailing, 6)
                        .onSubmit { submitSecret(from: "return") }
                        .onExitCommand { model.cancelSecret(card) }
                        .help("No se muestra ni pasa por el chat")
                }

                actions

                if card.kind == .notice && card.level == .green {
                    countdown
                }
            }
            .padding(.leading, 12)
            .padding(.top, 9)
            .padding(.trailing, 8)
            .padding(.bottom, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)  // la altura es la del contenido, no la del espacio disponible
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.cardBg))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(card.accent.opacity(0.31), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
        .padding(.top, 10)
        .onHover { card.hovered = $0 }
        .background(GeometryReader { g in
            Color.clear.preference(key: HitRectKey.self, value: [g.frame(in: .named("stack"))])
        })
        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .trailing).combined(with: .opacity)))
    }

    private var header: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(card.accent)
                .frame(width: 8, height: 8)
                .padding(.trailing, 8)
            Text(card.headerText)
                .font(.system(size: 11))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(NoticeModel.hhmm(card.time))
                .font(.system(size: 11))
                .foregroundColor(Theme.muted)
                .underline(card.kind == .notice && timeHovered)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .onHover { timeHovered = $0 }
                .onTapGesture {
                    if card.kind == .notice { model.closeFromTime(card) }
                }
                .help(card.kind == .notice ? "Cerrar todos los avisos «\(Theme.label(card.level))» o inferiores" : "")
            Button(action: closeTapped) {
                Text("✕")
            }
            .buttonStyle(IconButtonStyle())
            .help("Cerrar")
        }
    }

    @ViewBuilder
    private func bodyText(_ body: String) -> some View {
        let text = Text(body)
            .font(.system(size: 12.5))
            .foregroundColor(Theme.textBody)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        if estimatedLines(body) * 18 > 160 {
            ScrollView(.vertical) { text }
                .frame(height: 160)
                .padding(.top, 4)
                .padding(.trailing, 6)
        } else {
            text
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .padding(.trailing, 6)
        }
    }

    /// Calcula la altura aproximada del cuerpo para decidir si necesita desplazamiento.
    private func estimatedLines(_ body: String) -> Int {
        body.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, Int((Double($1.count) / 52).rounded(.up))) }
    }

    @ViewBuilder
    private var actions: some View {
        switch card.kind {
        case .notice:
            if card.hwnd != 0 {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Button("Ir a la ventana  ↗") { model.goTo(card) }
                        .buttonStyle(FlatButtonStyle())
                }
                .padding(.top, 10)
                .padding(.trailing, 6)
            }
        case .secretRequest:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Cancelar") { model.cancelSecret(card) }
                    .buttonStyle(FlatButtonStyle())
                Button("Guardar") { submitSecret(from: "boton") }
                    .buttonStyle(FlatButtonStyle(fill: card.accent, text: .white, semibold: true))
            }
            .padding(.top, 10)
            .padding(.trailing, 6)
        case .secretConfirm:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Conservar") { model.close(card) }
                    .buttonStyle(FlatButtonStyle())
                Button("Borrar ya") { model.deleteSecretNow(card) }
                    .buttonStyle(FlatButtonStyle(fill: card.accent, text: .white, semibold: true))
            }
            .padding(.top, 10)
            .padding(.trailing, 6)
        }
    }

    private var countdown: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.12))
                Rectangle()
                    .fill(card.accent)
                    .frame(width: g.size.width * max(0, card.remaining / max(card.total, 0.001)))
            }
        }
        .frame(height: 2)
        .clipShape(Capsule())
        .padding(.top, 10)
        .padding(.trailing, 6)
    }

    private func closeTapped() {
        switch card.kind {
        case .notice: model.close(card)
        case .secretRequest: model.cancelSecret(card)
        case .secretConfirm: model.close(card)
        }
    }

    private func submitSecret(from origin: String) {
        let value = secret
        FaroPaths.writeLog("secreto: envío desde \(origin), \(value.count) caracteres")
        guard !value.isEmpty else { return }
        secret = ""
        model.submitSecret(card, value: value)
    }
}

/// Pastilla "↺ N completados · historial" que aparece cuando hay verdes cerrados solos.
struct PillView: View {
    let count: Int
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Text(count == 1 ? "↺ 1 completado · historial" : "↺ \(count) completados · historial")
            .font(.system(size: 11))
            .foregroundColor(hovered ? .white : Theme.muted)
            .padding(.horizontal, 10)
            .padding(.top, 3)
            .padding(.bottom, 4)
            .background(RoundedRectangle(cornerRadius: 11).fill(Theme.pillBg))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color(hex: Theme.green, alpha: 0x40 / 255), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 11))
            .onHover { hovered = $0 }
            .onTapGesture(perform: action)
            .help("Abrir historial (⌃⌥F)")
            .background(GeometryReader { g in
                Color.clear.preference(key: HitRectKey.self, value: [g.frame(in: .named("stack"))])
            })
    }
}
