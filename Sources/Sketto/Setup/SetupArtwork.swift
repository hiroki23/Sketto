import AppKit

/// Setup looks like a screenshot someone marked up in Sketto, drawn by the same code as real annotations.
enum SetupArt {
    static let pink = Ink.palette[0]
    static let canvas = NSColor(name: nil) { $0.isDark ? Ink(0x2F2126).color : Ink(0xFFF3F7).color }

    static func text(_ string: String, at point: CGPoint, size: CGFloat, ink: Ink = pink) -> Mark {
        var style = Paint()
        style.ink = ink
        style.width = (size - ToolSizes.text.offset) / ToolSizes.text.scale
        var mark = Mark(.text, style, at: point)
        mark.text = string
        return mark
    }
    static func arrow(from a: CGPoint, to b: CGPoint, width: CGFloat = 5) -> Mark {
        var style = Paint()
        style.width = width
        return Mark(.arrow, style, at: a, to: b)
    }
    static func frame(_ rect: CGRect) -> Mark {
        var style = Paint()
        style.width = 3
        return Mark(.rounded, style, at: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY))
    }
    static func stamp(_ number: Int, done: Bool, at point: CGPoint, diameter: CGFloat = 32) -> Mark {
        var style = Paint()
        style.stamp = done ? .approved : .step
        style.width = (diameter - ToolSizes.stamp.offset) / ToolSizes.stamp.scale
        var mark = Mark(.stamp, style, at: point)
        mark.stepNumber = done ? nil : number
        return mark
    }
    /// A stamp drops from above, squashes a little and settles. `t` is linear.
    static func stampSize(_ t: CGFloat) -> CGFloat {
        t < 0.55 ? 2.4 - 1.54 * pow(t / 0.55, 2) : 0.86 + 0.14 * min(1, (t - 0.55) / 0.3)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Draws marks that can grow into place. It never takes clicks from the controls underneath.
final class MarkView: FlippedView {
    var marks: (CGFloat) -> [Mark] = { _ in [] } { didSet { needsDisplay = true } }
    /// Turns elapsed time into progress. The default goes slightly past the end and back.
    var curve: (CGFloat) -> CGFloat = { 1 + 2.2 * pow($0 - 1, 3) + 1.2 * pow($0 - 1, 2) }
    private(set) var progress: CGFloat = 1
    private let motion = Motion()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        marks(progress).forEach { Drawing.draw($0, in: g) }
    }
    func show(_ time: CGFloat) {
        progress = curve(time)
        needsDisplay = true
    }
    func animate(duration: TimeInterval = 0.5, delay: TimeInterval = 0) {
        motion.run(duration, delay: delay) { [weak self] in self?.show($0 / duration) }
    }
}

final class SetupButton: ActionButton {
    enum Look { case strong, soft, plain, notice }
    var look = Look.soft { didSet { needsDisplay = true } }

    init(_ look: Look, action: (() -> Void)? = nil) {
        super.init("", action: action)
        self.look = look
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .default
    }
    required init?(coder: NSCoder) { fatalError() }
    private var textFont: NSFont { .systemFont(ofSize: look == .notice ? 12 : 13, weight: look == .plain ? .regular : .semibold) }
    var fittingWidth: CGFloat { ceil((title as NSString).size(withAttributes: [.font: textFont]).width) + 20 }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func draw(_ dirtyRect: NSRect) {
        let ink: NSColor
        switch look {
        case .strong:
            (isHighlighted ? Ink(0xC71950) : Ink(0xE32160)).color.setFill()
            ink = .white
        case .soft:
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.18 : 0.08).setFill()
            ink = .labelColor
        case .plain:
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.1 : 0).setFill()
            ink = .secondaryLabelColor
        case .notice:
            SetupArt.pink.color.withAlphaComponent(isHighlighted ? 0.28 : 0.14).setFill()
            ink = (effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? Ink(0xFF8FB0) : Ink(0xB8144A)).color
        }
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: ink]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
}

final class CanvasBackdrop: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        SetupArt.canvas.setFill()
        bounds.fill()
    }
}

/// A heading in Sketto's pink, underlined with a yellow highlighter.
final class Headline: FlippedView {
    var text = "" { didSet { setAccessibilityLabel(text); needsDisplay = true } }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text }
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.isDark
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 25, weight: .bold),
                                                         .foregroundColor: dark ? Ink(0xFF7DA3).color : Ink(0xE32160).color]
        let size = (text as NSString).size(withAttributes: attributes)
        Ink(0xFFD30A).color.withAlphaComponent(dark ? 0.32 : 0.6).setFill()
        NSBezierPath(roundedRect: CGRect(x: 0, y: size.height - 9, width: size.width + 6, height: 10), xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: 3, y: 0), withAttributes: attributes)
    }
}
