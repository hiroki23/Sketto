import AppKit

struct Mark: Codable, Equatable, Identifiable {
    var id = UUID()
    var tool: Tool {
        didSet {
            if tool != oldValue { cornerRadius = tool == .rounded ? Self.defaultCornerRadius : nil }
        }
    }
    private static let defaultCornerRadius: CGFloat = 18
    private var cornerRadius: CGFloat?
    var style: Paint
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var stepNumber: Int?
    var isStep: Bool { tool == .stamp && style.stamp == .step }
    var rotation: CGFloat = 0

    init(_ tool: Tool, _ style: Paint, at start: CGPoint, to end: CGPoint? = nil) {
        self.tool = tool
        cornerRadius = tool == .rounded ? Self.defaultCornerRadius : nil
        self.style = style
        self.start = start
        self.end = end ?? start
        if tool.isSketch { points = [start] }
    }

    var stampRadius: CGFloat { ToolSizes.stamp.size(for: style.lineWidth) / 2 }
    var stampFont: NSFont { .systemFont(ofSize: max(9, stampRadius * 0.74), weight: .semibold) }
    var labelRect: CGRect {
        let r = stampRadius
        let size = (text as NSString).size(withAttributes: [.font: stampFont])
        let width = size.width.rounded(.up) + r * 1.55
        let toLeft = (end.x - start.x) > r
        return CGRect(x: toLeft ? start.x - width : start.x, y: start.y - r * 0.71,
                      width: width, height: r * 1.42)
    }
    var textAttributes: [NSAttributedString.Key: Any] {
        [.font: style.font, .foregroundColor: style.ink.color]
    }
    var bounds: CGRect {
        switch tool {
        case .text:
            let s = (text.isEmpty ? " " : text) as NSString
            let measured = s.boundingRect(with: CGSize(width: 200_000, height: 200_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: textAttributes)
            return CGRect(origin: start, size: CGSize(width: ceil(measured.width) + 2, height: ceil(measured.height) + 2))
        case .stamp:
            let disk = CGRect(origin: start, size: .zero).outset(stampRadius)
            return text.isEmpty ? disk : disk.union(labelRect)
        case .pen, .highlighter:
            return points.reduce(CGRect(origin: start, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        default:
            return CGRect(between: start, and: end)
        }
    }

    var outerBounds: CGRect {
        let b = bounds
        var result = b.corners.reduce(CGRect.null) {
            $0.union(CGRect(origin: $1.rotated(rotation, around: b.center), size: .zero))
        }
        if tool == .stamp { result = result.union(CGRect(origin: end, size: .zero)) }
        if tool == .arrow { result = result.union(arrowPath.boundingBoxOfPath) }
        return result.outset(tool.isMask ? 0 : stroke * 0.5 + 2)
    }

    var stroke: CGFloat { tool == .highlighter ? ToolSizes.highlighter.size(for: style.lineWidth) : style.lineWidth }

    var arrowPath: CGPath {
        let d = end - start, length = max(0.01, d.length)
        let axis = d.unit, cross = axis.normal
        let width = min(style.lineWidth, length * 0.13)
        let both = style.doubleHeaded == true
        let head = min(length * (both ? 0.39 : 0.56), max(width * 4.3, min(width * 6.2, length * 0.24)))
        let base = end - axis * head, neck = base + axis * (head * 0.25)
        let path = CGMutablePath()
        let tail = start + axis * (head * 0.75)
        let back = start + axis * head
        path.move(to: start)
        if both {
            path.addLine(to: back + cross * (head * 0.45))
            path.addLine(to: tail + cross * (width * 0.85))
        }
        path.addLine(to: neck + cross * (width * 0.85))
        path.addLine(to: base + cross * (head * 0.45))
        path.addLine(to: end)
        path.addLine(to: base - cross * (head * 0.45))
        path.addLine(to: neck - cross * (width * 0.85))
        if both {
            path.addLine(to: tail - cross * (width * 0.85))
            path.addLine(to: back - cross * (head * 0.45))
        }
        path.closeSubpath()
        return path
    }

    var effectiveCornerRadius: CGFloat {
        let shortSide = min(bounds.width, bounds.height)
        if let cornerRadius { return min(cornerRadius, shortSide * 0.4) }
        // Older .skt documents derived the radius from the stroke width.
        return min(shortSide / 2, max(8, style.lineWidth * 2.4))
    }

    var path: CGPath {
        let p = CGMutablePath()
        switch tool {
        case .arrow: return arrowPath
        case .line:
            p.move(to: start)
            p.addLine(to: end)
        case .rectangle, .mosaic, .redact: p.addRect(bounds)
        case .rounded:
            let r = effectiveCornerRadius
            p.addRoundedRect(in: bounds, cornerWidth: r, cornerHeight: r)
        case .ellipse: p.addEllipse(in: bounds)
        case .highlighter, .pen:
            p.move(to: start)
            if points.count <= 1 {
                p.addLine(to: start + CGPoint(x: 0.01, y: 0))
            } else {
                for i in 1..<points.count {
                    p.addQuadCurve(to: (points[i - 1] + points[i]) * 0.5, control: points[i - 1])
                }
                p.addLine(to: points.last!)
            }
        default: break
        }
        return p
    }

    func hit(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        let b = bounds
        let p = point.rotated(-rotation, around: b.center)
        switch tool {
        case .text, .mosaic, .redact: return b.outset(tolerance).contains(p)
        case .stamp:
            return b.outset(tolerance).contains(p) || p.distanceToLine(start, end) <= tolerance + 2
        case .arrow:
            return arrowPath.contains(p) || p.distanceToLine(start, end) <= tolerance + stroke
        case .line: return p.distanceToLine(start, end) <= tolerance + stroke / 2
        default:
            guard b.outset(stroke + tolerance).contains(p) else { return false }
            let shape = path
            if tool.isBox && style.fill && shape.contains(p) { return true }
            return shape.copy(strokingWithWidth: stroke + 2 * tolerance, lineCap: .round, lineJoin: .round,
                              miterLimit: 4).contains(p)
        }
    }

    func handles(at zoom: CGFloat) -> [CGPoint] {
        if tool.hasEnds { return [start, end] }
        if tool == .stamp {
            let tail = (start - end).length > stampRadius ? end : start + CGPoint(x: 0, y: stampRadius + 12 / zoom)
            return [tail, start + CGPoint(x: stampRadius, y: -stampRadius)]
        }
        let b = bounds
        var result = b.corners
        if tool.isBox {
            result = b.handles
            result.append(CGPoint(x: b.midX, y: b.minY - 22 / zoom))
        }
        if tool.isMask { result = b.handles }
        return result.map { $0.rotated(rotation, around: b.center) }
    }

    mutating func move(by d: CGPoint) {
        start = start + d
        end = end + d
        points = points.map { $0 + d }
    }

    mutating func adjust(handle: Int, to point: CGPoint, constrained: Bool) {
        let b = bounds
        if tool.hasEnds {
            let pivot = handle == 0 ? end : start
            let target = constrained ? point.snapped(from: pivot, square: false) : point
            if handle == 0 { start = target } else { end = target }
        } else if tool == .stamp {
            if handle == 0 { end = point }
            else { style.width = min(100, max(1, ((start - point).length / sqrt(2) - 8) / 2.6)) }
        } else if handle == 8 {
            let a = (point - b.center).angle + .pi / 2
            rotation = constrained ? (a * 12 / .pi).rounded() * .pi / 12 : a
        } else {
            var local = point.rotated(-rotation, around: b.center)
            let anchor = b.corners[(handle + 2) % 4]
            if constrained && handle < 4 {
                local = local.snapped(from: anchor, square: true)
            }
            let next = b.movingHandle(handle, to: local)
            if tool == .text {
                let factor = (point - anchor).length / max(1, (b.corners[handle] - anchor).length)
                style.width = min(160, max(0.5, style.width * factor))
                let delta = anchor - bounds.corners[(handle + 2) % 4]
                move(by: delta)
            } else if tool.isSketch {
                let scale = (point - anchor).length / max(1, (b.corners[handle] - anchor).length)
                guard (0.02...100).contains(scale) else { return }
                points = points.map { anchor + ($0 - anchor) * scale }
                start = points.first ?? start
                end = points.last ?? end
                style.width = min(160, max(0.5, style.width * scale))
            } else {
                guard next.width >= 1, next.height >= 1 else { return }
                let offset = next.center.rotated(rotation, around: b.center) - next.center
                start = next.origin + offset
                end = next.corners[2] + offset
            }
        }
    }

    mutating func transform(_ t: CGAffineTransform, scale: CGFloat = 1, turn: CGFloat = 0, mirror: Bool = false) {
        let oldBox = bounds
        let center = oldBox.center.applying(t)
        points = points.map { $0.applying(t) }
        start = start.applying(t)
        end = end.applying(t)
        style.width = min(1000, max(0.1, style.width * scale))
        if tool.isBox {
            if mirror { rotation = -rotation }
            if turn != 0 {
                let dimensions = oldBox.size
                start = center - CGPoint(x: dimensions.width / 2, y: dimensions.height / 2)
                end = center + CGPoint(x: dimensions.width / 2, y: dimensions.height / 2)
                rotation += turn
            }
        } else if tool == .text {
            let delta = center - bounds.center
            move(by: delta)
        }
    }

    var valid: Bool {
        guard tool != .crop, tool != .select, style.width.isFinite, (0.01...1000).contains(style.width),
              rotation.isFinite, (!tool.isMask || rotation == 0), text.utf8.count <= 1_000_000, points.count <= 1_000_000,
              style.fontName.count < 512 else { return false }
        func ok(_ p: CGPoint) -> Bool { abs(p.x) <= 1_000_000 && abs(p.y) <= 1_000_000 }
        if let cornerRadius, !(0...1_000_000).contains(cornerRadius) { return false }
        if let stepNumber, !(1...1_000_000).contains(stepNumber) { return false }
        return ok(start) && ok(end) && points.allSatisfy(ok)
    }
}
