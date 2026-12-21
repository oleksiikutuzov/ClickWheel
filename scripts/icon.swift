import AppKit
import ImageIO
import UniformTypeIdentifiers

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderCGImage(points: Int, scale: Int) -> CGImage {
    let pixels = points * scale
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: points, height: points)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(points)

    let inset = s * 0.095
    let card = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgPath = NSBezierPath(roundedRect: card, xRadius: card.width * 0.225, yRadius: card.height * 0.225)
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.09, green: 0.16, blue: 0.38, alpha: 1),
        NSColor(srgbRed: 0.14, green: 0.39, blue: 0.92, alpha: 1),
        NSColor(srgbRed: 0.06, green: 0.65, blue: 0.91, alpha: 1)
    ])!
    gradient.draw(in: bgPath, angle: 55)

    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(0.5, s * 0.012)
    bgPath.stroke()

    let barWidth = s * 0.068
    let gap = s * 0.048
    let heights: [CGFloat] = [0.20, 0.36, 0.50, 0.36, 0.20]
    let totalW = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    let startX = (s - totalW) / 2
    let centerY = s * 0.54

    NSColor.white.setFill()
    for (i, h) in heights.enumerated() {
        let barH = s * h
        let rect = NSRect(x: startX + CGFloat(i) * (barWidth + gap), y: centerY - barH / 2, width: barWidth, height: barH)
        NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
    }

    let dockW = totalW * 0.78
    let dockH = s * 0.048
    let dockRect = NSRect(x: (s - dockW) / 2, y: s * 0.22, width: dockW, height: dockH)
    NSColor.white.withAlphaComponent(0.75).setFill()
    NSBezierPath(roundedRect: dockRect, xRadius: dockH / 2, yRadius: dockH / 2).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

let specs: [(Int, Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2),
    (128, 1), (128, 2), (256, 1), (256, 2),
    (512, 1), (512, 2)
]
guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.icns.identifier as CFString, specs.count, nil) else {
    fatalError("Could not create ICNS destination")
}
for (pts, scale) in specs {
    let dpi = scale * 72
    let props = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
    CGImageDestinationAddImage(dest, renderCGImage(points: pts, scale: scale), props)
}
precondition(CGImageDestinationFinalize(dest), "Failed to finalize AppIcon.icns")
