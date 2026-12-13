// Renders Resources/AppIcon.icns and Resources/icon-1024.png in the family style of the
// author's other apps (MyPi) and website: an ink tile with faint scanlines, a hairline frame with
// crosshair ticks, a mono HUD label, "MM" in Archivo (wide, semibold) and a red square for the
// full stop. Small sizes drop the frame, label and scanlines so the letters stay legible.
// Usage: swift scripts/make-icon.swift   (run from the repo root; fonts in scripts/fonts, OFL)
import AppKit
import CoreText

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let fonts = root.appendingPathComponent("scripts/fonts")

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func font(_ file: String, size: CGFloat, axes: [(UInt32, CGFloat)]) -> NSFont {
    let url = fonts.appendingPathComponent(file) as CFURL
    guard var d = (CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor])?.first else {
        return NSFont.systemFont(ofSize: size, weight: .semibold)
    }
    for (a, v) in axes { d = CTFontDescriptorCreateCopyWithVariation(d, NSNumber(value: a), v) }
    return CTFontCreateWithFontDescriptor(d, size, nil) as NSFont
}

let wght: UInt32 = 0x7767_6874, wdth: UInt32 = 0x7764_7468
let ink: UInt32 = 0x101014, paper: UInt32 = 0xf2f1ee, red: UInt32 = 0xd6153f

/// Draws on a 1024-point canvas scaled to `px` pixels.
func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let small = px <= 64

    // The tile: Apple's icon grid (824 on 1024), continuous-looking corners.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    color(ink).setFill()
    shape.fill()

    if !small {
        // Faint scanlines.
        NSGraphicsContext.current?.saveGraphicsState()
        shape.addClip()
        color(0xffffff, 0.035).setFill()
        var y = tile.minY
        while y < tile.maxY { NSRect(x: tile.minX, y: y, width: tile.width, height: 2).fill(); y += 8 }
        NSGraphicsContext.current?.restoreGraphicsState()

        // Hairline frame with crosshair ticks at the corners.
        let frame = tile.insetBy(dx: 118, dy: 118)
        color(paper, 0.22).setStroke()
        let fp = NSBezierPath(rect: frame); fp.lineWidth = 3; fp.stroke()
        color(paper, 0.6).setStroke()
        for c in [NSPoint(x: frame.minX, y: frame.minY), NSPoint(x: frame.maxX, y: frame.minY),
                  NSPoint(x: frame.minX, y: frame.maxY), NSPoint(x: frame.maxX, y: frame.maxY)] {
            let t = NSBezierPath(); t.lineWidth = 4
            t.move(to: NSPoint(x: c.x - 26, y: c.y)); t.line(to: NSPoint(x: c.x + 26, y: c.y))
            t.move(to: NSPoint(x: c.x, y: c.y - 26)); t.line(to: NSPoint(x: c.x, y: c.y + 26))
            t.stroke()
        }

        // HUD label.
        let mono = font("GeistMono.ttf", size: 40, axes: [(wght, 500)])
        NSAttributedString(string: "MY / MAC", attributes: [.font: mono, .foregroundColor: color(paper, 0.5), .kern: 6])
            .draw(at: NSPoint(x: frame.minX + 34, y: frame.maxY - 78))
    }

    // "MM" and the red full stop, sitting on the frame's baseline area.
    let size: CGFloat = small ? 330 : 236
    let display = font("Archivo.ttf", size: size, axes: [(wght, 640), (wdth, small ? 104 : 112)])
    let word = NSAttributedString(string: "MM", attributes: [.font: display, .foregroundColor: color(paper), .kern: small ? -14 : -8])
    let w = word.size().width
    let dot = small ? 84 : 58
    let total = w + 12 + CGFloat(dot)
    let origin = small
        ? NSPoint(x: 512 - total / 2, y: 512 - (display.capHeight / 2) + display.descender)
        : NSPoint(x: 248, y: 230)
    word.draw(at: origin)
    color(red).setFill()
    NSRect(x: origin.x + w + 12, y: origin.y - display.descender + 2, width: CGFloat(dot), height: CGFloat(dot)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run(); p.waitUntilExit()
try render(1024).write(to: root.appendingPathComponent("Resources/icon-1024.png"))
print(p.terminationStatus == 0 ? "Wrote \(out.path)" : "iconutil failed")
