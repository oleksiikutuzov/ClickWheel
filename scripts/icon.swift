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
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext
    let cSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let s = CGFloat(points)

    let inset = s * 0.095
    let card = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = card.width * 0.228
    let bgPath = NSBezierPath(roundedRect: card, xRadius: corner, yRadius: corner)

    // Ambient drop shadow
    NSGraphicsContext.saveGraphicsState()
    let outerShadow = NSShadow()
    outerShadow.shadowOffset = NSSize(width: 0, height: -s * 0.022)
    outerShadow.shadowBlurRadius = s * 0.045
    outerShadow.shadowColor = NSColor(srgbRed: 0.02, green: 0.06, blue: 0.18, alpha: 0.42)
    outerShadow.set()
    NSColor(srgbRed: 0.06, green: 0.14, blue: 0.36, alpha: 1).setFill()
    bgPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    bgPath.addClip()

    // 1. Rich multi-stop sapphire -> indigo -> electric cyan background
    let baseGradient = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 0.04, green: 0.08, blue: 0.24, alpha: 1), 0.0),
        (NSColor(srgbRed: 0.09, green: 0.24, blue: 0.68, alpha: 1), 0.45),
        (NSColor(srgbRed: 0.12, green: 0.50, blue: 0.94, alpha: 1), 0.82),
        (NSColor(srgbRed: 0.26, green: 0.76, blue: 1.00, alpha: 1), 1.0)
    )!
    baseGradient.draw(in: card, angle: 58)

    // 2. Seamless radial optical glows (bottom aqua caustic + top-left violet/ice bloom)
    func drawRadialGlow(center: CGPoint, radius: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat, alpha: CGFloat) {
        let colors = [
            CGColor(srgbRed: r, green: g, blue: b, alpha: alpha),
            CGColor(srgbRed: r, green: g, blue: b, alpha: alpha * 0.35),
            CGColor(srgbRed: r, green: g, blue: b, alpha: 0.0)
        ] as CFArray
        let locs: [CGFloat] = [0.0, 0.48, 1.0]
        if let grad = CGGradient(colorsSpace: cSpace, colors: colors, locations: locs) {
            cg.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        }
    }
    drawRadialGlow(center: CGPoint(x: s * 0.52, y: card.minY + card.height * 0.10), radius: card.width * 0.68, r: 0.22, g: 0.88, b: 1.0, alpha: 0.55)
    drawRadialGlow(center: CGPoint(x: card.minX + card.width * 0.22, y: card.maxY - card.height * 0.14), radius: card.width * 0.65, r: 0.72, g: 0.88, b: 1.0, alpha: 0.38)
    drawRadialGlow(center: CGPoint(x: card.maxX - card.width * 0.18, y: card.midY), radius: card.width * 0.52, r: 0.36, g: 0.32, b: 0.98, alpha: 0.32)

    // 3. Center frosted Liquid Glass disc halo behind waveform
    drawRadialGlow(center: CGPoint(x: s * 0.5, y: s * 0.53), radius: card.width * 0.42, r: 0.65, g: 0.92, b: 1.0, alpha: 0.22)

    // 4. Sculpted Liquid Glass Waveform Capsules + Dock Bar
    let barWidth = s * 0.074
    let gap = s * 0.044
    let heights: [CGFloat] = [0.20, 0.36, 0.50, 0.36, 0.20]
    let totalW = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    let startX = (s - totalW) / 2
    let centerY = s * 0.548

    var glyphRects = [(NSRect, CGFloat)]()
    for (i, h) in heights.enumerated() {
        let barH = s * h
        let r = NSRect(x: startX + CGFloat(i) * (barWidth + gap), y: centerY - barH / 2, width: barWidth, height: barH)
        glyphRects.append((r, barWidth / 2))
    }
    let dockW = totalW * 0.84
    let dockH = s * 0.054
    let dockRect = NSRect(x: (s - dockW) / 2, y: s * 0.212, width: dockW, height: dockH)
    glyphRects.append((dockRect, dockH / 2))

    for (index, item) in glyphRects.enumerated() {
        let (rect, rad) = item
        let isDock = index == glyphRects.count - 1
        let pill = NSBezierPath(roundedRect: rect, xRadius: rad, yRadius: rad)

        // Soft optical shadow beneath each floating glass rod
        NSGraphicsContext.saveGraphicsState()
        let drop = NSShadow()
        drop.shadowOffset = NSSize(width: 0, height: -s * 0.018)
        drop.shadowBlurRadius = s * 0.032
        drop.shadowColor = NSColor(srgbRed: 0.01, green: 0.06, blue: 0.22, alpha: 0.48)
        drop.set()
        NSColor(srgbRed: 0.78, green: 0.94, blue: 1.0, alpha: isDock ? 0.30 : 0.38).setFill()
        pill.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Translucent refractive Liquid Glass body
        NSGraphicsContext.saveGraphicsState()
        pill.addClip()

        let glassBody = NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: isDock ? 0.68 : 0.86), 0.0),
            (NSColor(srgbRed: 0.78, green: 0.93, blue: 1.00, alpha: isDock ? 0.38 : 0.52), 0.45),
            (NSColor(srgbRed: 0.62, green: 0.88, blue: 1.00, alpha: isDock ? 0.34 : 0.46), 0.75),
            (NSColor(srgbRed: 0.92, green: 0.99, blue: 1.00, alpha: isDock ? 0.64 : 0.80), 1.0)
        )!
        glassBody.draw(in: rect, angle: -72)

        // Cylindrical specular highlight along each glass capsule
        let specRect: NSRect
        if isDock {
            let specH = max(1.0, rect.height * 0.38)
            specRect = NSRect(x: rect.minX + rad * 0.45, y: rect.maxY - specH - rect.height * 0.12, width: max(1, rect.width - rad * 0.9), height: specH)
        } else {
            let specW = max(1.0, rect.width * 0.34)
            specRect = NSRect(x: rect.minX + rect.width * 0.12, y: rect.minY + rad * 0.35, width: specW, height: max(1, rect.height - rad * 0.7))
        }
        let specRadius = min(specRect.width, specRect.height) / 2
        let specPill = NSBezierPath(roundedRect: specRect, xRadius: specRadius, yRadius: specRadius)
        NSGradient(colors: [
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: isDock ? 0.42 : 0.62),
            NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
        ])!.draw(in: specPill, angle: -90)

        NSGraphicsContext.restoreGraphicsState()

        // Opposing-corner Fresnel glass rim on each capsule
        cg.saveGState()
        let ringW = max(0.6, s * 0.0055)
        let innerPill = NSBezierPath(roundedRect: rect.insetBy(dx: ringW, dy: ringW), xRadius: max(0.5, rad - ringW), yRadius: max(0.5, rad - ringW))
        let pillRing = NSBezierPath()
        pillRing.append(pill)
        pillRing.append(innerPill.reversed)
        pillRing.windingRule = .evenOdd
        pillRing.addClip()
        NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.96), 0.0),
            (NSColor(srgbRed: 0.70, green: 0.92, blue: 1.0, alpha: 0.32), 0.50),
            (NSColor(srgbRed: 0.88, green: 0.98, blue: 1.0, alpha: 0.82), 1.0)
        )!.draw(in: rect, angle: -52)
        cg.restoreGState()
    }

    // 5. Outer squircle Liquid Glass Fresnel rim bevel (bright top-left & bottom-right)
    cg.saveGState()
    let borderW = max(0.9, s * 0.012)
    let outerRim = NSBezierPath(roundedRect: card, xRadius: corner, yRadius: corner)
    let innerRim = NSBezierPath(roundedRect: card.insetBy(dx: borderW, dy: borderW), xRadius: max(1, corner - borderW), yRadius: max(1, corner - borderW))
    let borderRing = NSBezierPath()
    borderRing.append(outerRim)
    borderRing.append(innerRim.reversed)
    borderRing.windingRule = .evenOdd
    borderRing.addClip()

    NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.88), 0.0),
        (NSColor(srgbRed: 0.55, green: 0.86, blue: 1.0, alpha: 0.22), 0.42),
        (NSColor(srgbRed: 0.25, green: 0.68, blue: 1.0, alpha: 0.18), 0.60),
        (NSColor(srgbRed: 0.82, green: 0.97, blue: 1.0, alpha: 0.74), 1.0)
    )!.draw(in: card, angle: -48)
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

if outputURL.pathExtension.lowercased() == "png" {
    let img = renderCGImage(points: 512, scale: 1)
    let rep = NSBitmapImageRep(cgImage: img)
    try rep.representation(using: .png, properties: [:])!.write(to: outputURL)
} else {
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
}
