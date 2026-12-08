#!/usr/bin/env swift
//
// scripts/make_icon.swift
// Bing Wallpaper for macOS — app icon generator.
//
// Draws the application icon with AppKit/CoreGraphics and writes the complete
// macOS iconset plus a compiled `.icns`:
//
//   swift scripts/make_icon.swift
//
// Output (relative to the repository root):
//   Resources/AppIcon.iconset/icon_*.png
//   Resources/AppIcon.icns
//
// The drawing is done in a 1024x1024 "design space" and rendered again at every
// required pixel size, so even the 16x16 variant stays crisp instead of being a
// blurry downscale.

import AppKit
import Foundation

// MARK: - Design constants

private let designSize: CGFloat = 1024
private let iconInset: CGFloat = 100
private let squircleRadius: CGFloat = 185

private enum Palette {
    static let skyTop = NSColor(srgbRed: 0.031, green: 0.267, blue: 0.584, alpha: 1)
    static let skyMiddle = NSColor(srgbRed: 0.055, green: 0.451, blue: 0.757, alpha: 1)
    static let skyLow = NSColor(srgbRed: 0.098, green: 0.663, blue: 0.780, alpha: 1)
    static let skyHorizon = NSColor(srgbRed: 0.180, green: 0.808, blue: 0.749, alpha: 1)

    static let sunTop = NSColor(srgbRed: 1.0, green: 0.937, blue: 0.694, alpha: 1)
    static let sunBottom = NSColor(srgbRed: 1.0, green: 0.706, blue: 0.329, alpha: 1)
    static let sunGlow = NSColor(srgbRed: 1.0, green: 0.878, blue: 0.596, alpha: 1)
    static let sunReflection = NSColor(srgbRed: 1.0, green: 0.867, blue: 0.604, alpha: 1)

    static let farRangeTop = NSColor(srgbRed: 0.796, green: 0.925, blue: 0.976, alpha: 0.42)
    static let farRangeBottom = NSColor(srgbRed: 0.443, green: 0.694, blue: 0.851, alpha: 0.28)
    static let midRangeTop = NSColor(srgbRed: 0.071, green: 0.400, blue: 0.620, alpha: 0.94)
    static let midRangeBottom = NSColor(srgbRed: 0.039, green: 0.239, blue: 0.451, alpha: 0.94)
    static let frontRangeTop = NSColor(srgbRed: 0.043, green: 0.204, blue: 0.361, alpha: 0.96)
    static let frontRangeBottom = NSColor(srgbRed: 0.020, green: 0.102, blue: 0.200, alpha: 0.96)
    static let waterTop = NSColor(srgbRed: 0.055, green: 0.451, blue: 0.478, alpha: 0.92)
    static let waterBottom = NSColor(srgbRed: 0.012, green: 0.133, blue: 0.220, alpha: 0.99)
}

// MARK: - Geometry helpers

private func mountainPath(
    _ peaks: [(x: CGFloat, y: CGFloat)],
    baseline: CGFloat,
    left: CGFloat = 100,
    right: CGFloat = 924
) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: left, y: baseline))
    for peak in peaks {
        path.line(to: NSPoint(x: peak.x, y: peak.y))
    }
    path.line(to: NSPoint(x: right, y: baseline))
    path.close()
    return path
}

private func gradient(_ colors: [NSColor], locations: [CGFloat]? = nil) -> NSGradient? {
    if let locations, locations.count == colors.count {
        return NSGradient(colors: colors, atLocations: locations, colorSpace: .sRGB)
    }
    return NSGradient(colors: colors)
}

/// Jagged snow cap hugging a mountain peak.
private func snowCapPath(peak: NSPoint, halfWidth: CGFloat, height: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: peak)
    path.line(to: NSPoint(x: peak.x - halfWidth, y: peak.y - height))
    path.line(to: NSPoint(x: peak.x - halfWidth * 0.34, y: peak.y - height * 0.70))
    path.line(to: NSPoint(x: peak.x - halfWidth * 0.05, y: peak.y - height * 0.92))
    path.line(to: NSPoint(x: peak.x + halfWidth * 0.30, y: peak.y - height * 0.66))
    path.line(to: NSPoint(x: peak.x + halfWidth, y: peak.y - height))
    path.close()
    return path
}

// MARK: - Drawing

