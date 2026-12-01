import AppKit
import Foundation

guard CommandLine.arguments.count == 3 else {
    fputs("Usage: generate_icon.swift <input_logo.png> <output.iconset>\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[2])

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

    let cropMargin = sourceImage.size.width * 0.19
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
