import Foundation

/// One shared level maps to tool-specific image pixels. Keep the width
/// conversions stable so existing .skt annotations retain their saved geometry.
struct ToolSizes: Equatable {
    static let arrow = ToolSizes([4, 6, 9, 12, 16])
    static let frame = ToolSizes([2, 3, 5, 8, 12])
    static let stroke = ToolSizes([2, 4, 6, 10, 16])
    static let text = ToolSizes([16, 24, 32, 48, 64], scale: 4.5, offset: 6)
    static let highlighter = ToolSizes([6, 12, 20, 30, 48], scale: 3.3)
    static let stamp = ToolSizes([24, 36, 48, 64, 84], scale: 5.2, offset: 16)
    static let mosaic = ToolSizes([8, 12, 18, 28, 46], scale: 2.3)

    let pixels: [Int]
    let scale: CGFloat
    let offset: CGFloat

    init(_ pixels: [Int], scale: CGFloat = 1, offset: CGFloat = 0) {
        self.pixels = pixels
        self.scale = scale
        self.offset = offset
    }

    func width(at index: Int) -> CGFloat { (CGFloat(pixels[index]) - offset) / scale }
    func size(for width: CGFloat) -> CGFloat { width * scale + offset }

    func closestLevel(to width: CGFloat) -> Int {
        pixels.indices.min { abs(self.width(at: $0) - width) < abs(self.width(at: $1) - width) } ?? 2
    }

    static var labels: [String] {
        [String(localized: "Smallest", bundle: .sketto),
         String(localized: "Small", bundle: .sketto),
         String(localized: "Medium", bundle: .sketto),
         String(localized: "Large", bundle: .sketto),
         String(localized: "Largest", bundle: .sketto)]
    }
}

extension Tool {
    var sizes: ToolSizes? {
        switch self {
        case .text: return .text
        case .arrow: return .arrow
        case .rectangle, .rounded, .ellipse: return .frame
        case .line, .pen: return .stroke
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
