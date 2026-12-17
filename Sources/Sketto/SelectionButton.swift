import AppKit

/// A screen-sized control over the canvas. It never becomes part of a document.
final class SelectionButton: ActionButton {
    private var hovered = false { didSet { needsDisplay = true } }
    var menuOpen = false { didSet { needsDisplay = true } }

    init() {
        super.init("", help: String(localized: "Edit (right-click)", bundle: .sketto))
        isBordered = false
        setButtonType(.momentaryChange)
        setFrameSize(CGSize(width: 32, height: 30))
        isHidden = true
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidHide() { super.viewDidHide(); hovered = false }
    override func rightMouseDown(with event: NSEvent) { perform?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let active = hovered || isHighlighted || menuOpen
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 4), xRadius: 11, yRadius: 11)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.set()
        (active ? NSColor.systemBlue : NSColor.controlBackgroundColor).setFill()
        pill.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.systemBlue.withAlphaComponent(0.55).setStroke()
        pill.stroke()
        (active ? NSColor.white : NSColor.systemBlue).setFill()
        for dx in [CGFloat(-6), 0, 6] {
            let center = bounds.center + CGPoint(x: dx, y: 0)
            NSBezierPath(ovalIn: CGRect(origin: center, size: .zero).outset(1.75)).fill()
        }
    }

    func place(by box: CGRect, handles: [CGPoint], in viewport: CGRect) {
        let safe = viewport.insetBy(dx: 4, dy: 4)
        let half = bounds.center
        let limits = safe.insetBy(dx: half.x, dy: half.y)
        guard safe.width > bounds.width, safe.height > bounds.height, box.intersects(viewport) else {
            isHidden = true
            return
        }
        // Align with the bottom handle, independent of stroke width and zoom.
        // The first four handles are the corners, before any rotation handle.
        let bottom = handles.count >= 4 ? handles.prefix(4).map(\.y).max() ?? box.maxY : box.maxY
        let dx = half.x + 10, dy = half.y + 10
        let outside = [
            CGPoint(x: box.maxX + dx, y: bottom),
            CGPoint(x: box.maxX - half.x, y: box.maxY + dy),
            CGPoint(x: box.minX - dx, y: bottom),
            CGPoint(x: box.maxX + dx, y: box.minY),
            CGPoint(x: box.maxX - half.x, y: box.minY - dy)
        ]
        // A zoomed selection can fill the viewport. Allow the button just
        // inside the visible corner only when no outside position fits.
        let visible = box.intersection(viewport)
        let inside = [
            CGPoint(x: visible.maxX - dx, y: visible.maxY - dy),
            CGPoint(x: visible.maxX - dx, y: visible.minY + dy),
            CGPoint(x: visible.minX + dx, y: visible.maxY - dy),
            CGPoint(x: visible.maxX - dx, y: visible.maxY - 2 * dy)
        ]
        func frameAt(_ center: CGPoint) -> CGRect {
            let origin = center.clamped(to: limits) - half
            return CGRect(origin: CGPoint(x: round(origin.x), y: round(origin.y)), size: bounds.size)
        }
        let candidates = outside.map(frameAt).filter { !$0.intersects(box.outset(6)) } + inside.map(frameAt)
        for candidate in candidates {
            guard !handles.contains(where: { candidate.outset(8).contains($0) }) else { continue }
            if candidate != frame { setFrameOrigin(candidate.origin) }
            isHidden = false
            return
        }
        isHidden = true
    }
}
