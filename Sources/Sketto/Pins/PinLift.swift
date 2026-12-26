import AppKit

/// Lifts a new capture off the screen for a moment, like picking up a sheet of paper.
/// It draws on top of the pin, which never moves, so clicks and side-by-side comparison work from the start.
final class PinLift: NSPanel {
    static let duration = 0.22

    init(_ image: CGImage, over pin: NSWindow) {
        super.init(contentRect: pin.frame.insetBy(dx: -PinGlow.margin, dy: -PinGlow.margin),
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

        let body = root.bounds.insetBy(dx: PinGlow.margin, dy: PinGlow.margin)
        // The screen around a new capture looks like the capture, whichever appearance the system uses.
        let shadow = PinGlow.shadow(in: root.bounds, light: Self.isDark(image))
        root.addSublayer(shadow)
        animate(shadow, "shadowOpacity", [0, 0.5, 0])

        // Brighten the edge of the pin for as long as it is lifted.
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let rest = still ? 0 : PinPanel.edgeOpacity
        let edge = CALayer()
        edge.frame = body
        edge.borderWidth = 1
        edge.borderColor = .white
        edge.opacity = 0
        root.addSublayer(edge)
        animate(edge, "opacity", [rest, 0.9, rest])

        guard !still else { return }
        let sheet = CALayer()
        sheet.frame = body
        sheet.contents = image
        sheet.opacity = 0
        root.insertSublayer(sheet, below: edge)
        animate(sheet, "opacity", [1, 1, 1])
        // Grow by the same few points at any size, so small images visibly move and large ones stay calm.
        for layer in [sheet, edge] { animate(layer, "transform.scale", [1, 1 + 6 / max(body.width, body.height), 1]) }
    }

    static func isDark(_ image: CGImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels.reduce(0) { $0 + Int($1) } < 128 * pixels.count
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
