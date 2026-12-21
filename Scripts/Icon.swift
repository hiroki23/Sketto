import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let preview = CommandLine.arguments.contains("--preview")
let start = preview ? NSColor(srgbRed: 0.05, green: 0.76, blue: 0.98, alpha: 1)
                    : NSColor(srgbRed: 1, green: 0.30, blue: 0.48, alpha: 1)
let end = preview ? NSColor(srgbRed: 0.12, green: 0.22, blue: 0.83, alpha: 1)
                  : NSColor(srgbRed: 0.8, green: 0.01, blue: 0.27, alpha: 1)

// Draw the badge as paths so its shape stays consistent at every icon size.
func drawPreviewBadge(_ g: CGContext) {
    g.saveGState()
    g.translateBy(x: 784, y: 240)
    g.setFillColor(NSColor(srgbRed: 1, green: 0.84, blue: 0.23, alpha: 1).cgColor)
    g.fillEllipse(in: CGRect(x: -170, y: -170, width: 340, height: 340))
    g.setStrokeColor(NSColor(srgbRed: 0.05, green: 0.12, blue: 0.36, alpha: 1).cgColor)
    g.setLineWidth(49)
    g.setLineCap(.round)
    g.setLineJoin(.round)
    g.move(to: CGPoint(x: -45, y: -79))
    g.addLine(to: CGPoint(x: -45, y: 79))
    g.addLine(to: CGPoint(x: 15, y: 79))
    g.addArc(center: CGPoint(x: 15, y: 29), radius: 50, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
    g.addLine(to: CGPoint(x: -45, y: -21))
    g.strokePath()
    g.restoreGState()
}

for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = side * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        let g = context.cgContext
        g.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190)
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: -0.018 * CGFloat(pixels)), blur: CGFloat(pixels) * 0.026,
                    color: NSColor.black.withAlphaComponent(0.27).cgColor)
        NSColor.white.setFill()
        tile.fill()
        g.restoreGState()
        NSGradient(starting: start, ending: end)!.draw(in: tile, angle: -70)
        NSColor.white.setStroke()
        let capture = NSBezierPath()
        for i in 0..<4 {
            let corner = NSBezierPath()
            corner.move(to: CGPoint(x: 245, y: 640))
            corner.line(to: CGPoint(x: 245, y: 717))
            corner.curve(to: CGPoint(x: 307, y: 779), controlPoint1: CGPoint(x: 245, y: 754), controlPoint2: CGPoint(x: 270, y: 779))
            corner.line(to: CGPoint(x: 384, y: 779))
            var t = AffineTransform()
            t.translate(x: 512, y: 512)
            t.rotate(byDegrees: CGFloat(i * 90))
            t.translate(x: -512, y: -512)
            corner.transform(using: t)
            capture.append(corner)
        }
        capture.lineWidth = 49
        capture.lineCapStyle = .round
        capture.stroke()
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: 333, y: 327))
        for p in [CGPoint(x: 525, y: 575), CGPoint(x: 450, y: 608),
                  CGPoint(x: 692, y: 695), CGPoint(x: 610, y: 449), CGPoint(x: 577, y: 522)] {
            arrow.line(to: p)
        }
        arrow.close()
        arrow.lineJoinStyle = .round
        arrow.lineWidth = 26
        NSColor.white.setFill()
        arrow.fill()
        arrow.stroke()
        if preview { drawPreviewBadge(g) }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        let name = "icon_\(side)x\(side)\(suffix).png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
