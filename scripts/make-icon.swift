// Writes the Bazuca Transfer app icon as an Icon Composer bundle: swift scripts/make-icon.swift AppIcon.icon
// (gradient background, white up/down arrows on a frosted disc; macOS adds the shape, shadow and glass).
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.removeItem(at: dir)
try! FileManager.default.createDirectory(at: dir.appendingPathComponent("Assets"), withIntermediateDirectories: true)

// Same proportions as the old 824pt squircle drawing, scaled to the full 1024 canvas that macOS masks.
let size: CGFloat = 1024
let k = size / 824
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let disc = NSBezierPath(ovalIn: CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: 150 * k, dy: 150 * k))
NSColor.white.withAlphaComponent(0.18).setFill()
disc.fill()
NSColor.white.withAlphaComponent(0.35).setStroke()
disc.lineWidth = 6 * k
disc.stroke()

let config = NSImage.SymbolConfiguration(pointSize: 330 * k, weight: .bold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
let symbol = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
let s = symbol.size
symbol.draw(in: CGRect(x: (size - s.width) / 2, y: (size - s.height) / 2, width: s.width, height: s.height))
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("Assets/arrows.png"))

let json = """
    {
      "fill" : { "linear-gradient" : [ "srgb:1.00000,0.62000,0.20000,1.00000", "srgb:0.52000,0.25000,0.95000,1.00000" ] },
      "groups" : [
        {
          "layers" : [ { "image-name" : "arrows.png", "name" : "arrows" } ],
          "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
          "translucency" : { "enabled" : true, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : "shared" }
    }

    """
try! json.write(to: dir.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
