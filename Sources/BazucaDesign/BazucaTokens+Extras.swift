// BazucaTokens+Extras.swift · Pólvora v1.0
// Values the Swift generator leaves out of BazucaTokens.swift. The sizes and shadows already exist
// in tokens.json / bazuca.css; `scrim` is a proposal. Move them into tokens.json and the generator.
import CoreText
import SwiftUI

public extension BZ {
    /// Point sizes of the type scale (tokens.json › type.*.size), for AppKit text (NSFont).
    enum FontSize {
        public static let headline: CGFloat = 13
        public static let body: CGFloat = 13
        public static let callout: CGFloat = 12
        public static let caption: CGFloat = 11
    }

    /// bazuca.css › --bz-text-section: 11 px semibold, uppercase, +5 % tracking.
    static let sectionTracking: CGFloat = 0.55
}

public extension BZPalette {
    /// Proposal: dims the window behind an in-window alert.
    var scrim: Color { self == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.2) }

    /// bazuca.css › --bz-shadow-1/2/3.
    var shadow1: BZShadow { self == .dark ? BZShadow(opacity: 0.35, radius: 1, y: 1) : BZShadow(opacity: 0.08, radius: 1, y: 1) }
    var shadow2: BZShadow { self == .dark ? BZShadow(opacity: 0.35, radius: 7, y: 4) : BZShadow(opacity: 0.10, radius: 7, y: 4) }
    var shadow3: BZShadow { self == .dark ? BZShadow(opacity: 0.55, radius: 30, y: 22) : BZShadow(opacity: 0.20, radius: 30, y: 22) }
}

extension BZPalette: Equatable {
    public static func == (lhs: BZPalette, rhs: BZPalette) -> Bool { lhs.bgWindow == rhs.bgWindow }
}

public struct BZShadow {
    public let opacity: Double
    public let radius: CGFloat
    public let y: CGFloat

    public static let none = BZShadow(opacity: 0, radius: 0, y: 0)
}

public extension View {
    func bzShadow(_ shadow: BZShadow) -> some View {
        self.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
    }
}

public extension BZ {
    /// Makes Bricolage Grotesque and Silkscreen (Design/Polvora/Fonts) available to this process.
    /// Apps copy that folder to Contents/Resources/Fonts and call this once at launch.
    static func registerFonts(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["ttf", "otf"].contains(file.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}
