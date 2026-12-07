import SwiftUI
import AppKit
import FaroKit

/// Colores y estilos tomados de App.xaml y CardControl.xaml.cs de la versión de Windows.
enum Theme {
    static let green = 0x3FB950
    static let yellow = 0xE3A41C
    static let red = 0xF85149
    static let purple = 0xA371F7

    static let cardBg = Color(hex: 0x1B1D21, alpha: 0xF5 / 255)
    static let pillBg = Color(hex: 0x1B1D21, alpha: 0xE6 / 255)
    static let muted = Color(hex: 0x8B9098)
    static let textMain = Color(hex: 0xF0F2F5)
    static let textBody = Color(hex: 0xC5C9CF)
    static let buttonBg = Color(hex: 0x2C2F36)
    static let buttonText = Color(hex: 0xE6E8EB)
    static let fieldBg = Color(hex: 0x121316)
    static let fieldBorder = Color(hex: 0x3A3E46)
    static let historyBg = Color(hex: 0x141619)
    static let entryBg = Color(hex: 0x1C1E23)

    static func hex(for level: Level) -> Int {
        switch level {
        case .green: return green
        case .yellow: return yellow
        case .red: return red
        }
    }

    static func color(_ level: Level) -> Color { Color(hex: hex(for: level)) }

    static func label(_ level: Level) -> String {
        switch level {
        case .green: return "Completado"
        case .yellow: return "Atención"
        case .red: return "Crítico"
        }
    }
}

extension Color {
    init(hex: Int, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

/// Botón plano (estilo FlatButton de App.xaml).
struct FlatButtonStyle: ButtonStyle {
    var fill: Color = Theme.buttonBg
    var text: Color = Theme.buttonText
    var semibold = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: semibold ? .semibold : .regular))
            .foregroundColor(text)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Botón de icono (IconButton): gris, blanco al pasar el ratón.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundColor(Theme.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
    }
}