/// Draws the icon in the 1024x1024 design space. The caller is responsible for
/// clipping to the canvas; `detailed` is false for very small sizes where fine
/// detail would only add noise.
private func drawIcon(detailed: Bool) {
    let canvas = NSRect(x: 0, y: 0, width: designSize, height: designSize)
    let iconRect = canvas.insetBy(dx: iconInset, dy: iconInset)
    let squircle = NSBezierPath(roundedRect: iconRect, xRadius: squircleRadius, yRadius: squircleRadius)

    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()

    // Sky: Bing blue at the top fading into teal at the horizon.
    let sky = NSRect(x: iconRect.minX, y: iconRect.minY, width: iconRect.width, height: iconRect.height)
    gradient(
        [Palette.skyTop, Palette.skyMiddle, Palette.skyLow, Palette.skyHorizon],
        locations: [0, 0.42, 0.70, 1]
    ).map { $0.draw(in: sky, angle: -90) }

    // Soft sun glow.
    let sunCenter = NSPoint(x: 675, y: 748)
    let sunRadius: CGFloat = detailed ? 92 : 104
    // A true radial gradient (CGGradient) fades out to zero without leaving a
    // visible circle edge around the glow.
    let glowRadius: CGFloat = 300
    if let context = NSGraphicsContext.current?.cgContext,
       let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
       let glow = CGGradient(
           colorsSpace: colorSpace,
           colors: [
               Palette.sunGlow.withAlphaComponent(0.26).cgColor,
               Palette.sunGlow.withAlphaComponent(0.14).cgColor,
               Palette.sunGlow.withAlphaComponent(0.05).cgColor,
               Palette.sunGlow.withAlphaComponent(0.0).cgColor
           ] as CFArray,
           locations: [0, 0.35, 0.7, 1.0]
       ) {
        context.drawRadialGradient(
            glow,
            startCenter: sunCenter,
            startRadius: 0,
            endCenter: sunCenter,
            endRadius: glowRadius,
            options: []
        )
    }

    // Sun.
    let sunRect = NSRect(
        x: sunCenter.x - sunRadius,
        y: sunCenter.y - sunRadius,
        width: sunRadius * 2,
        height: sunRadius * 2
    )
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(ovalIn: sunRect).addClip()
    gradient([Palette.sunTop, Palette.sunBottom]).map { $0.draw(in: sunRect, angle: -90) }
    NSGraphicsContext.restoreGraphicsState()

    // Hazy far mountain range.
    let farRange = mountainPath(
        [
            (100, 545), (185, 640), (255, 580), (350, 705), (440, 620),
            (545, 730), (640, 635), (735, 700), (830, 620), (924, 675)
        ],
        baseline: 455
    )
    gradient([Palette.farRangeTop, Palette.farRangeBottom]).map { $0.draw(in: farRange, angle: -90) }

    // Middle mountain range with snow-capped peaks.
    let midPeaks: [(x: CGFloat, y: CGFloat)] = [
        (100, 430), (195, 545), (280, 470), (400, 600), (495, 505),
        (615, 575), (725, 480), (840, 560), (924, 500)
    ]
    let midRange = mountainPath(midPeaks, baseline: 330)
    gradient([Palette.midRangeTop, Palette.midRangeBottom]).map { $0.draw(in: midRange, angle: -90) }
    if detailed {
        NSGraphicsContext.saveGraphicsState()
        midRange.addClip()
        NSColor.white.withAlphaComponent(0.90).setFill()
        snowCapPath(peak: NSPoint(x: 195, y: 545), halfWidth: 28, height: 40).fill()
        snowCapPath(peak: NSPoint(x: 400, y: 600), halfWidth: 34, height: 47).fill()
        snowCapPath(peak: NSPoint(x: 615, y: 575), halfWidth: 29, height: 40).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // Closer, darker mountain range.
    let frontPeaks: [(x: CGFloat, y: CGFloat)] = [
        (100, 315), (175, 415), (275, 340), (395, 455), (505, 355),
        (625, 440), (740, 340), (855, 425), (924, 370)
    ]
    let frontRange = mountainPath(frontPeaks, baseline: 230)
    gradient([Palette.frontRangeTop, Palette.frontRangeBottom]).map { $0.draw(in: frontRange, angle: -90) }
    if detailed {
        NSGraphicsContext.saveGraphicsState()
        frontRange.addClip()
        NSColor.white.withAlphaComponent(0.92).setFill()
        snowCapPath(peak: NSPoint(x: 175, y: 415), halfWidth: 25, height: 33).fill()
        snowCapPath(peak: NSPoint(x: 395, y: 455), halfWidth: 30, height: 39).fill()
        snowCapPath(peak: NSPoint(x: 625, y: 440), halfWidth: 27, height: 34).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // Light mist where the mountains meet the water.
    if detailed {
        let mist = NSRect(x: iconRect.minX, y: 236, width: iconRect.width, height: 46)
        gradient([NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0.0)])
            .map { $0.draw(in: mist, angle: -90) }
    }

    // Water in the foreground.
    let water = NSRect(x: iconRect.minX, y: iconRect.minY, width: iconRect.width, height: 160)
    gradient([Palette.waterTop, Palette.waterBottom]).map { $0.draw(in: water, angle: -90) }

    // Sun reflection shimmering on the water.
    if detailed {
        for index in 0..<6 {
            let alpha = 0.26 - CGFloat(index) * 0.032
            let halfWidth = 80 - CGFloat(index) * 9
            Palette.sunReflection.withAlphaComponent(max(0.04, alpha)).setFill()
            NSBezierPath(ovalIn: NSRect(
                x: sunCenter.x - halfWidth,
                y: 118 + CGFloat(index) * 22,
                width: halfWidth * 2,
                height: 7
            )).fill()
        }
        Palette.sunReflection.withAlphaComponent(0.10).setFill()
        NSBezierPath(ovalIn: NSRect(x: sunCenter.x - 95, y: 112, width: 190, height: 120)).fill()
    }

    // Water line where the reflection starts.
    let waterLine = NSBezierPath()
    waterLine.move(to: NSPoint(x: iconRect.minX, y: 260))
    waterLine.line(to: NSPoint(x: iconRect.maxX, y: 260))
    waterLine.lineWidth = 2
    NSColor.white.withAlphaComponent(0.28).setStroke()
    waterLine.stroke()

    // Gentle glass highlight along the top edge.
    let gloss = NSRect(x: iconRect.minX, y: 640, width: iconRect.width, height: iconRect.height - 540)
    gradient([NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0.0)])
        .map { $0.draw(in: gloss, angle: -90) }

    NSGraphicsContext.restoreGraphicsState()

    // Inner border gives the icon a defined edge on light and dark desktops.
    let border = NSBezierPath(
        roundedRect: iconRect.insetBy(dx: 2.5, dy: 2.5),
        xRadius: squircleRadius - 2.5,
        yRadius: squircleRadius - 2.5
    )
    border.lineWidth = 4
    NSColor.white.withAlphaComponent(0.16).setStroke()
    border.stroke()
}

