import AppKit

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // A selector covers the entire display, including the menu bar and Dock.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class CaptureOverlay {
    enum Pick {
        case region(CaptureRegion)
        case window(WindowCandidate)
    }
    var windowMode: Bool {
        didSet { panels.forEach { $0.contentView?.needsDisplay = true } }
    }
    let windows: [WindowCandidate]
    private var panels = [SelectionPanel]()
    private var continuation: CheckedContinuation<Pick, Error>?
    private var events: Any?

    init(windows: [WindowCandidate], windowMode: Bool) {
        self.windows = windows
        self.windowMode = windowMode
    }

    func select(_ images: [FrozenScreen]) async throws -> Pick {
        for image in images {
            guard let display = NSScreen.screens.first(where: { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == image.id
            }) else { continue }
            let panel = SelectionPanel(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .screenSaver
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.isOpaque = true
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.setFrame(display.frame, display: false)
            panel.contentView = SelectorView(frame: display.frame.size.rect, source: image, overlay: self)
            panels.append(panel)
        }
        guard !panels.isEmpty else { throw SkettoError.message(String(localized: "Sketto couldn’t display the capture overlay.", bundle: .sketto)) }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            for panel in panels { panel.orderFrontRegardless() }
            let target = panels.first { $0.frame.contains(NSEvent.mouseLocation) } ?? panels.first!
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.contentView)
            events = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                if event.keyCode == 53 { self?.finish(nil); return nil }
                if event.keyCode == 49 && !event.isARepeat { self?.windowMode.toggle(); return nil }
                return event
            }
            NSCursor.crosshair.push()
        }
    }

    func finish(_ result: Pick?) {
        guard let continuation else { return }
        self.continuation = nil
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        NSCursor.pop()
        panels.forEach { $0.orderOut(nil); $0.close() }
        panels.removeAll()
        if let result { continuation.resume(returning: result) }
        else { continuation.resume(throwing: SkettoError.cancelled) }
    }
}

private final class SelectorView: FlippedView {
    let source: FrozenScreen
    weak var overlay: CaptureOverlay?
    var cursor = CGPoint.zero
    var start: CGPoint?
    private var tracking: NSTrackingArea?

    init(frame: CGRect, source: FrozenScreen, overlay: CaptureOverlay) {
        self.source = source
        self.overlay = overlay
        super.init(frame: frame)
        cursor = CaptureSource.cursor - source.frame.origin
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: overlay?.windowMode == true ? .pointingHand : .crosshair)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private var candidate: WindowCandidate? {
        guard let overlay else { return nil }
        return WindowCandidate.hit(cursor + source.frame.origin, in: overlay.windows,
                                   excluding: ProcessInfo.processInfo.processIdentifier)
    }
    private var selection: CGRect? {
        if overlay?.windowMode == true {
            guard let target = candidate else { return nil }
            return target.frame.offsetBy(dx: -source.frame.minX, dy: -source.frame.minY).intersection(bounds)
        }
        guard let start else { return nil }
        return CGRect(between: start, and: cursor).intersection(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        g.interpolationQuality = .none
        g.paint(source.image, in: bounds)
        g.setFillColor(NSColor.black.withAlphaComponent(0.34).cgColor)
        g.addRect(bounds)
        if let b = selection, !b.isEmpty { g.addRect(b) }
        g.fillPath(using: .evenOdd)
        let windowMode = overlay?.windowMode == true
        if let rect = selection, !rect.isEmpty {
            g.setStrokeColor(NSColor.white.cgColor)
            g.stroke(rect, width: 2)
            g.setStrokeColor(NSColor.systemBlue.cgColor)
            g.stroke(rect.insetBy(dx: 1, dy: 1), width: 1)
        }
        guard bounds.outset(1).contains(cursor) else { return }
        let scale = CGFloat(source.image.width) / source.frame.width
        let caption: String
        if !windowMode && start == nil {
            g.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            g.setLineWidth(0.5)
            g.move(to: CGPoint(x: cursor.x, y: 0))
            g.addLine(to: CGPoint(x: cursor.x, y: bounds.height))
            g.move(to: CGPoint(x: 0, y: cursor.y))
            g.addLine(to: CGPoint(x: bounds.width, y: cursor.y))
            g.strokePath()
            caption = String(localized: "Drag to select   Space for windows   Esc to cancel", bundle: .sketto)
        } else if windowMode {
            caption = String(localized: "Click a window   Space for an area   Esc to cancel", bundle: .sketto)
        } else if let b = selection, !b.isEmpty {
            caption = "\(Int((b.width * scale).rounded())) × \(Int((b.height * scale).rounded())) px"
        } else { caption = String(localized: "Select Area", bundle: .sketto) }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let width = ceil((caption as NSString).size(withAttributes: attrs).width) + 22
        let x = max(6, cursor.x + width + 24 < bounds.width ? cursor.x + 16 : cursor.x - width - 16)
        let y = cursor.y + 52 < bounds.height ? cursor.y + 17 : cursor.y - 45
        NSColor.black.withAlphaComponent(0.82).setFill()
        let bg = CGRect(x: x, y: y, width: width, height: 30)
        NSBezierPath(roundedRect: bg, xRadius: 7, yRadius: 7).fill()
        (caption as NSString).draw(at: CGPoint(x: x + 11, y: y + 7), withAttributes: attrs)
    }

    private func updatePoint(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let scale = CGFloat(source.image.width) / source.frame.width
        cursor = CGPoint(x: (p.x * scale).rounded() / scale, y: (p.y * scale).rounded() / scale).clamped(to: bounds)
        needsDisplay = true
    }
    override func mouseMoved(with event: NSEvent) { updatePoint(event) }
    override func mouseEntered(with event: NSEvent) { updatePoint(event) }
    override func mouseExited(with event: NSEvent) { if start == nil { cursor = CGPoint(x: -1000, y: -1000); needsDisplay = true } }
    override func mouseDown(with event: NSEvent) {
        updatePoint(event)
        start = cursor
    }
    override func mouseDragged(with event: NSEvent) { updatePoint(event) }
    override func mouseUp(with event: NSEvent) {
        updatePoint(event)
        defer { start = nil }
        if overlay?.windowMode == true {
            if let candidate { overlay?.finish(.window(candidate)) }
            else { NSSound.beep() }
        } else if let b = selection, !b.isEmpty, b.width >= 1, b.height >= 1 {
            overlay?.finish(.region(CaptureRegion(display: source.id, rect: b)))
        } else if let candidate { overlay?.finish(.window(candidate)) }
    }
    override func rightMouseDown(with event: NSEvent) { overlay?.finish(nil) }
    override func cancelOperation(_ sender: Any?) { overlay?.finish(nil) }
}
