import AppKit

enum Tool: String, Codable, CaseIterable {
    case arrow, text, rectangle, rounded, ellipse, line, pen, highlighter, stamp, mosaic, redact, crop, select

    var title: String {
        switch self {
        case .arrow: return String(localized: "Arrow", bundle: .sketto)
        case .text: return String(localized: "Text", bundle: .sketto)
        case .rectangle: return String(localized: "Rectangle", bundle: .sketto)
        case .rounded: return String(localized: "Rounded Rectangle", bundle: .sketto)
        case .ellipse: return String(localized: "Ellipse", bundle: .sketto)
        case .line: return String(localized: "Line", bundle: .sketto)
        case .pen: return String(localized: "Pen", bundle: .sketto)
        case .highlighter: return String(localized: "Highlighter", bundle: .sketto)
        case .stamp: return String(localized: "Stamp", bundle: .sketto)
        case .mosaic: return String(localized: "Pixelate", bundle: .sketto)
        case .redact: return String(localized: "Black Out", bundle: .sketto)
        case .crop: return String(localized: "Crop and Resize", bundle: .sketto)
        case .select: return String(localized: "Select", bundle: .sketto)
        }
    }

    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .rectangle: return "rectangle"
        case .rounded: return "rectangle.roundedtop"
        case .ellipse: return "oval"
        case .line: return "line.diagonal"
        case .pen: return "pencil"
        case .highlighter: return "highlighter"
        case .stamp: return "checkmark.circle"
        case .mosaic: return "squareshape.split.3x3"
        case .redact: return "rectangle.fill"
        case .crop: return "crop"
        case .select: return "cursorarrow"
        }
    }

    var key: String {
        switch self {
        case .arrow: return "a"
        case .text: return "t"
        case .rectangle: return "r"
        case .rounded: return "u"
        case .ellipse: return "o"
        case .line: return "l"
        case .pen: return "m"
        case .highlighter: return "i"
        case .stamp: return "s"
        case .mosaic: return "x"
        case .redact: return "b"
        case .crop: return "k"
        case .select: return "v"
        }
    }

    var isSketch: Bool { self == .pen || self == .highlighter }
    var isMask: Bool { self == .mosaic || self == .redact }
    var isBox: Bool { self == .rectangle || self == .rounded || self == .ellipse }
    var hasEnds: Bool { self == .arrow || self == .line }
    var group: Tool {
        switch self {
        case .rectangle, .rounded, .ellipse, .line: return .rectangle
        case .pen, .highlighter: return .pen
        case .redact: return .mosaic
        default: return self
        }
    }
    var hint: String {
        switch self {
        case .arrow: return String(localized: "Drag for an arrow   ⇧ Snap   ⌥ Reverse", bundle: .sketto)
        case .text: return String(localized: "Click to type   Double-click to edit   ⌘↩ Done", bundle: .sketto)
        case .rectangle, .rounded, .ellipse: return String(localized: "Drag to draw   ⇧ Lock proportions", bundle: .sketto)
        case .line: return String(localized: "Drag for a line   ⇧ Snap angle", bundle: .sketto)
        case .pen, .highlighter: return String(localized: "Drag to draw   ⇧ Straight line", bundle: .sketto)
        case .stamp: return String(localized: "Drag for a leader   Double-click to label", bundle: .sketto)
        case .mosaic: return String(localized: "Drag to pixelate   B Black Out", bundle: .sketto)
        case .redact: return String(localized: "Drag to black out   X Pixelate", bundle: .sketto)
        case .crop: return String(localized: "Drag to crop   ↩ Apply   Esc Cancel", bundle: .sketto)
        case .select: return String(localized: "Drag to select   ⇧ Add   Arrow keys to move", bundle: .sketto)
        }
    }
}

enum Stamp: String, CaseIterable, Codable {
    case approved, rejected, question, attention, perfect, step
    var symbol: String {
        switch self {
        case .approved: return "checkmark.circle.fill"
        case .rejected: return "xmark.circle.fill"
        case .question: return "questionmark.circle.fill"
        case .attention: return "exclamationmark.circle.fill"
        case .perfect: return "star.circle.fill"
        case .step: return "1.circle.fill"
        }
    }
    var title: String {
        switch self {
        case .approved: return String(localized: "Approved", bundle: .sketto)
        case .rejected: return String(localized: "Rejected", bundle: .sketto)
        case .question: return String(localized: "Question", bundle: .sketto)
        case .attention: return String(localized: "Attention", bundle: .sketto)
        case .perfect: return String(localized: "Perfect", bundle: .sketto)
        case .step: return String(localized: "Step", bundle: .sketto)
        }
    }
    var glyph: String {
        switch self {
        case .approved: return "✓"
        case .rejected: return "×"
        case .question: return "?"
        case .attention: return "!"
        case .perfect: return "★"
        case .step: return "1"
        }
    }
    var color: Ink {
        switch self {
        case .approved: return Ink(0x22B477)
        case .rejected: return Ink(0xF73958)
        case .question: return Ink(0x248CE9)
        case .attention: return Ink(0xF69219)
        case .perfect: return Ink(0x9555CB)
        case .step: return Ink.palette[0]
        }
    }
}

