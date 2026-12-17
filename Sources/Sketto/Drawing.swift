import AppKit

enum SkettoError: LocalizedError {
    case message(String)
    case imageSize
    case unreadable
    case encoding
    case invalidDocument
    case cancelled

    var errorDescription: String? {
        switch self {
        case .message(let s): return s
        case .imageSize: return String(localized: "Choose a size between 1 and 32,768 pixels per side, up to 80 million pixels in total.", bundle: .sketto)
        case .unreadable: return String(localized: "Sketto couldn’t read this image or PDF.", bundle: .sketto)
        case .encoding: return String(localized: "Export failed. Try another format or a smaller size.", bundle: .sketto)
        case .invalidDocument: return String(localized: "This Sketto document is damaged or uses an unsupported version.", bundle: .sketto)
        case .cancelled: return String(localized: "Canceled.", bundle: .sketto)
        }
    }
}

extension CGImage {
    var pixelSize: CGSize { CGSize(width: width, height: height) }
    func displayImage(size: CGSize? = nil) -> NSImage { NSImage(cgImage: self, size: size ?? pixelSize) }
}

extension CGContext {
    func withState(_ draw: () -> Void) {
        saveGState()
        defer { restoreGState() }
        draw()
    }

    // Model coordinates start at the upper-left pixel everywhere, including PDF output.
    func paint(_ image: CGImage, in rect: CGRect) {
        withState {
            translateBy(x: rect.minX, y: rect.maxY)
            scaleBy(x: 1, y: -1)
            draw(image, in: rect.size.rect)
        }
    }

    func useAppKit(_ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: self, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        draw()
    }
}

