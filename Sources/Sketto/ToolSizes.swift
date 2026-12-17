import Foundation

/// UI sizes are in image pixels. Existing .skt files store a common style width.
struct ToolSizes {
    static let text = ToolSizes([12, 16, 24, 32, 48], scale: 4.5, offset: 6)
    static let highlighter = ToolSizes([6, 12, 18, 24, 36], scale: 3.3)
    static let stamp = ToolSizes([20, 28, 40, 52, 72], scale: 5.2, offset: 16)
    static let mosaic = ToolSizes([5, 9, 16, 28, 46], scale: 2.3)

    let pixels: [Int]
    let defaultIndex: Int
    let scale: CGFloat
    let offset: CGFloat

    init(_ pixels: [Int], defaultIndex: Int = 2, scale: CGFloat = 1, offset: CGFloat = 0) {
        self.pixels = pixels
        self.defaultIndex = defaultIndex
        self.scale = scale
        self.offset = offset
    }

    func width(at index: Int) -> CGFloat { (CGFloat(pixels[index]) - offset) / scale }
    func size(for width: CGFloat) -> CGFloat { width * scale + offset }
}

extension Tool {
    var sizes: ToolSizes? {
        switch self {
        case .arrow: return ToolSizes([2, 4, 7, 12, 20])
        case .text: return .text
        case .rectangle, .rounded, .ellipse, .line: return ToolSizes([1, 2, 4, 7, 12])
        case .pen: return ToolSizes([1, 2, 4, 7, 12], defaultIndex: 1)
        case .highlighter: return .highlighter
        case .stamp: return .stamp
        case .mosaic: return .mosaic
        case .redact, .crop, .select: return nil
        }
    }

    var sizeTitle: String {
        switch self {
        case .text: return String(localized: "Text size", bundle: .sketto)
        case .stamp: return String(localized: "Stamp diameter", bundle: .sketto)
        case .mosaic: return String(localized: "Block size", bundle: .sketto)
        default: return String(localized: "Line width", bundle: .sketto)
        }
    }
}
