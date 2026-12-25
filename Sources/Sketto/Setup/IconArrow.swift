import AppKit

/// Runs one short animation at a time. With Reduce Motion on, it goes straight to the end.
@MainActor
final class Motion {
    private var timer: Timer?

    func run(_ duration: TimeInterval, delay: TimeInterval = 0, step: @escaping (TimeInterval) -> Void) {
        stop()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { step(duration); return }
        step(0)
        let start = Date().addingTimeInterval(delay)
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard self != nil else { timer.invalidate(); return }
                let time = min(duration, max(0, Date().timeIntervalSince(start)))
                if time == duration { timer.invalidate() }
                step(time)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func stop() { timer?.invalidate() }
}

/// The arrow from the app icon, which hops out to point at the next step and returns when it's done.
/// Shapes and colors match Scripts/Icon.swift, so nothing shows while the arrow is home.
final class IconArrow: FlippedView {
    struct Pose: Equatable {
        var center: CGPoint, angle: CGFloat, scale: CGFloat
        /// 0 is the white arrow in the icon, 1 the pink arrow on the page.
        var color: CGFloat
    }
    private static let wiggle = 0.4, flight = 0.85, nudges = 2.4
    private static let shape: CGPath = {
        let path = CGMutablePath()
        // Relative to the middle of the icon's 1024-point canvas, with y pointing down.
        path.addLines(between: [CGPoint(x: -179, y: 185), CGPoint(x: 13, y: -63), CGPoint(x: -62, y: -96),
                                CGPoint(x: 180, y: -183), CGPoint(x: 98, y: 63), CGPoint(x: 65, y: -10)])
        path.closeSubpath()
        return path
    }()
    private let icon: CGRect, tip: CGPoint, preview: Bool
    private let motion = Motion()
    private(set) var pose: Pose? { didSet { needsDisplay = true } }

    /// `tip` is where the arrow points once it is out.
    init(icon: CGRect, tip: CGPoint, preview: Bool) {
        self.icon = icon
        self.tip = tip
        self.preview = preview
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(out: Bool) {
        motion.stop()
        pose = out ? along(1) : nil
    }
    func leave(arrived: @escaping () -> Void) {
        var pending = true
        motion.run(Self.wiggle + Self.flight + Self.nudges, delay: 0.35) { [weak self] time in
            guard let self else { return }
            pose = leaving(at: time)
            if pending && time >= Self.wiggle + Self.flight {
                pending = false
                arrived()
            }
        }
    }
    func comeHome(delay: TimeInterval) {
        motion.run(Self.flight, delay: delay) { [weak self] time in
            self?.pose = time == Self.flight ? nil : self?.along(1 - Self.ease(time / Self.flight))
        }
    }

    /// A wiggle inside the icon, the flight, then two gentle nudges toward the target.
    func leaving(at time: TimeInterval) -> Pose {
        if time < Self.wiggle {
            var pose = along(0)
            pose.angle = sin(time / Self.wiggle * 2 * .pi) * -0.24
            return pose
        }
        var pose = along(Self.ease(min(1, (time - Self.wiggle) / Self.flight)))
        let nudge = (time - Self.wiggle - Self.flight) / Self.nudges
        if nudge > 0 { pose.center.y -= (1 - cos(nudge * 4 * .pi)) * 3 }
        return pose
    }
    func along(_ t: CGFloat) -> Pose {
        let from = icon.center, unit = icon.width / 1024, angle = 2.65 * t, scale = unit + (0.122 - unit) * t
        let offset = CGPoint(x: 180, y: -183).applying(CGAffineTransform(rotationAngle: 2.65).scaledBy(x: 0.122, y: 0.122))
        let to = CGPoint(x: tip.x - offset.x, y: tip.y - offset.y)
        let a = CGPoint(x: from.x + 90, y: 4), b = CGPoint(x: to.x - 60, y: 0), s = 1 - t
        func mix(_ p: CGFloat, _ q: CGFloat, _ r: CGFloat, _ e: CGFloat) -> CGFloat {
            s * s * s * p + 3 * s * s * t * q + 3 * s * t * t * r + t * t * t * e
        }
        return Pose(center: CGPoint(x: mix(from.x, a.x, b.x, to.x), y: mix(from.y, a.y, b.y, to.y)),
                    angle: angle, scale: scale, color: min(1, t / 0.12))
    }
    private static func ease(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }

    override func draw(_ dirtyRect: NSRect) {
        guard let pose, let g = NSGraphicsContext.current?.cgContext else { return }
        hideIconArrow(in: g)
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: pose.center.x, y: pose.center.y)
        g.rotate(by: pose.angle)
        g.scaleBy(x: pose.scale, y: pose.scale)
        g.setLineJoin(.round)
        if pose.color > 0 {
            g.saveGState()
            g.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.3, color: NSColor.black.withAlphaComponent(0.36 * pose.color).cgColor)
            stroke(.white, 26 + 32 * pose.color, in: g)
            g.restoreGState()
        }
        let color = NSColor.white.blended(withFraction: pose.color, of: SetupArt.pink.color) ?? .white
        stroke(color, 26, in: g)
    }
    private func stroke(_ color: NSColor, _ width: CGFloat, in g: CGContext) {
        g.setFillColor(color.cgColor)
        g.setStrokeColor(color.cgColor)
        g.setLineWidth(width)
        g.addPath(Self.shape)
        g.drawPath(using: .fillStroke)
    }
    /// Paints the icon's own background over its arrow.
    private func hideIconArrow(in g: CGContext) {
        let start = preview ? NSColor(srgbRed: 0.05, green: 0.76, blue: 0.98, alpha: 1) : NSColor(srgbRed: 1, green: 0.30, blue: 0.48, alpha: 1)
        let end = preview ? NSColor(srgbRed: 0.12, green: 0.22, blue: 0.83, alpha: 1) : NSColor(srgbRed: 0.8, green: 0.01, blue: 0.27, alpha: 1)
        g.saveGState()
        defer { g.restoreGState() }
        g.translateBy(x: icon.midX, y: icon.midY)
        g.scaleBy(x: icon.width / 1024, y: icon.height / 1024)
        g.addPath(Self.shape.union(Self.shape.copy(strokingWithWidth: 60, lineCap: .round, lineJoin: .round, miterLimit: 4)))
        g.clip()
        g.scaleBy(x: 1, y: -1)
        NSGradient(starting: start, ending: end)?.draw(in: CGRect(x: -412, y: -412, width: 824, height: 824), angle: -70)
    }
}