enum Drawing {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func bitmap(_ size: CGSize, draw: (CGContext) throws -> Void) throws -> CGImage {
        guard size.isUsable, let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw SkettoError.imageSize }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        try draw(ctx)
        guard let image = ctx.makeImage() else { throw SkettoError.encoding }
        return image
    }

    static func render(_ base: CGImage, _ marks: [Mark], white: Bool = false) throws -> CGImage {
        if marks.isEmpty && !white { return base }
        return try bitmap(base.pixelSize) { ctx in
            if white {
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(base.pixelSize.rect)
            }
            ctx.paint(base, in: base.pixelSize.rect)
            for mark in marks {
                if mark.tool == .mosaic {
                    guard let previous = ctx.makeImage() else { throw SkettoError.encoding }
                    try mosaic(mark, over: previous, in: ctx)
                } else {
                    draw(mark, in: ctx)
                }
            }
        }
    }

    static func mosaic(_ m: Mark, over image: CGImage, in ctx: CGContext) throws {
        let area = m.bounds.integral.intersection(image.pixelSize.rect)
        guard !area.isEmpty else { return }
        let block = max(5, ToolSizes.mosaic.size(for: m.style.lineWidth).rounded())
        let size = CGSize(width: max(1, floor(area.width / block)), height: max(1, floor(area.height / block)))
        guard let crop = image.cropping(to: area) else { throw SkettoError.encoding }
        let sample = try bitmap(size) { g in
            g.setFillColor(NSColor.white.cgColor)
            g.fill(size.rect)
            g.paint(crop, in: size.rect)
        }
        ctx.withState {
            ctx.interpolationQuality = .none
            ctx.setShouldAntialias(false)
            ctx.setBlendMode(.copy)
            ctx.paint(sample, in: area)
        }
    }

    static func draw(_ m: Mark, in g: CGContext) {
        g.withState {
            let style = m.style
            if m.rotation != 0 {
                let c = m.bounds.center
                g.translateBy(x: c.x, y: c.y)
                g.rotate(by: m.rotation)
                g.translateBy(x: -c.x, y: -c.y)
            }
            g.setLineCap(.round)
            g.setLineJoin(.round)
            let color = style.ink.color.cgColor
            g.setStrokeColor(color)
            g.setFillColor(color)
            switch m.tool {
            case .text: g.useAppKit { drawText(m) }
            case .stamp: g.useAppKit { drawStamp(m, in: g) }
            case .redact:
                g.setShouldAntialias(false)
                g.setBlendMode(.copy)
                g.setFillColor(NSColor.black.cgColor)
                g.fill(m.bounds.integral)
            case .highlighter:
                g.setAlpha(0.42)
                g.setBlendMode(.multiply)
                g.setLineWidth(m.stroke)
                g.addPath(m.path)
                g.strokePath()
            case .arrow, .rectangle, .ellipse, .rounded, .line, .pen:
                let path = m.path
                let filled = m.tool == .arrow || m.tool.isBox && style.fill
                let rim = max(m.tool == .pen ? 0.5 : 1, min(style.lineWidth * 0.23, 4))
                let body = filled ? path : path.copy(strokingWithWidth: m.stroke, lineCap: .round,
                                                     lineJoin: .round, miterLimit: 4)
                if style.outline {
                    g.withState {
                        g.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.3, color: NSColor.black.withAlphaComponent(0.36).cgColor)
                        g.setLineWidth(2 * rim)
                        g.setStrokeColor(NSColor.white.cgColor)
                        g.setFillColor(NSColor.white.cgColor)
                        g.addPath(body)
                        g.drawPath(using: .fillStroke)
                    }
                }
                g.addPath(body)
                g.fillPath()
            case .mosaic, .crop, .select: break
            }
        }
    }

    private static func drawText(_ m: Mark) {
        let string = m.text as NSString
        let b = m.bounds
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        if m.style.outline {
            var attributes = m.textAttributes
            attributes[.strokeColor] = NSColor.white
            attributes[.strokeWidth] = -10
            attributes[.foregroundColor] = NSColor.white
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 2
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
            attributes[.shadow] = shadow
            string.draw(with: b, options: options, attributes: attributes)
        }
        string.draw(with: b, options: options, attributes: m.textAttributes)
    }

    private static func drawStamp(_ m: Mark, in g: CGContext) {
        let r = m.stampRadius, c = m.start
        let color = m.style.stamp.color.color
        let disk = CGRect(origin: c, size: .zero).outset(r)
        let thickness = max(1, r * 0.1)
        let tail = (m.end - c).unit
        let flag = CGMutablePath()
        flag.move(to: c + tail.normal * (r * 0.6))
        flag.addLine(to: m.end)
        flag.addLine(to: c - tail.normal * (r * 0.6))
        flag.closeSubpath()
        let hasTail = (m.end - c).length > r
        let tag = CGPath(roundedRect: m.labelRect, cornerWidth: r * 0.35, cornerHeight: r * 0.35, transform: nil)
        // Fill pieces independently so opposite path winding never cuts a hole in a join.
        var parts: [CGPath] = []
        if hasTail { parts.append(flag) }
        if !m.text.isEmpty { parts.append(tag) }
        parts.append(CGPath(ellipseIn: disk, transform: nil))
        for outline in [true, false] {
            g.setFillColor(outline ? NSColor.white.cgColor : color.cgColor)
            g.setStrokeColor(NSColor.white.cgColor)
            g.setLineWidth(thickness * 2)
            for part in parts {
                g.addPath(part)
                g.drawPath(using: outline ? .fillStroke : .fill)
            }
        }
        func centered(_ s: String, font: NSFont, at center: CGPoint) {
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let size = (s as NSString).size(withAttributes: attrs)
            (s as NSString).draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2),
                                 withAttributes: attrs)
        }
        func glyph(_ value: String) {
            centered(value, font: .systemFont(ofSize: 1.44 * r, weight: .heavy), at: c)
        }
        switch m.style.stamp {
        case .approved: glyph("✓")
        case .rejected:
            let d = r * 0.36
            g.setStrokeColor(NSColor.white.cgColor)
            g.setLineCap(.round)
            g.setLineWidth(r * 0.26)
            for offset in [CGPoint(x: d, y: d), CGPoint(x: d, y: -d)] {
                g.move(to: c - offset)
                g.addLine(to: c + offset)
            }
            g.strokePath()
        case .question: glyph("?")
        case .attention: glyph("!")
        case .perfect: glyph("★")
        case .step:
            let string = String(m.stepNumber ?? 1)
            let size = r * min(1.18, 2.24 / CGFloat(string.count))
            centered(string, font: .monospacedDigitSystemFont(ofSize: size, weight: .bold), at: c)
        }
        if !m.text.isEmpty {
            let direction: CGFloat = m.labelRect.midX < c.x ? -1 : 1
            centered(m.text, font: m.stampFont, at: m.labelRect.center + CGPoint(x: direction * r * 0.43, y: 0))
        }
    }
}
