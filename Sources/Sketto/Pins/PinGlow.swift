import AppKit

/// A pin's shadow in Dark Mode: a soft light around it, because a dark shadow disappears there.
/// It sits below the pin and keeps the system shadow, which still outlines the pin over a white page.
final class PinGlow: NSPanel {
    static let margin: CGFloat = 48
    static let opacity: Float = 0.5

    init(around pin: NSWindow) {
        super.init(contentRect: pin.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        level = pin.level
        let view = NSView()
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        contentView = view
        fit(pin)
    }

    func fit(_ pin: NSWindow) {
        collectionBehavior = pin.collectionBehavior
        alphaValue = pin.alphaValue
        let frame = pin.frame.insetBy(dx: -Self.margin, dy: -Self.margin)
        guard frame.size != self.frame.size || contentView?.layer?.sublayers == nil else {
            setFrameOrigin(frame.origin)
            return
        }
        setFrame(frame, display: true)
        let light = Self.shadow(in: frame.size.rect, light: true)
        light.shadowOpacity = Self.opacity
        contentView?.layer?.sublayers = [light]
    }

    /// Draws only outside the pin, so a translucent pin keeps its own colors.
    static func shadow(in bounds: CGRect, light: Bool) -> CALayer {
        let body = bounds.insetBy(dx: margin, dy: margin)
        let shadow = CALayer(), outside = CAShapeLayer(), path = CGMutablePath()
        shadow.frame = bounds
        shadow.shadowPath = CGPath(rect: body, transform: nil)
        shadow.shadowColor = light ? .white : .black
        shadow.shadowRadius = min(16, max(6, min(body.width, body.height) / 6))
        shadow.shadowOffset = CGSize(width: 0, height: light ? 0 : -6)
        path.addRect(bounds)
        path.addRect(body)
        outside.path = path
        outside.fillRule = .evenOdd
        shadow.mask = outside
        return shadow
    }
}
