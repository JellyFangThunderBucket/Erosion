import SwiftUI
import UIKit

enum ChromatikAppearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
    case dracula = "Dracula"
    case nord = "Nord"
    case monokai = "Monokai"
    case pro = "CHROMATIKAI PRO"
    case classic = "Classic"

    var id: Self { self }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light, .classic: .light
        case .dark, .dracula, .nord, .monokai, .pro: .dark
        }
    }

    var palette: ChromatikPalette {
        switch self {
        case .system:
            ChromatikPalette(
                canvas: Color(uiColor: .systemGroupedBackground),
                panel: Color(uiColor: .secondarySystemGroupedBackground),
                accent: Color(uiColor: .systemTeal),
                highlight: Color(uiColor: .systemOrange),
                signal: Color(uiColor: .systemPink)
            )
        case .light: ChromatikPalette(0xEEF1F4, 0xFFFFFF, 0x086B77, 0x8D5F20, 0xA82758)
        case .dark: ChromatikPalette(0x14171A, 0x20262A, 0x7DDCE1, 0xEED68A, 0xF7A2BD)
        case .dracula: ChromatikPalette(0x282A36, 0x343746, 0xBD93F9, 0xF1FA8C, 0xFF79C6)
        case .nord: ChromatikPalette(0x2E3440, 0x3B4252, 0x88C0D0, 0xEBCB8B, 0xD6A7C5)
        case .monokai: ChromatikPalette(0x272822, 0x363830, 0xA6E22E, 0xE6DB74, 0xF92672)
        case .pro: ChromatikPalette(0x171A1E, 0x23272D, 0x99EFEA, 0xF4E39B, 0xF3B2D2)
        case .classic: ChromatikPalette(0xE4E7ED, 0xF5F6F8, 0x154889, 0x804F12, 0x8C3755)
        }
    }
}

struct ChromatikPalette {
    let canvas: Color
    let panel: Color
    let accent: Color
    let highlight: Color
    let signal: Color

    init(canvas: Color, panel: Color, accent: Color, highlight: Color, signal: Color) {
        self.canvas = canvas
        self.panel = panel
        self.accent = accent
        self.highlight = highlight
        self.signal = signal
    }

    init(_ canvas: UInt32, _ panel: UInt32, _ accent: UInt32, _ highlight: UInt32, _ signal: UInt32) {
        self.init(canvas: Self.color(canvas), panel: Self.color(panel), accent: Self.color(accent),
                  highlight: Self.color(highlight), signal: Self.color(signal))
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }
}

private struct ChromatikAppearanceKey: EnvironmentKey {
    static let defaultValue = ChromatikAppearance.system
}

extension EnvironmentValues {
    var chromatikAppearance: ChromatikAppearance {
        get { self[ChromatikAppearanceKey.self] }
        set { self[ChromatikAppearanceKey.self] = newValue }
    }
}

private struct ChromatikSurface: ViewModifier {
    @Environment(\.chromatikAppearance) private var appearance

    func body(content: Content) -> some View {
        let palette = appearance.palette
        content
            .scrollContentBackground(.hidden)
            .background(palette.canvas)
            .toolbarBackground(palette.panel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

extension View {
    func chromatikWorkspace() -> some View {
        modifier(ChromatikSurface())
    }
}
