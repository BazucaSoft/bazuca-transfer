import AppKit
import Observation

/// Preferences shared live by every window.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    enum ServersLayout: String { case grid, list }

    var showHidden = UserDefaults.standard.bool(forKey: "showHidden") {
        didSet { UserDefaults.standard.set(showHidden, forKey: "showHidden") }
    }

    /// Light, dark, or as the system is set.
    var appearance = Appearance(storedID: UserDefaults.standard.string(forKey: "theme")) {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "theme")
            applyAppearance()
        }
    }

    /// Set on the whole app rather than with preferredColorScheme, which leaves a window that was
    /// forced light or dark as it was until it next redraws (going back to Automatic, say).
    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    var serversLayout = ServersLayout(rawValue: UserDefaults.standard.string(forKey: "serversLayout") ?? "") ?? .grid {
        didSet { UserDefaults.standard.set(serversLayout.rawValue, forKey: "serversLayout") }
    }
}

/// Custom server icons: square PNGs in Application Support/Bazuca Transfer/Icons.
@MainActor
enum ServerIcons {
    private static let directory: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bazuca Transfer/Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static var cache: [String: NSImage] = [:]

    static func image(named file: String?) -> NSImage? {
        guard let file else { return nil }
        if let hit = cache[file] { return hit }
        let image = NSImage(contentsOf: directory.appendingPathComponent(file))
        cache[file] = image
        return image
    }

    /// Crops `source` to a centred square, scales it to 256 px and stores it.
    /// Returns the new file name.
    static func store(_ source: NSImage) -> String? {
        let side: CGFloat = 256
        guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let crop = min(cg.width, cg.height)
        let rect = CGRect(x: (cg.width - crop) / 2, y: (cg.height - crop) / 2, width: crop, height: crop)
        guard let square = cg.cropping(to: rect),
              let ctx = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let scaled = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: scaled).representation(using: .png, properties: [:])
        else { return nil }
        let file = UUID().uuidString + ".png"
        do {
            try png.write(to: directory.appendingPathComponent(file))
        } catch {
            return nil
        }
        return file
    }

    static func remove(_ file: String?) {
        guard let file else { return }
        cache[file] = nil
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
    }
}
