// BazucaTokens.swift · Sistema de design Pólvora v1.0 · Bazuca Soft
// Gerado a partir de tokens.json. Não editar à mão: alterar tokens.json e regenerar.
import SwiftUI

public enum BZ {
    // MARK: Espaçamento (base 4)
    public enum Space {
        public static let s0: CGFloat = 0
        public static let s05: CGFloat = 2
        public static let s1: CGFloat = 4
        public static let s2: CGFloat = 8
        public static let s3: CGFloat = 12
        public static let s4: CGFloat = 16
        public static let s5: CGFloat = 20
        public static let s6: CGFloat = 24
        public static let s8: CGFloat = 32
        public static let s10: CGFloat = 40
        public static let s12: CGFloat = 48
        public static let s16: CGFloat = 64
    }

    // MARK: Raios (concêntricos: interior = exterior − padding)
    public enum Radius {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 6
        public static let md: CGFloat = 8
        public static let lg: CGFloat = 12
        public static let xl: CGFloat = 16
        public static let xxl: CGFloat = 20
        public static let pill: CGFloat = 999
    }

    // MARK: Tamanhos
    public enum Size {
        public static let controlSm: CGFloat = 24
        public static let controlMd: CGFloat = 30
        public static let controlLg: CGFloat = 38
        public static let rowCompact: CGFloat = 26
        public static let rowRegular: CGFloat = 30
        public static let rowComfortable: CGFloat = 38
        public static let rowTwoLine: CGFloat = 48
        public static let toolbarHeight: CGFloat = 52
        public static let tabbarHeight: CGFloat = 36
        public static let statusbarHeight: CGFloat = 26
        public static let sidebarWidth: CGFloat = 232
        public static let sidebarMin: CGFloat = 200
        public static let sidebarMax: CGFloat = 320
        public static let iconSm: CGFloat = 14
        public static let iconMd: CGFloat = 16
        public static let iconLg: CGFloat = 20
        public static let hitMin: CGFloat = 24
        public static let trafficSize: CGFloat = 12
        public static let trafficGap: CGFloat = 8
        public static let trafficInset: CGFloat = 20
        public static let toolbarLeading: CGFloat = 92
        public static let windowMinWidth: CGFloat = 720
        public static let windowMinHeight: CGFloat = 480
    }

    // MARK: Movimento
    public enum Motion {
        public static let fast: Double = 0.12
        public static let base: Double = 0.20
        public static let slow: Double = 0.32
        public static let standard = Animation.timingCurve(0.2, 0, 0, 1, duration: base)
        public static let spring = Animation.spring(response: 0.32, dampingFraction: 0.72)
    }

    // MARK: Tipografia
    public enum Font {
        public static let display = SwiftUI.Font.custom("BricolageGrotesque-Bold", size: 30)  // linha 36
        public static let title1 = SwiftUI.Font.system(size: 22, weight: .semibold)  // linha 28
        public static let title2 = SwiftUI.Font.system(size: 17, weight: .semibold)  // linha 22
        public static let title3 = SwiftUI.Font.system(size: 15, weight: .semibold)  // linha 20
        public static let headline = SwiftUI.Font.system(size: 13, weight: .semibold)  // linha 18
        public static let body = SwiftUI.Font.system(size: 13, weight: .regular)  // linha 18
        public static let callout = SwiftUI.Font.system(size: 12, weight: .regular)  // linha 16
        public static let caption = SwiftUI.Font.system(size: 11, weight: .medium)  // linha 14
        public static let section = SwiftUI.Font.system(size: 11, weight: .semibold)  // linha 14
        public static let mono = SwiftUI.Font.system(size: 12, weight: .regular, design: .monospaced)  // linha 18
        public static let terminal = SwiftUI.Font.system(size: 13, weight: .regular, design: .monospaced)  // linha 20
        public static let pixel = SwiftUI.Font.custom("Silkscreen-Regular", size: 11)
    }

    // MARK: Etiquetas de cor (iguais nos dois temas)
    public enum Label: String, CaseIterable {
        case amber, coral, pink, violet, blue, teal, green, graphite
        public var color: Color {
            switch self {
            case .amber: return Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 1)
            case .coral: return Color(.sRGB, red: 1.0000, green: 0.4784, blue: 0.3490, opacity: 1)
            case .pink: return Color(.sRGB, red: 0.9412, green: 0.4196, blue: 0.7216, opacity: 1)
            case .violet: return Color(.sRGB, red: 0.6078, green: 0.4824, blue: 1.0000, opacity: 1)
            case .blue: return Color(.sRGB, red: 0.3098, green: 0.6078, blue: 1.0000, opacity: 1)
            case .teal: return Color(.sRGB, red: 0.1843, green: 0.7686, blue: 0.6980, opacity: 1)
            case .green: return Color(.sRGB, red: 0.3608, green: 0.7686, blue: 0.4157, opacity: 1)
            case .graphite: return Color(.sRGB, red: 0.5412, green: 0.5686, blue: 0.6196, opacity: 1)
            }
        }
    }
}

