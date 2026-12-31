import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output.iconset>\n", stderr)
    exit(2)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(size)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.23
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.99, green: 0.98, blue: 1.00, alpha: 1.0),
        NSColor(calibratedRed: 0.89, green: 0.84, blue: 0.98, alpha: 1.0),
        NSColor(calibratedRed: 0.72, green: 0.62, blue: 0.90, alpha: 1.0)
    ])!
    gradient.draw(in: squircle, angle: -45)

    // Subtle frosted glass border
    squircle.lineWidth = max(1, s * 0.014)
    NSColor(calibratedWhite: 1.0, alpha: 0.85).setStroke()
    squircle.stroke()

    // Inner glass highlight pill
    let pillW = rect.width * 0.62
    let pillH = rect.height * 0.20
    let pillRect = NSRect(x: rect.midX - pillW / 2, y: rect.minY + rect.height * 0.16, width: pillW, height: pillH)
    let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2)
    NSColor(calibratedWhite: 1.0, alpha: 0.68).setFill()
    pill.fill()
    pill.lineWidth = max(1, s * 0.01)
    NSColor(calibratedRed: 0.59, green: 0.46, blue: 0.79, alpha: 0.40).setStroke()
    pill.stroke()

    // Four-point star
    let cx = rect.midX
    let cy = rect.midY + rect.height * 0.13
    let r = rect.width * 0.20
    let ir = r * 0.28
    let star = NSBezierPath()
    star.move(to: NSPoint(x: cx, y: cy + r))
    star.curve(to: NSPoint(x: cx + r, y: cy), controlPoint1: NSPoint(x: cx + ir, y: cy + ir), controlPoint2: NSPoint(x: cx + ir, y: cy + ir))
    star.curve(to: NSPoint(x: cx, y: cy - r), controlPoint1: NSPoint(x: cx + ir, y: cy - ir), controlPoint2: NSPoint(x: cx + ir, y: cy - ir))
    star.curve(to: NSPoint(x: cx - r, y: cy), controlPoint1: NSPoint(x: cx - ir, y: cy - ir), controlPoint2: NSPoint(x: cx - ir, y: cy - ir))
    star.curve(to: NSPoint(x: cx, y: cy + r), controlPoint1: NSPoint(x: cx - ir, y: cy + ir), controlPoint2: NSPoint(x: cx - ir, y: cy + ir))
    star.close()

    let starGrad = NSGradient(colors: [
        NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.98),
        NSColor(calibratedRed: 0.58, green: 0.45, blue: 0.82, alpha: 0.96)
    ])!
    starGrad.draw(in: star, angle: -90)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    try renderIcon(size: px).write(to: iconsetURL.appendingPathComponent(name))
}
print("Generated iconset at \(iconsetURL.path)")
