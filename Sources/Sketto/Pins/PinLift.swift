import AppKit

/// Lifts a new capture off the screen for a moment, like picking up a sheet of paper.
/// It draws on top of the pin, which never moves, so clicks and side-by-side comparison work from the start.
final class PinLift: NSPanel {
    static let duration = 0.22
    private static let margin: CGFloat = 48

    init(_ image: CGImage, over pin: NSWindow) {
        super.init(contentRect: pin.frame.insetBy(dx: -Self.margin, dy: -Self.margin),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = pin.level
        collectionBehavior = pin.collectionBehavior
        animationBehavior = .none
        alphaValue = pin.alphaValue
        let view = NSView(frame: frame.size.rect)
        view.wantsLayer = true
        view.setAccessibilityElement(false)
        contentView = view
        guard let root = view.layer else { return }

        let body = root.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let shadow = CALayer(), outside = CAShapeLayer(), path = CGMutablePath()
        shadow.frame = root.bounds
        shadow.shadowPath = CGPath(rect: body, transform: nil)
        shadow.shadowRadius = min(16, max(6, min(body.width, body.height) / 6))
        shadow.shadowOffset = CGSize(width: 0, height: -6)
        shadow.shadowOpacity = 0
        path.addRect(root.bounds)
        path.addRect(body)
        outside.path = path
        outside.fillRule = .evenOdd
        shadow.mask = outside
        root.addSublayer(shadow)
        animate(shadow, "shadowOpacity", [0, 0.5, 0])

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let sheet = CALayer()
        sheet.frame = body
        sheet.contents = image
        sheet.opacity = 0
        root.addSublayer(sheet)
        animate(sheet, "opacity", [1, 1, 1])
        // Grow by the same few points at any size, so small images visibly move and large ones stay calm.
        animate(sheet, "transform.scale", [1, 1 + 6 / max(body.width, body.height), 1])
    }

    private func animate(_ layer: CALayer, _ key: String, _ values: [CGFloat]) {
        let motion = CAKeyframeAnimation(keyPath: key)
        motion.values = values
        motion.keyTimes = [0, 0.45, 1]
        motion.duration = Self.duration
        motion.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        layer.add(motion, forKey: key)
    }
}