// MARK: Cores semânticas por tema
public struct BZPalette {
    public let bgWindow: Color
    public let bgContent: Color
    public let surface1: Color
    public let surface2: Color
    public let surface3: Color
    public let field: Color
    public let fillHover: Color
    public let fillPressed: Color
    public let fillTrack: Color
    public let border: Color
    public let borderStrong: Color
    public let separator: Color
    public let text: Color
    public let text2: Color
    public let text3: Color
    public let textDisabled: Color
    public let accent: Color
    public let accentHover: Color
    public let accentPressed: Color
    public let onAccent: Color
    public let accentText: Color
    public let accentSoft: Color
    public let selection: Color
    public let selectionInactive: Color
    public let focusRing: Color
    public let success: Color
    public let successSoft: Color
    public let warning: Color
    public let warningSoft: Color
    public let danger: Color
    public let dangerSoft: Color
    public let info: Color
    public let infoSoft: Color
    public let dangerSolid: Color
    public let onDanger: Color
    public let inverseBg: Color
    public let inverseText: Color
    public let glassBg: Color
    public let glassBgThin: Color
    public let glassBorder: Color
    public let glassHighlight: Color

    public static let dark = BZPalette(
        bgWindow: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1059, opacity: 1),
        bgContent: Color(.sRGB, red: 0.0980, green: 0.1098, blue: 0.1333, opacity: 1),
        surface1: Color(.sRGB, red: 0.1216, green: 0.1373, blue: 0.1647, opacity: 1),
        surface2: Color(.sRGB, red: 0.1529, green: 0.1725, blue: 0.2078, opacity: 1),
        surface3: Color(.sRGB, red: 0.1922, green: 0.2157, blue: 0.2588, opacity: 1),
        field: Color(.sRGB, red: 0.0000, green: 0.0000, blue: 0.0000, opacity: 0.28),
        fillHover: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.06),
        fillPressed: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.1),
        fillTrack: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.12),
        border: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.09),
        borderStrong: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.17),
        separator: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.07),
        text: Color(.sRGB, red: 0.9333, green: 0.9412, blue: 0.9569, opacity: 1),
        text2: Color(.sRGB, red: 0.6627, green: 0.6863, blue: 0.7373, opacity: 1),
        text3: Color(.sRGB, red: 0.5686, green: 0.5961, blue: 0.6510, opacity: 1),
        textDisabled: Color(.sRGB, red: 0.3608, green: 0.3843, blue: 0.4392, opacity: 1),
        accent: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 1),
        accentHover: Color(.sRGB, red: 1.0000, green: 0.7255, blue: 0.2510, opacity: 1),
        accentPressed: Color(.sRGB, red: 0.8902, green: 0.5882, blue: 0.0784, opacity: 1),
        onAccent: Color(.sRGB, red: 0.1333, green: 0.0784, blue: 0.0000, opacity: 1),
        accentText: Color(.sRGB, red: 1.0000, green: 0.7569, blue: 0.3608, opacity: 1),
        accentSoft: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 0.16),
        selection: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 0.22),
        selectionInactive: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.08),
        focusRing: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 0.55),
        success: Color(.sRGB, red: 0.2353, green: 0.7961, blue: 0.6510, opacity: 1),
        successSoft: Color(.sRGB, red: 0.2353, green: 0.7961, blue: 0.6510, opacity: 0.16),
        warning: Color(.sRGB, red: 1.0000, green: 0.6039, blue: 0.3412, opacity: 1),
        warningSoft: Color(.sRGB, red: 1.0000, green: 0.6039, blue: 0.3412, opacity: 0.16),
        danger: Color(.sRGB, red: 1.0000, green: 0.4196, blue: 0.4078, opacity: 1),
        dangerSoft: Color(.sRGB, red: 1.0000, green: 0.4196, blue: 0.4078, opacity: 0.16),
        info: Color(.sRGB, red: 0.4157, green: 0.6824, blue: 1.0000, opacity: 1),
        infoSoft: Color(.sRGB, red: 0.4157, green: 0.6824, blue: 1.0000, opacity: 0.16),
        dangerSolid: Color(.sRGB, red: 0.8392, green: 0.2275, blue: 0.2157, opacity: 1),
        onDanger: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 1),
        inverseBg: Color(.sRGB, red: 0.9451, green: 0.9490, blue: 0.9608, opacity: 1),
        inverseText: Color(.sRGB, red: 0.0902, green: 0.0980, blue: 0.1176, opacity: 1),
        glassBg: Color(.sRGB, red: 0.1333, green: 0.1490, blue: 0.1804, opacity: 0.58),
        glassBgThin: Color(.sRGB, red: 0.1333, green: 0.1490, blue: 0.1804, opacity: 0.38),
        glassBorder: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.12),
        glassHighlight: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.16)
    )

    public static let light = BZPalette(
        bgWindow: Color(.sRGB, red: 0.9569, green: 0.9529, blue: 0.9373, opacity: 1),
        bgContent: Color(.sRGB, red: 0.9843, green: 0.9804, blue: 0.9725, opacity: 1),
        surface1: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 1),
        surface2: Color(.sRGB, red: 0.9451, green: 0.9412, blue: 0.9255, opacity: 1),
        surface3: Color(.sRGB, red: 0.9059, green: 0.8980, blue: 0.8784, opacity: 1),
        field: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 1),
        fillHover: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.05),
        fillPressed: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.09),
        fillTrack: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.12),
        border: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.11),
        borderStrong: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.2),
        separator: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.08),
        text: Color(.sRGB, red: 0.0902, green: 0.0980, blue: 0.1176, opacity: 1),
        text2: Color(.sRGB, red: 0.3294, green: 0.3529, blue: 0.4039, opacity: 1),
        text3: Color(.sRGB, red: 0.3922, green: 0.4157, blue: 0.4667, opacity: 1),
        textDisabled: Color(.sRGB, red: 0.6510, green: 0.6667, blue: 0.7020, opacity: 1),
        accent: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 1),
        accentHover: Color(.sRGB, red: 1.0000, green: 0.7137, blue: 0.2392, opacity: 1),
        accentPressed: Color(.sRGB, red: 0.8784, green: 0.5804, blue: 0.0706, opacity: 1),
        onAccent: Color(.sRGB, red: 0.1333, green: 0.0784, blue: 0.0000, opacity: 1),
        accentText: Color(.sRGB, red: 0.6039, green: 0.3451, blue: 0.0000, opacity: 1),
        accentSoft: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 0.18),
        selection: Color(.sRGB, red: 0.9686, green: 0.6627, blue: 0.1569, opacity: 0.26),
        selectionInactive: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.07),
        focusRing: Color(.sRGB, red: 0.8784, green: 0.5804, blue: 0.0706, opacity: 0.55),
        success: Color(.sRGB, red: 0.0588, green: 0.4902, blue: 0.3882, opacity: 1),
        successSoft: Color(.sRGB, red: 0.0588, green: 0.4902, blue: 0.3882, opacity: 0.12),
        warning: Color(.sRGB, red: 0.6627, green: 0.3216, blue: 0.0588, opacity: 1),
        warningSoft: Color(.sRGB, red: 0.6627, green: 0.3216, blue: 0.0588, opacity: 0.12),
        danger: Color(.sRGB, red: 0.7882, green: 0.2275, blue: 0.2157, opacity: 1),
        dangerSoft: Color(.sRGB, red: 0.7882, green: 0.2275, blue: 0.2157, opacity: 0.11),
        info: Color(.sRGB, red: 0.1216, green: 0.4000, blue: 0.8000, opacity: 1),
        infoSoft: Color(.sRGB, red: 0.1216, green: 0.4000, blue: 0.8000, opacity: 0.11),
        dangerSolid: Color(.sRGB, red: 0.8392, green: 0.2275, blue: 0.2157, opacity: 1),
        onDanger: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 1),
        inverseBg: Color(.sRGB, red: 0.1373, green: 0.1490, blue: 0.1765, opacity: 1),
        inverseText: Color(.sRGB, red: 0.9569, green: 0.9608, blue: 0.9686, opacity: 1),
        glassBg: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.62),
        glassBgThin: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.42),
        glassBorder: Color(.sRGB, red: 0.0784, green: 0.0863, blue: 0.1176, opacity: 0.1),
        glassHighlight: Color(.sRGB, red: 1.0000, green: 1.0000, blue: 1.0000, opacity: 0.85)
    )

}

private struct BZPaletteKey: EnvironmentKey { static let defaultValue = BZPalette.dark }
public extension EnvironmentValues {
    var bz: BZPalette { get { self[BZPaletteKey.self] } set { self[BZPaletteKey.self] = newValue } }
}

/// Aplicar na raiz da cena: segue o aspeto do sistema automaticamente.
public struct BZThemeRoot: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    public func body(content: Content) -> some View {
        content.environment(\.bz, scheme == .dark ? .dark : .light)
            .tint(BZPalette.dark.accent)
    }
}
public extension View { func bazucaTheme() -> some View { modifier(BZThemeRoot()) } }
