import AppKit
#if EIRLO_DASHBOARD_PROCESS
import SwiftUI
#endif

enum EirloTheme {
    static func nativeTemperatureColor(_ value: Double) -> NSColor {
        switch value {
        case ..<55: .systemMint
        case ..<75: .systemOrange
        default: .systemRed
        }
    }
}

enum MenuTemperatureStyle {
    // A solid card keeps the temperature legible over light and dark windows.
    static let background = adaptiveColor(light: 0xE9E9E9, dark: 0x303035)
    static let secondaryText = adaptiveColor(light: 0x5C5C63, dark: 0xB7B7BF)

    private static let cool = adaptiveColor(light: 0x006F62, dark: 0x33D9BD)
    private static let warm = adaptiveColor(light: 0xA84B00, dark: 0xFF9A47)
    private static let hot = adaptiveColor(light: 0xB62935, dark: 0xFF727E)

    static func readingColor(_ temperature: Double?) -> NSColor {
        guard let temperature else { return secondaryText }
        switch temperature {
        case ..<55: return cool
        case ..<75: return warm
        default: return hot
        }
    }

    private static func adaptiveColor(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

#if EIRLO_DASHBOARD_PROCESS
extension EirloTheme {
    static let pagePadding: CGFloat = 28
    static let sectionSpacing: CGFloat = 24
    static let cornerRadius: CGFloat = 18
    static let cardPadding: CGFloat = 18

    static func color(named name: String) -> Color {
        switch name {
        case "orange": .orange
        case "purple": .purple
        case "blue": .blue
        case "green": .green
        case "cyan": .cyan
        case "pink": .pink
        case "indigo": .indigo
        case "teal": .teal
        default: .accentColor
        }
    }

    static func temperatureColor(_ value: Double) -> Color {
        Color(nsColor: nativeTemperatureColor(value))
    }
}

struct CardSurface: ViewModifier {
    var padding: CGFloat = EirloTheme.cardPadding

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: EirloTheme.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: EirloTheme.cornerRadius, style: .continuous)
                    .stroke(.white.opacity(0.09), lineWidth: 1)
            }
    }
}

extension View {
    func cardSurface(padding: CGFloat = EirloTheme.cardPadding) -> some View {
        modifier(CardSurface(padding: padding))
    }
}
#endif