struct Ink: Codable, Equatable {
    let rgb: UInt32
    init(_ rgb: UInt32) { self.rgb = rgb & 0xFFFFFF }
    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        func channel(_ component: CGFloat) -> UInt32 {
            UInt32((min(1, max(0, component)) * 255).rounded())
        }
        self.init(channel(c.redComponent) << 16 | channel(c.greenComponent) << 8 | channel(c.blueComponent))
    }
    var color: NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    static let palette = [0xEF2365, 0xFA4D31, 0xFF9400, 0xFFD30A, 0x2BB969, 0x19A6E6,
                          0x315BEC, 0x9542CE, 0x17191D, 0x85878D, 0xFFFFFF].map { Ink(UInt32($0)) }
}

struct Paint: Codable, Equatable {
    static let widths: [CGFloat] = [2, 4, 7, 12, 20]
    var ink = Ink.palette[0]
    var width: CGFloat = widths[2]
    var outline = true
    var fill = false
    var fontName = ""
    var stamp = Stamp.approved
    var lineWidth: CGFloat { max(0.5, width) }
    var fontSize: CGFloat { max(4, width * 4.5 + 6) }
    var font: NSFont {
        if !fontName.isEmpty, let font = NSFont(name: fontName, size: fontSize) { return font }
        return .systemFont(ofSize: fontSize, weight: .bold)
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, b: CGFloat) -> CGPoint { CGPoint(x: a.x * b, y: a.y * b) }
    var length: CGFloat { hypot(x, y) }
    var angle: CGFloat { atan2(y, x) }
    var unit: CGPoint { length > 0.001 ? self * (1 / length) : .init(x: 1, y: 0) }
    var normal: CGPoint { CGPoint(x: -y, y: x) }
    func rotated(_ radians: CGFloat, around pivot: CGPoint = .zero) -> CGPoint {
        guard radians != 0 else { return self }
        return (self - pivot).applying(CGAffineTransform(rotationAngle: radians)) + pivot
    }
    func snapped(from base: CGPoint, square: Bool) -> CGPoint {
        let d = self - base
        if square {
            let s = max(abs(d.x), abs(d.y))
            return base + CGPoint(x: d.x < 0 ? -s : s, y: d.y < 0 ? -s : s)
        }
        let step = CGFloat.pi / 4
        let theta = (d.angle / step).rounded() * step
        return base + CGPoint(x: cos(theta), y: sin(theta)) * d.length
    }
    func clamped(to r: CGRect) -> CGPoint {
        CGPoint(x: min(r.maxX, max(r.minX, x)), y: min(r.maxY, max(r.minY, y)))
    }
    func distanceToLine(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let offset = self - a, v = b - a
        let dot = offset.x * v.x + offset.y * v.y
        let t = max(0, min(1, dot / max(0.0001, v.x * v.x + v.y * v.y)))
        return (offset - v * t).length
    }
}

extension CGRect {
    init(between a: CGPoint, and b: CGPoint) {
        self = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
    }
    var center: CGPoint { CGPoint(x: midX, y: midY) }
    var corners: [CGPoint] {
        [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
         CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)]
    }
    var handles: [CGPoint] {
        corners + [CGPoint(x: midX, y: minY), CGPoint(x: maxX, y: midY),
                   CGPoint(x: midX, y: maxY), CGPoint(x: minX, y: midY)]
    }
    func outset(_ delta: CGFloat) -> CGRect { insetBy(dx: -delta, dy: -delta) }
    func movingHandle(_ index: Int, to point: CGPoint) -> CGRect {
        var a = origin, b = CGPoint(x: maxX, y: maxY)
        if [0, 3, 7].contains(index) { a.x = point.x }
        if [0, 1, 4].contains(index) { a.y = point.y }
        if [1, 2, 5].contains(index) { b.x = point.x }
        if [2, 3, 6].contains(index) { b.y = point.y }
        return CGRect(between: a, and: b)
    }
}

extension CGSize {
    var rect: CGRect { CGRect(origin: .zero, size: self) }
    var label: String { "\(Int(width.rounded())) × \(Int(height.rounded()))" }
    var isUsable: Bool {
        width >= 1 && height >= 1 && width <= 32768 && height <= 32768 && width * height <= 80_000_000
    }
}
