import AppKit
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_icon.swift <input_logo.png> <output.iconset> [menubar_icon.png]\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[2])
let menuBarURL = CommandLine.arguments.count >= 4 ? URL(fileURLWithPath: CommandLine.arguments[3]) : nil

guard let sourceImage = NSImage(contentsOf: inputURL) else {
    fputs("Failed to load logo image at \(inputURL.path)\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    let size = CGFloat(spec.pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: spec.pixels,
        pixelsHigh: spec.pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate bitmap for \(spec.name)")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = size * 0.06
    let iconRect = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: inset, dy: inset)
    let cornerRadius = size * 0.21
    let clipPath = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)
    clipPath.addClip()

    let cropMargin = sourceImage.size.width * 0.20
    let sourceRect = NSRect(
        x: cropMargin,
        y: cropMargin,
        width: sourceImage.size.width - cropMargin * 2,
        height: sourceImage.size.height - cropMargin * 2
    )
    sourceImage.draw(
        in: iconRect,
        from: sourceRect,
        operation: .sourceOver,
        fraction: 1.0
    )

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for \(spec.name)")
    }
    try pngData.write(to: iconsetURL.appendingPathComponent(spec.name))
}

if let menuBarURL {
    let px = 64
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate menu bar bitmap")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let ctx = NSGraphicsContext.current!.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Slight crooked tilt for a hastily slapped-on piece of tape
    ctx.translateBy(x: s / 2, y: s / 2)
    ctx.rotate(by: -0.14)
    ctx.translateBy(x: -s / 2, y: -s / 2)

    // Jagged torn duct-tape silhouette (transparent background, no box)
    let tapePath = NSBezierPath()
    let leftPoints: [NSPoint] = [
        NSPoint(x: 7, y: 42),
        NSPoint(x: 10, y: 38),
        NSPoint(x: 6, y: 34),
        NSPoint(x: 11, y: 30),
        NSPoint(x: 7, y: 26),
        NSPoint(x: 10, y: 22)
    ]
    let rightPoints: [NSPoint] = [
        NSPoint(x: 54, y: 22),
        NSPoint(x: 58, y: 26),
        NSPoint(x: 53, y: 30),
        NSPoint(x: 57, y: 34),
        NSPoint(x: 54, y: 38),
        NSPoint(x: 57, y: 42)
    ]

    tapePath.move(to: leftPoints[0])
    for pt in leftPoints.dropFirst() {
        tapePath.line(to: pt)
    }
    // Slightly wavy bottom edge
    tapePath.line(to: NSPoint(x: 28, y: 21.2))
    tapePath.line(to: rightPoints[0])
    for pt in rightPoints.dropFirst() {
        tapePath.line(to: pt)
    }
    // Slightly wavy top edge
    tapePath.line(to: NSPoint(x: 34, y: 42.8))
    tapePath.close()

    // Subtle drop shadow so it reads cleanly in both Light & Dark menu bars
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.0, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor(calibratedWhite: 0.80, alpha: 0.96).setFill()
    tapePath.fill()
    ctx.restoreGState()

    // Clip to tape for crinkled diagonal fold lines & sheen
    ctx.saveGState()
    tapePath.addClip()

    let gradient = NSGradient(colors: [
        NSColor(calibratedWhite: 0.90, alpha: 1.0),
        NSColor(calibratedWhite: 0.72, alpha: 1.0),
        NSColor(calibratedWhite: 0.84, alpha: 1.0)
    ])
    gradient?.draw(in: tapePath, angle: 12)

    // Crinkle / fold lines
    let creases: [(NSPoint, NSPoint, CGFloat, Bool)] = [
        (NSPoint(x: 14, y: 20), NSPoint(x: 24, y: 45), 1.6, false),
        (NSPoint(x: 16, y: 20), NSPoint(x: 26, y: 45), 1.0, true),
        (NSPoint(x: 31, y: 20), NSPoint(x: 42, y: 45), 1.8, false),
        (NSPoint(x: 33, y: 20), NSPoint(x: 44, y: 45), 1.0, true),
        (NSPoint(x: 45, y: 20), NSPoint(x: 50, y: 45), 1.4, false)
    ]
    for (p1, p2, w, isHighlight) in creases {
        let line = NSBezierPath()
        line.move(to: p1)
        line.line(to: p2)
        line.lineWidth = w
        (isHighlight ? NSColor.white.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(0.28)).setStroke()
        line.stroke()
    }
    ctx.restoreGState()

    // Crisp outer edge so it stays sharp on light/dark menu bars
    tapePath.lineWidth = 1.2
    NSColor.black.withAlphaComponent(0.45).setStroke()
    tapePath.stroke()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode menu bar PNG")
    }
    try pngData.write(to: menuBarURL)
}
