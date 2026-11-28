#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift scripts/generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let fileManager = FileManager.default
let tempIconsetDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("MiFiBar-\(UUID().uuidString).iconset", isDirectory: true)

defer {
    try? fileManager.removeItem(at: tempIconsetDir)
}

try fileManager.createDirectory(at: tempIconsetDir, withIntermediateDirectories: true)

func renderIconPNG(pixelSize: Int) throws -> Data {
    let width = pixelSize
    let height = pixelSize
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create bitmap"])
    }

    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = context
    let cg = context.cgContext
    let s = CGFloat(pixelSize)

    // macOS Sequoia app icon squircle inset (~10% margin on 1024 canvas)
    let inset = s * 0.095
    let cardRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Soft drop shadow for >= 64px icons
    if pixelSize >= 64 {
        cg.saveGState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.26)
        shadow.shadowBlurRadius = s * 0.045
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.018)
        shadow.set()
        NSColor(calibratedRed: 0.31, green: 0.27, blue: 0.90, alpha: 1.0).setFill()
        cardPath.fill()
        cg.restoreGState()
    }

    // Magpie Indigo-Violet rich gradient background (#6366F1 -> #4F46E5 -> #312E81)
    cg.saveGState()
    cardPath.addClip()
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.388, green: 0.400, blue: 0.945, alpha: 1.0), // #6366F1 top
        NSColor(srgbRed: 0.310, green: 0.275, blue: 0.898, alpha: 1.0), // #4F46E5 mid
        NSColor(srgbRed: 0.192, green: 0.180, blue: 0.506, alpha: 1.0), // #312E81 bottom
    ], atLocations: [0.0, 0.52, 1.0], colorSpace: .sRGB)
    gradient?.draw(in: cardRect, angle: -90)

    // Subtle top gloss highlight
    let highlightRect = NSRect(
        x: cardRect.minX,
        y: cardRect.midY,
        width: cardRect.width,
        height: cardRect.height * 0.5
    )
    let highlightGrad = NSGradient(
        starting: NSColor(calibratedWhite: 1.0, alpha: 0.18),
        ending: NSColor(calibratedWhite: 1.0, alpha: 0.0)
    )
    highlightGrad?.draw(in: highlightRect, angle: -90)

    // Crisp inner glass rim
    let innerStrokePath = NSBezierPath(
        roundedRect: cardRect.insetBy(dx: max(0.5, s * 0.006), dy: max(0.5, s * 0.006)),
        xRadius: cornerRadius,
        yRadius: cornerRadius
    )
    innerStrokePath.lineWidth = max(1.0, s * 0.012)
    NSColor(calibratedWhite: 1.0, alpha: 0.22).setStroke()
    innerStrokePath.stroke()
    cg.restoreGState()

    // 4-Bar Stepped Cellular Signal Artwork (white rounded bars)
    let contentWidth = cardRect.width * 0.56
    let contentHeight = cardRect.height * 0.48
    let originX = cardRect.midX - contentWidth / 2.0
    let originY = cardRect.midY - contentHeight / 2.0

    let barWidth = contentWidth * 0.175
    let gap = (contentWidth - barWidth * 4.0) / 3.0
    let heights: [CGFloat] = [0.30, 0.52, 0.76, 1.00]

    for (i, hRatio) in heights.enumerated() {
        let bx = originX + CGFloat(i) * (barWidth + gap)
        let bh = contentHeight * hRatio
        let barRect = NSRect(x: bx, y: originY, width: barWidth, height: bh)
        let barRadius = barWidth * 0.42
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barRadius, yRadius: barRadius)
        NSColor(calibratedWhite: 1.0, alpha: 0.97).setFill()
        barPath.fill()
    }

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

let iconSpecs: [(name: String, pixels: Int)] = [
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

for spec in iconSpecs {
    let data = try renderIconPNG(pixelSize: spec.pixels)
    let fileURL = tempIconsetDir.appendingPathComponent(spec.name)
    try data.write(to: fileURL)
}

let outputURL = URL(fileURLWithPath: outputIcnsPath)
try fileManager.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", "-o", outputURL.path, tempIconsetDir.path]
try proc.run()
proc.waitUntilExit()

guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with exit code \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
