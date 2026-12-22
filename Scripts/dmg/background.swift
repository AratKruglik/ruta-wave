// Draws the DMG window background: swift Scripts/dmg/background.swift
// Icon centres are repeated in settings.py.
import AppKit

// Taller than the 400 pt window content, so a shorter title bar on another macOS leaves no gap.
let size = NSSize(width: 660, height: 440)
let iconY: CGFloat = 193
let appX: CGFloat = 170
let applicationsX: CGFloat = 490
let labelY: CGFloat = 267

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
        green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func fillCapsule(center: NSPoint, width: CGFloat, height: CGFloat, _ fill: NSColor) {
    let rect = NSRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    let radius = min(width, height) / 2
    fill.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func drawBackground() {
    color(0x0E0C10).setFill()
    NSRect(origin: .zero, size: size).fill()
    let glowCenter = NSPoint(x: appX, y: iconY)
    NSGradient(starting: color(0x5A1424), ending: color(0x5A1424, 0))!
        .draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: 380, options: [])

    let shaft: [CGFloat] = [14, 24, 16, 34, 22, 40, 26, 18]
    let head: [CGFloat] = [78, 56, 34, 14]
    for (index, height) in (shaft + head).enumerated() {
        let opacity = index < shaft.count ? 0.35 + 0.08 * CGFloat(index) : 1
        let x = (appX + applicationsX) / 2 + (CGFloat(index) - 5.5) * 12
        fillCapsule(center: NSPoint(x: x, y: iconY), width: 6, height: height, color(0xFF4D63, opacity))
    }

    // Finder draws the labels in black or white; both have about 4.6:1 contrast on this red.
    fillCapsule(center: NSPoint(x: appX, y: labelY), width: 88, height: 24, color(0xE2253E))
    fillCapsule(center: NSPoint(x: applicationsX, y: labelY), width: 104, height: 24, color(0xE2253E))

    // Above the icons: the optional Finder path and status bars cover the bottom of the window.
    let caption = NSAttributedString(string: "Drag to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 16, weight: .medium),
        .foregroundColor: color(0xF4F1F2),
    ])
    caption.draw(at: NSPoint(x: (size.width - caption.size().width) / 2, y: 56))
}

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!.retagging(with: .sRGB)!
    bitmap.size = size
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    let flip = NSAffineTransform()
    flip.translateX(by: 0, yBy: size.height)
    flip.scaleX(by: 1, yBy: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    flip.concat()
    drawBackground()
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
