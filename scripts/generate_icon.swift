#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - Color Helpers

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func hexColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func makeLinearGradient(_ colors: [(CGColor, CGFloat)]) -> CGGradient? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let cgColors = colors.map { $0.0 } as CFArray
    let locations = colors.map { $0.1 }
    return CGGradient(colorsSpace: space, colors: cgColors, locations: locations)
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: - Icon Renderer (1024x1024 logical coordinate space, y-up)

func drawRetinaScaleIcon(in ctx: CGContext) {
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // 1. Main Apple HIG Squircle Body (824x824 centered in 1024x1024, 100px margins)
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 185
    let bodyPath = roundedRectPath(bodyRect, radius: cornerRadius)

    // Soft bottom drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgba(4, 8, 20, 0.45))
    ctx.addPath(bodyPath)
    ctx.setFillColor(hexColor(0x0C1226))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle body for background & glass inner stroke
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    // Base deep indigo/navy linear gradient (top-left #1B2A59 -> #23418B -> bottom-right #0C1226)
    if let bgGrad = makeLinearGradient([
        (hexColor(0x23418B), 0.0),
        (hexColor(0x1B2A59), 0.42),
        (hexColor(0x0C1226), 1.0)
    ]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: 120, y: 924),
            end: CGPoint(x: 904, y: 100),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Top-right cyan-blue aurora glow (#38BDF8 low opacity)
    if let auroraGrad = makeLinearGradient([
        (hexColor(0x38BDF8, alpha: 0.30), 0.0),
        (hexColor(0x38BDF8, alpha: 0.10), 0.45),
        (hexColor(0x38BDF8, alpha: 0.0), 1.0)
    ]) {
        ctx.drawRadialGradient(
            auroraGrad,
            startCenter: CGPoint(x: 820, y: 840),
            startRadius: 0,
            endCenter: CGPoint(x: 820, y: 840),
            endRadius: 580,
            options: []
        )
    }

    // Subtle bottom-left deep violet-indigo depth glow
    if let depthGrad = makeLinearGradient([
        (hexColor(0x6366F1, alpha: 0.18), 0.0),
        (hexColor(0x6366F1, alpha: 0.0), 1.0)
    ]) {
        ctx.drawRadialGradient(
            depthGrad,
            startCenter: CGPoint(x: 200, y: 180),
            startRadius: 0,
            endCenter: CGPoint(x: 200, y: 180),
            endRadius: 460,
            options: []
        )
    }

    // 2. Minimalist Apple Studio Display Silhouette
    // Stand base
    let standBaseRect = CGRect(x: 398, y: 214, width: 228, height: 18)
    let standBasePath = roundedRectPath(standBaseRect, radius: 9)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: rgba(0, 0, 0, 0.55))
    ctx.addPath(standBasePath)
    ctx.setFillColor(hexColor(0x94A3B8))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(standBasePath)
    ctx.clip()
    if let baseGrad = makeLinearGradient([
        (hexColor(0xF1F5F9), 0.0),
        (hexColor(0xCBD5E1), 0.45),
        (hexColor(0x64748B), 1.0)
    ]) {
        ctx.drawLinearGradient(
            baseGrad,
            start: CGPoint(x: 512, y: 232),
            end: CGPoint(x: 512, y: 214),
            options: []
        )
    }
    ctx.restoreGState()

    // Stand neck (tapered aluminum column)
    let neckPath = CGMutablePath()
    neckPath.move(to: CGPoint(x: 464, y: 230))
    neckPath.addLine(to: CGPoint(x: 560, y: 230))
    neckPath.addLine(to: CGPoint(x: 550, y: 330))
    neckPath.addLine(to: CGPoint(x: 474, y: 330))
    neckPath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(neckPath)
    ctx.clip()
    if let neckHoriz = makeLinearGradient([
        (hexColor(0x94A3B8), 0.0),
        (hexColor(0xE2E8F0), 0.25),
        (hexColor(0xF8FAFC), 0.5),
        (hexColor(0xCBD5E1), 0.78),
        (hexColor(0x64748B), 1.0)
    ]) {
        ctx.drawLinearGradient(
            neckHoriz,
            start: CGPoint(x: 464, y: 280),
            end: CGPoint(x: 560, y: 280),
            options: []
        )
    }
    // Under-chin shadow on stand neck
    if let neckShadow = makeLinearGradient([
        (rgba(10, 15, 30, 0.58), 0.0),
        (rgba(10, 15, 30, 0.0), 1.0)
    ]) {
        ctx.drawLinearGradient(
            neckShadow,
            start: CGPoint(x: 512, y: 330),
            end: CGPoint(x: 512, y: 265),
            options: []
        )
    }
    ctx.restoreGState()

    // Display outer aluminum frame
    let displayRect = CGRect(x: 184, y: 322, width: 656, height: 432)
    let displayRadius: CGFloat = 34
    let displayPath = roundedRectPath(displayRect, radius: displayRadius)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: rgba(2, 6, 20, 0.65))
    ctx.addPath(displayPath)
    ctx.setFillColor(hexColor(0xCBD5E1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(displayPath)
    ctx.clip()
    if let bezelGrad = makeLinearGradient([
        (hexColor(0xF8FAFC), 0.0),
        (hexColor(0xCBD5E1), 0.35),
        (hexColor(0x94A3B8), 0.75),
        (hexColor(0x64748B), 1.0)
    ]) {
        ctx.drawLinearGradient(
            bezelGrad,
            start: CGPoint(x: 220, y: 754),
            end: CGPoint(x: 800, y: 322),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // Inner thin dark glass bezel rim
    let innerBezelRect = displayRect.insetBy(dx: 7, dy: 7)
    let innerBezelPath = roundedRectPath(innerBezelRect, radius: 27)
    ctx.saveGState()
    ctx.addPath(innerBezelPath)
    ctx.setFillColor(hexColor(0x070B14))
    ctx.fillPath()
    ctx.restoreGState()

    // Display active screen area (obsidian black glass base)
    let screenRect = displayRect.insetBy(dx: 17, dy: 17) // 622 x 398
    let screenPath = roundedRectPath(screenRect, radius: 18)

    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()

    if let screenBaseGrad = makeLinearGradient([
        (hexColor(0x0B1222), 0.0),
        (hexColor(0x050811), 1.0)
    ]) {
        ctx.drawLinearGradient(
            screenBaseGrad,
            start: CGPoint(x: screenRect.minX, y: screenRect.maxY),
            end: CGPoint(x: screenRect.maxX, y: screenRect.minY),
            options: []
        )
    }

    // Diagonal split geometry: ~40% left (LoDPI), ~60% right (HiDPI)
    let splitBottomX = screenRect.minX + screenRect.width * 0.36
    let splitTopX = screenRect.minX + screenRect.width * 0.45
    let splitBottom = CGPoint(x: splitBottomX, y: screenRect.minY)
    let splitTop = CGPoint(x: splitTopX, y: screenRect.maxY)

    // Left 40% path
    let leftPath = CGMutablePath()
    leftPath.move(to: CGPoint(x: screenRect.minX, y: screenRect.minY))
    leftPath.addLine(to: splitBottom)
    leftPath.addLine(to: splitTop)
    leftPath.addLine(to: CGPoint(x: screenRect.minX, y: screenRect.maxY))
    leftPath.closeSubpath()

    // Right 60% path
    let rightPath = CGMutablePath()
    rightPath.move(to: splitBottom)
    rightPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.minY))
    rightPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.maxY))
    rightPath.addLine(to: splitTop)
    rightPath.closeSubpath()

    // Left side: subtle low-pixel LoDPI dot-matrix grid
    ctx.saveGState()
    ctx.addPath(leftPath)
    ctx.clip()

    let cellSize: CGFloat = 26
    // Subtle checkerboard / pixel blocks
    var col = 0
    var x = screenRect.minX
    while x < splitTopX + cellSize {
        var row = 0
        var y = screenRect.minY
        while y < screenRect.maxY {
            if (col + row) % 3 == 0 {
                ctx.setFillColor(rgba(148, 163, 184, 0.055))
                ctx.fill(CGRect(x: x + 1, y: y + 1, width: cellSize - 2, height: cellSize - 2))
            } else if (col * 3 + row) % 7 == 0 {
                ctx.setFillColor(rgba(56, 189, 248, 0.06))
                ctx.fill(CGRect(x: x + 1, y: y + 1, width: cellSize - 2, height: cellSize - 2))
            }
            y += cellSize
            row += 1
        }
        x += cellSize
        col += 1
    }

    // Crisp low-opacity grid lines
    ctx.setStrokeColor(rgba(148, 163, 184, 0.14))
    ctx.setLineWidth(1.5)
    x = screenRect.minX
    while x <= splitTopX + cellSize {
        ctx.move(to: CGPoint(x: x, y: screenRect.minY))
        ctx.addLine(to: CGPoint(x: x, y: screenRect.maxY))
        x += cellSize
    }
    var y = screenRect.minY
    while y <= screenRect.maxY {
        ctx.move(to: CGPoint(x: screenRect.minX, y: y))
        ctx.addLine(to: CGPoint(x: splitTopX + cellSize, y: y))
        y += cellSize
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Right 60%: sharp, luminous cyan-blue to pale-white HiDPI highlight
    ctx.saveGState()
    ctx.addPath(rightPath)
    ctx.clip()

    if let hiDpiGrad = makeLinearGradient([
        (hexColor(0x0284C7, alpha: 0.48), 0.0),
        (hexColor(0x38BDF8, alpha: 0.56), 0.45),
        (hexColor(0xBAE6FD, alpha: 0.36), 0.80),
        (hexColor(0xF0F9FF, alpha: 0.22), 1.0)
    ]) {
        ctx.drawLinearGradient(
            hiDpiGrad,
            start: CGPoint(x: splitBottomX, y: screenRect.minY),
            end: CGPoint(x: screenRect.maxX, y: screenRect.maxY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Smooth radial highlight on upper-right screen
    if let screenGlow = makeLinearGradient([
        (hexColor(0xE0F2FE, alpha: 0.34), 0.0),
        (hexColor(0x38BDF8, alpha: 0.12), 0.5),
        (hexColor(0x38BDF8, alpha: 0.0), 1.0)
    ]) {
        ctx.drawRadialGradient(
            screenGlow,
            startCenter: CGPoint(x: 680, y: 630),
            startRadius: 0,
            endCenter: CGPoint(x: 680, y: 630),
            endRadius: 280,
            options: []
        )
    }
    ctx.restoreGState()

    // Diagonal glowing split beam
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: hexColor(0x38BDF8, alpha: 0.95))
    ctx.setStrokeColor(hexColor(0x7DD3FC, alpha: 0.9))
    ctx.setLineWidth(6.0)
    ctx.move(to: splitBottom)
    ctx.addLine(to: splitTop)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(hexColor(0xFFFFFF, alpha: 0.96))
    ctx.setLineWidth(2.6)
    ctx.move(to: splitBottom)
    ctx.addLine(to: splitTop)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Refined HiDPI Optical Magnifier Badge ("2×")
    let badgeRect = CGRect(x: 508, y: 460, width: 224, height: 152)
    let badgeRadius: CGFloat = 34
    let badgePath = roundedRectPath(badgeRect, radius: badgeRadius)

    // Outer soft cyan-black shadow/glow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: rgba(3, 10, 28, 0.55))
    ctx.addPath(badgePath)
    ctx.setFillColor(rgba(12, 24, 48, 0.65))
    ctx.fillPath()
    ctx.restoreGState()

    // Frosted optical lens interior
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()
    if let badgeBgGrad = makeLinearGradient([
        (rgba(255, 255, 255, 0.22), 0.0),
        (rgba(56, 189, 248, 0.16), 0.5),
        (rgba(15, 23, 42, 0.45), 1.0)
    ]) {
        ctx.drawLinearGradient(
            badgeBgGrad,
            start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
            end: CGPoint(x: badgeRect.midX, y: badgeRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp luminous lens border
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.setLineWidth(4.0)
    ctx.setStrokeColor(rgba(240, 249, 255, 0.92))
    ctx.strokePath()
    ctx.restoreGState()

    // "2×" Typography centered inside badge
    let font = NSFont.systemFont(ofSize: 94, weight: .heavy)
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
        .paragraphStyle: paragraph,
        .kern: -2.0
    ]
    let label = NSAttributedString(string: "2×", attributes: attrs)
    let textSize = label.size()

    // Draw using NSGraphicsContext flipped=false (y-up)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: rgba(2, 12, 32, 0.45))
    // Optical vertical centering inside badge
    let textRect = CGRect(
        x: badgeRect.minX,
        y: badgeRect.midY - textSize.height / 2.0 + 3.0,
        width: badgeRect.width,
        height: textSize.height
    )
    label.draw(in: textRect)
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    // Subtle top diagonal glass reflection across the screen
    let glassPath = CGMutablePath()
    glassPath.move(to: CGPoint(x: screenRect.minX, y: screenRect.maxY))
    glassPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.maxY))
    glassPath.addLine(to: CGPoint(x: screenRect.maxX, y: screenRect.maxY - 110))
    glassPath.addLine(to: CGPoint(x: screenRect.minX, y: screenRect.maxY - 40))
    glassPath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(glassPath)
    ctx.clip()
    if let sheenGrad = makeLinearGradient([
        (rgba(255, 255, 255, 0.12), 0.0),
        (rgba(255, 255, 255, 0.0), 1.0)
    ]) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: screenRect.midX, y: screenRect.maxY),
            end: CGPoint(x: screenRect.midX, y: screenRect.maxY - 110),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.restoreGState() // end screenRect clip

    // 4. Crisp 1.5px top-light glass inner stroke on the squircle body
    let innerStrokeRect = bodyRect.insetBy(dx: 0.75, dy: 0.75)
    let innerStrokePath = roundedRectPath(innerStrokeRect, radius: cornerRadius - 0.75)

    ctx.saveGState()
    ctx.addPath(innerStrokePath)
    ctx.setLineWidth(1.5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let strokeGrad = makeLinearGradient([
        (rgba(255, 255, 255, 0.42), 0.0),
        (rgba(255, 255, 255, 0.14), 0.35),
        (rgba(255, 255, 255, 0.04), 1.0)
    ]) {
        ctx.drawLinearGradient(
            strokeGrad,
            start: CGPoint(x: 512, y: bodyRect.maxY),
            end: CGPoint(x: 512, y: bodyRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.restoreGState() // end squircle body clip
}

// MARK: - Exact Pixel PNG Export

func renderPNG(pixelSize: Int, to url: URL) throws {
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
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create NSBitmapImageRep"])
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create NSGraphicsContext"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let cgCtx = nsCtx.cgContext
    cgCtx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    let scale = CGFloat(pixelSize) / 1024.0
    cgCtx.scaleBy(x: scale, y: scale)
    drawRetinaScaleIcon(in: cgCtx)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

// MARK: - Main Execution

let fileManager = FileManager.default
let projectRoot = URL(fileURLWithPath: #filePath).standardizedFileURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = projectRoot.appendingPathComponent("Resources", isDirectory: true)
let icnsOutputURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let previewOutputURL = resourcesDir.appendingPathComponent("AppIcon.png")

try fileManager.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let tempDir = fileManager.temporaryDirectory.appendingPathComponent("RetinaScaleIcon_\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

defer {
    try? fileManager.removeItem(at: tempDir)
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
    ("icon_512x512@2x.png", 1024)
]

for spec in iconSpecs {
    let targetURL = iconsetDir.appendingPathComponent(spec.name)
    try renderPNG(pixelSize: spec.pixels, to: targetURL)
}

// Copy 1024x1024 preview image
let highResURL = iconsetDir.appendingPathComponent("icon_512x512@2x.png")
if fileManager.fileExists(atPath: previewOutputURL.path) {
    try fileManager.removeItem(at: previewOutputURL)
}
try fileManager.copyItem(at: highResURL, to: previewOutputURL)

// Pack into .icns using iconutil
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsOutputURL.path]

let pipe = Pipe()
process.standardError = pipe
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    let errData = pipe.fileHandleForReading.readDataToEndOfFile()
    let errMsg = String(data: errData, encoding: .utf8) ?? "Unknown iconutil error"
    fputs("iconutil failed: \(errMsg)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated \(icnsOutputURL.path)")
print("Generated \(previewOutputURL.path)")