// MARK: - Rendering

private func renderPNG(pixelSize: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw IconError("could not allocate a \(pixelSize)x\(pixelSize) bitmap")
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        throw IconError("could not create a drawing context for \(pixelSize)px")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.setShouldAntialias(true)
    context.cgContext.setAllowsAntialiasing(true)
    context.cgContext.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    context.imageInterpolation = .high

    let scale = CGFloat(pixelSize) / designSize
    context.cgContext.saveGState()
    context.cgContext.scaleBy(x: scale, y: scale)
    drawIcon(detailed: pixelSize >= 64)
    context.cgContext.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw IconError("could not encode the \(pixelSize)px PNG")
    }
    return data
}

// MARK: - Output

private struct IconError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private let iconSetEntries: [(name: String, pixels: Int)] = [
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

private func locateRepoRoot() -> URL {
    let fileManager = FileManager.default
    let scriptURL = URL(fileURLWithPath: #filePath)
    var candidates: [URL] = []
    if scriptURL.pathComponents.count > 2 {
        candidates.append(scriptURL.deletingLastPathComponent().deletingLastPathComponent())
    }
    candidates.append(URL(fileURLWithPath: fileManager.currentDirectoryPath))
    for candidate in candidates {
        if fileManager.fileExists(atPath: candidate.appendingPathComponent("Resources", isDirectory: true).path) {
            return candidate
        }
    }
    return candidates[0]
}

private func generateIcon() throws {
    let fileManager = FileManager.default
    let repoRoot = locateRepoRoot()
    let resources = repoRoot.appendingPathComponent("Resources", isDirectory: true)
    let iconset = resources.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    let icns = resources.appendingPathComponent("AppIcon.icns")

    print("==> Generating app icon in \(iconset.path)")
    if fileManager.fileExists(atPath: iconset.path) {
        try fileManager.removeItem(at: iconset)
    }
    try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

    var rendered: [Int: Data] = [:]
    for pixelSize in Set(iconSetEntries.map(\.pixels)).sorted() {
        let data = try renderPNG(pixelSize: pixelSize)
        rendered[pixelSize] = data
        print("    \(pixelSize)x\(pixelSize) — \(data.count) bytes")
    }
    for entry in iconSetEntries {
        guard let data = rendered[entry.pixels] else {
            throw IconError("missing render for \(entry.name)")
        }
        try data.write(to: iconset.appendingPathComponent(entry.name))
    }

    print("==> Compiling \(icns.lastPathComponent) with iconutil")
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
    try iconutil.run()
    iconutil.waitUntilExit()
    guard iconutil.terminationStatus == 0 else {
        throw IconError("iconutil failed with status \(iconutil.terminationStatus)")
    }
    guard fileManager.fileExists(atPath: icns.path) else {
        throw IconError("iconutil did not create \(icns.path)")
    }

    let fileSize = (try? fileManager.attributesOfItem(atPath: icns.path))?[.size] as? Int ?? 0
    print("==> Wrote \(icns.path) (\(fileSize) bytes)")
}

do {
    try generateIcon()
    exit(0)
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
