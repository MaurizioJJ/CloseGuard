// Draws the app icon into an .iconset folder: a window whose red close button is held back by a hand.
// Usage: swift Scripts/make-icon.swift <folder>.iconset
import AppKit
let size = 1024.0
func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
    // Background squircle (Apple icon grid: 824 pt body, 100 pt margin)
    let bg = NSBezierPath(roundedRect: r.insetBy(dx: 100, dy: 100), xRadius: 185, yRadius: 185)
    NSGradient(starting: rgb(74, 92, 230), ending: rgb(36, 44, 130))!.draw(in: bg, angle: 90)

    // Window card with soft shadow
    let card = NSRect(x: 200, y: 330, width: 640, height: 470)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.35); sh.shadowBlurRadius = 40; sh.shadowOffset = NSSize(width: 0, height: -18)
    sh.set()
    rgb(248, 248, 250).setFill(); NSBezierPath(roundedRect: card, xRadius: 44, yRadius: 44).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Title bar
    let bar = NSBezierPath(roundedRect: NSRect(x: card.minX, y: card.minY, width: card.width, height: 96), xRadius: 44, yRadius: 44)
    bar.append(NSBezierPath(rect: NSRect(x: card.minX, y: card.minY + 50, width: card.width, height: 46)))
    rgb(226, 228, 234).setFill(); bar.fill()
    rgb(253, 189, 46).setFill(); NSBezierPath(ovalIn: NSRect(x: 480, y: 356, width: 44, height: 44)).fill()
    rgb(40, 200, 64).setFill(); NSBezierPath(ovalIn: NSRect(x: 544, y: 356, width: 44, height: 44)).fill()

    // Content lines
    rgb(214, 217, 226).setFill()
    for (i, w) in [440.0, 360, 400, 250].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 260, y: 530 + Double(i) * 62, width: w, height: 30), xRadius: 15, yRadius: 15).fill()
    }

    // Big red close button with white ring and a hand
    let c = NSPoint(x: 330, y: 378), rad = 120.0
    NSGraphicsContext.saveGraphicsState()
    let sh2 = NSShadow(); sh2.shadowColor = .black.withAlphaComponent(0.4); sh2.shadowBlurRadius = 30; sh2.shadowOffset = NSSize(width: 0, height: -12)
    sh2.set()
    NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - rad - 16, y: c.y - rad - 16, width: 2 * rad + 32, height: 2 * rad + 32)).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(255, 110, 100), ending: rgb(220, 38, 32))!
        .draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: 2 * rad, height: 2 * rad)), angle: 90)
    let cfg = NSImage.SymbolConfiguration(pointSize: 136, weight: .bold).applying(.init(paletteColors: [.white]))
    let sym = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
    sym.draw(in: NSRect(x: c.x - sym.size.width / 2, y: c.y - sym.size.height / 2, width: sym.size.width, height: sym.size.height),
             from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    return true
}
let dir = CommandLine.arguments[1]
for s in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = s * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(s)x\(s).png" : "icon_\(s)x\(s)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name)"))
    }
}
