import AppKit

/// Light or dark Pólvora palette, or whichever the system uses.
enum Appearance: String, CaseIterable, Identifiable {
    case automatic = "auto", light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the system appearance.
    var nsAppearance: NSAppearance? {
        switch self {
        case .automatic: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Reads the "theme" setting, including the colour themes of version 1.2 and earlier.
    init(storedID: String?) {
        let legacyLight: Set = ["paper", "sorbet", "lagoon", "citrus", "bubblegum", "mojito", "sky", "lavender", "sunflower"]
        switch storedID {
        case nil, "auto": self = .automatic
        case let id? where id == "light" || legacyLight.contains(id): self = .light
        default: self = .dark
        }
    }
}
