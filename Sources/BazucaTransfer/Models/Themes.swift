import AppKit
import SwiftUI

/// A colour scheme for the whole interface. The window chrome (toolbar and
/// pane headers) can carry a colour of its own, Transmit-style, while file
/// lists stay calm so names remain easy to read.
struct AppTheme: Identifiable, Equatable {
    enum Base { case light, dark }

    let id: String
    let name: String
    /// nil follows the system appearance.
    let base: Base?
    /// Toolbar and pane headers, top to bottom.
    let chrome: [Color]
    /// File lists, server grid, status bars.
    let background: Color
    /// Selection, the active pane's edge, progress.
    let accent: Color

    var colorScheme: ColorScheme? {
        switch base {
        case .light: .light
        case .dark: .dark
        case nil: nil
        }
    }

    var chromeStyle: LinearGradient {
        LinearGradient(colors: chrome, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func == (lhs: AppTheme, rhs: AppTheme) -> Bool { lhs.id == rhs.id }
}

extension AppTheme {
    private static let system = Color(nsColor: .controlBackgroundColor)

    /// The default: plain macOS colours, light or dark as the system is set.
    static let automatic = AppTheme(id: "auto", name: "Automatic", base: nil,
                                    chrome: [system], background: system, accent: .accentColor)

    static let light: [AppTheme] = [
        AppTheme(id: "light", name: "Light", base: .light,
                 chrome: [system], background: system, accent: .accentColor),
        AppTheme(id: "paper", name: "Paper", base: .light,
                 chrome: [Color(hex: 0xF1E9D8), Color(hex: 0xEDE2CC)],
                 background: Color(hex: 0xFCF9F2), accent: Color(hex: 0xC0662B)),
        AppTheme(id: "sorbet", name: "Sorbet", base: .light,
                 chrome: [Color(hex: 0xFFC9D9), Color(hex: 0xFFDDBB)],
                 background: Color(hex: 0xFFF8F8), accent: Color(hex: 0xEC3F78)),
        AppTheme(id: "lagoon", name: "Lagoon", base: .light,
                 chrome: [Color(hex: 0xA9E6EA), Color(hex: 0xBDD9FF)],
                 background: Color(hex: 0xF5FBFC), accent: Color(hex: 0x0A8F99)),
        AppTheme(id: "citrus", name: "Citrus", base: .light,
                 chrome: [Color(hex: 0xFFE27A), Color(hex: 0xFFBE6B)],
                 background: Color(hex: 0xFFFDF5), accent: Color(hex: 0xE2630F)),
    ]

    static let dark: [AppTheme] = [
        AppTheme(id: "dark", name: "Dark", base: .dark,
                 chrome: [system], background: system, accent: .accentColor),
        AppTheme(id: "graphite", name: "Graphite", base: .dark,
                 chrome: [Color(hex: 0x2B2C30), Color(hex: 0x26272B)],
                 background: Color(hex: 0x1B1C1F), accent: Color(hex: 0x9AA5BA)),
        AppTheme(id: "midnight", name: "Midnight", base: .dark,
                 chrome: [Color(hex: 0x1A2747), Color(hex: 0x1D3157)],
                 background: Color(hex: 0x0F1626), accent: Color(hex: 0x4D8EFF)),
        AppTheme(id: "forest", name: "Forest", base: .dark,
                 chrome: [Color(hex: 0x1D3828), Color(hex: 0x234530)],
                 background: Color(hex: 0x111A14), accent: Color(hex: 0x4CC38A)),
        AppTheme(id: "ember", name: "Ember", base: .dark,
                 chrome: [Color(hex: 0x47200F), Color(hex: 0x5E2C11)],
                 background: Color(hex: 0x1B1311), accent: Color(hex: 0xFF8A3D)),
        AppTheme(id: "synthwave", name: "Synthwave", base: .dark,
                 chrome: [Color(hex: 0x4B1D72), Color(hex: 0x7C1C5E)],
                 background: Color(hex: 0x170E24), accent: Color(hex: 0xFF4FD8)),
    ]

    /// Louder themes: the file lists themselves are coloured, not just the chrome.
    static let lightBold: [AppTheme] = [
        AppTheme(id: "bubblegum", name: "Bubblegum", base: .light,
                 chrome: [Color(hex: 0xFF7EB6), Color(hex: 0xFF9F7A)],
                 background: Color(hex: 0xFFE1EE), accent: Color(hex: 0xD6246E)),
        AppTheme(id: "mojito", name: "Mojito", base: .light,
                 chrome: [Color(hex: 0x7EE0A1), Color(hex: 0xBDEB7A)],
                 background: Color(hex: 0xE2F7E8), accent: Color(hex: 0x138F4C)),
        AppTheme(id: "sky", name: "Sky", base: .light,
                 chrome: [Color(hex: 0x74C6FF), Color(hex: 0x93A9FF)],
                 background: Color(hex: 0xE0EFFF), accent: Color(hex: 0x1E6BDB)),
        AppTheme(id: "lavender", name: "Lavender", base: .light,
                 chrome: [Color(hex: 0xBBA4FF), Color(hex: 0xE3A8F4)],
                 background: Color(hex: 0xEEE6FF), accent: Color(hex: 0x7140E6)),
        AppTheme(id: "sunflower", name: "Sunflower", base: .light,
                 chrome: [Color(hex: 0xFFD23F), Color(hex: 0xFFA41C)],
                 background: Color(hex: 0xFFF1C2), accent: Color(hex: 0xBF5A00)),
    ]

    static let darkBold: [AppTheme] = [
        AppTheme(id: "ocean", name: "Ocean", base: .dark,
                 chrome: [Color(hex: 0x0B4F8A), Color(hex: 0x0E70AD)],
                 background: Color(hex: 0x0A2742), accent: Color(hex: 0x3FC1FF)),
        AppTheme(id: "grape", name: "Grape", base: .dark,
                 chrome: [Color(hex: 0x5B21B6), Color(hex: 0x7C3AED)],
                 background: Color(hex: 0x261244), accent: Color(hex: 0xC08BFF)),
        AppTheme(id: "cherry", name: "Cherry", base: .dark,
                 chrome: [Color(hex: 0x8B1538), Color(hex: 0xB3204A)],
                 background: Color(hex: 0x330E1A), accent: Color(hex: 0xFF5C8A)),
        AppTheme(id: "terminal", name: "Terminal", base: .dark,
                 chrome: [Color(hex: 0x0F4020), Color(hex: 0x15602F)],
                 background: Color(hex: 0x06180D), accent: Color(hex: 0x39FF88)),
        AppTheme(id: "volcano", name: "Volcano", base: .dark,
                 chrome: [Color(hex: 0x9A2A0A), Color(hex: 0xC2410C)],
                 background: Color(hex: 0x2C1208), accent: Color(hex: 0xFFB020)),
        AppTheme(id: "aurora", name: "Aurora", base: .dark,
                 chrome: [Color(hex: 0x0F766E), Color(hex: 0x6D28D9)],
                 background: Color(hex: 0x0F1C30), accent: Color(hex: 0x5EEAD4)),
    ]

    static let all: [AppTheme] = [automatic] + light + dark + lightBold + darkBold

    static func named(_ id: String) -> AppTheme { all.first { $0.id == id } ?? automatic }
}

/// Colours the views draw with. Reading them inside `body` subscribes the
/// view to theme changes, so switching themes repaints every window.
@MainActor
enum Theme {
    static var current: AppTheme { AppSettings.shared.theme }
    static var background: Color { current.background }
    static var chrome: LinearGradient { current.chromeStyle }
    static var accent: Color { current.accent }
    static let hairline = Color.primary.opacity(0.09)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
