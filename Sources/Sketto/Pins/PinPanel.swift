import AppKit

// A floating image knows nothing about Sketto documents, tools or history.
final class PinPanel: NSPanel {
    enum Action { case edit, copy, save, close }
    /// macOS outlines the window in black, which disappears on a dark screen. A thin white line inside it
    /// stays visible there and blends into light images. It is never part of the copied or saved image.
    static let edgeOpacity: CGFloat = 0.45
    private static let iconColor = NSColor(name: nil) { NSColor(white: $0.isDark ? 0.92 : 0.5, alpha: 1) }
    private static let buttonSize = CGSize(width: 36, height: 34)
    static let controlsSize = CGSize(width: buttonSize.width * 6 + 6, height: buttonSize.height + 8)
    let image: CGImage
    private(set) var placement: PinPlacement
    private let perform: (Action) -> Void
    var onPointerChange: (() -> Void)?
    private let controls = NSPanel(contentRect: PinPanel.controlsSize.rect,
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var hideTask: Task<Void, Never>?
    private var lifting: PinLift?
    private var glow: PinGlow?
    private var dragOffset: CGPoint?
    private var dragging = false
    private var menuOpen = false
    private var zoomButtons = [NSButton]()

    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
    var acceptsPinFocus: Bool { isVisible && isOnActiveSpace && canBecomeKey }

    static func at(_ point: CGPoint) -> PinPanel? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0, let panel = NSApp.window(withWindowNumber: number) as? PinPanel,
              panel.acceptsPinFocus, !panel.dragging, panel.frame.contains(point) else { return nil }
        return panel
    }

    init(image: CGImage, title: String, placement: PinPlacement, perform: @escaping (Action) -> Void) {
        self.image = image
        self.placement = placement
        self.perform = perform
        super.init(contentRect: placement.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.title = title
        for panel in [self, controls] {
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.isExcludedFromWindowsMenu = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.animationBehavior = .none
        }
        let view = PinSurface(frame: placement.frame.size.rect)
        view.panel = self
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel(title)
        contentView = view
        buildControls()
        applyPlacement()
    }

    private func buildControls() {
        let bar = PinSurface(frame: controls.frame.size.rect)
        bar.panel = self
        controls.contentView = bar
        let items: [(String, String, () -> Void)] = [
            ("minus", String(localized: "Zoom Out", bundle: .sketto), { [weak self] in self?.zoom(by: 0.8) }),
            ("plus", String(localized: "Zoom In", bundle: .sketto), { [weak self] in self?.zoom(by: 1.25) }),
            ("doc.on.doc", String(localized: "Copy Image", bundle: .sketto), { [weak self] in self?.perform(.copy) }),
            ("pencil", String(localized: "Edit", bundle: .sketto), { [weak self] in self?.perform(.edit) }),
            ("ellipsis", String(localized: "Pin Options", bundle: .sketto), { [weak self] in self?.showMenu() }),
            ("xmark", String(localized: "Close", bundle: .sketto), { [weak self] in self?.perform(.close) })
        ]
        for (index, item) in items.enumerated() {
            let button = ActionButton("", icon: item.0, help: item.1, action: item.2)
            button.bezelStyle = .accessoryBarAction
            button.showsBorderOnlyWhileMouseInside = true
            if let icon = symbol(item.0, 16, weight: .medium) {
                button.image = icon.withSymbolConfiguration(icon.symbolConfiguration.applying(.init(paletteColors: [Self.iconColor])))
            }
            if item.0 == "minus" || item.0 == "plus" { zoomButtons.append(button) }
            bar.put(button, 3 + Self.buttonSize.width * CGFloat(index), 4, Self.buttonSize.width, Self.buttonSize.height)
        }
    }

    private var availableFrame: CGRect {
        (NSScreen.screens.first { $0.frame.contains(placement.frame.center) } ?? screen ?? NSScreen.main)?.visibleFrame
            ?? placement.frame
    }

    func fitToScreen() {
        placement.constrain(to: availableFrame)
        applyPlacement()
    }

    private func applyPlacement() {
        endLift()
        let behavior: NSWindow.CollectionBehavior = placement.allSpaces
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle] : [.fullScreenAuxiliary, .ignoresCycle]
        if collectionBehavior != behavior {
            collectionBehavior = behavior
            controls.collectionBehavior = behavior
        }
        updateOpacity()
        zoomButtons.forEach { $0.isEnabled = !placement.locked }
        // Resizing a tracking area past the pointer can skip mouseExited.
        let point = NSEvent.mouseLocation, wasInside = frame.contains(point)
        setFrame(placement.frame, display: true)
        if isVisible, wasInside != frame.contains(point) { pointerTargetChanged() }
        if controls.isVisible { positionControls() }
        updateGlow()
    }

    override func orderFrontRegardless() {
        super.orderFrontRegardless()
        updateGlow()
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        updateGlow()
    }

    /// Called when the pin appears or changes, and when the system switches between light and dark.
    fileprivate func updateGlow() {
        guard isVisible, effectiveAppearance.isDark else {
            if let glow { removeChildWindow(glow); glow.close() }
            glow = nil
            return
        }
        if let glow { glow.fit(self); return }
        let glow = PinGlow(around: self)
        self.glow = glow
        addChildWindow(glow, ordered: .below)
    }

    private func positionControls() {
        let screen = availableFrame, size = controls.frame.size
        let x = min(screen.maxX - size.width, max(screen.minX, frame.midX - size.width / 2))
        let below = frame.minY - size.height - 4
        let y = below >= screen.minY ? below : min(screen.maxY - size.height, frame.maxY + 4)
        controls.setFrameOrigin(CGPoint(x: x, y: y))
    }

    // The toolbar is a separate child so the invisible area never blocks clicks.
    fileprivate func entered() {
        hideTask?.cancel()
        onPointerChange?()
        guard !dragging, !ignoresMouseEvents, isVisible, !controls.isVisible else { return }
        positionControls()
        addChildWindow(controls, ordered: .above)
        controls.orderFrontRegardless()
    }

    fileprivate func exited() {
        // Release ⌘W immediately, even while the toolbar stays up briefly.
        onPointerChange?()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self, !self.menuOpen else { return }
            let point = NSEvent.mouseLocation
            if !self.frame.contains(point) && !self.controls.frame.contains(point) { self.hideControls() }
        }
    }

    private func hideControls() {
        hideTask?.cancel()
        if controls.parent === self { removeChildWindow(controls) }
        controls.orderOut(nil)
    }

    /// Shows that a capture has become an image of its own. Pins that return from hiding don't repeat it.
    func lift() {
        endLift()
        guard isVisible else { return }
        let lift = PinLift(image, over: self)
        lifting = lift
        addChildWindow(lift, ordered: .above)
        Task { [weak self, weak lift] in
            try? await Task.sleep(for: .seconds(PinLift.duration))
            if let self, let lift, self.lifting === lift { self.endLift() }
        }
    }

    private func endLift() {
        guard let lift = lifting else { return }
        lifting = nil
        removeChildWindow(lift)
        lift.orderOut(nil)
    }

    func hidePin() {
        endLift()
        dragOffset = nil
        dragging = false
        updateOpacity()
        hideControls()
        orderOut(nil)
        pointerTargetChanged()
    }

    // The window server can still hit the old window for a frame. A pin
    // revealed under a stationary pointer may get no new mouseEntered event.
    private func pointerTargetChanged() {
        guard let onPointerChange else { return }
        onPointerChange()
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            onPointerChange()
        }
    }

    private func updateOpacity() {
        let moving = UserDefaults.standard.object(forKey: "pinDragOpacity") as? Double ?? 0.7
        alphaValue = dragging ? min(placement.opacity, moving) : placement.opacity
        glow?.alphaValue = alphaValue
    }

    func setClickThrough(_ enabled: Bool) {
        guard enabled != ignoresMouseEvents else { return }
        let releaseKeyboard = enabled && isKeyWindow && isVisible
        if enabled { hideControls() }
        if releaseKeyboard { orderOut(nil) }
        ignoresMouseEvents = enabled
        if releaseKeyboard { orderFrontRegardless() }
        pointerTargetChanged()
    }

    func zoom(by factor: CGFloat) {
        placement.zoom(by: factor, in: availableFrame)
        applyPlacement()
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.pick(String(localized: "Copy Image", bundle: .sketto), "c", icon: "doc.on.doc") { [weak self] in self?.perform(.copy) }
        menu.pick(String(localized: "Edit", bundle: .sketto), icon: "pencil") { [weak self] in self?.perform(.edit) }
        menu.pick(String(localized: "Save PNG…", bundle: .sketto), "s", icon: "square.and.arrow.down") { [weak self] in self?.perform(.save) }
        menu.line()
        let canZoom = { [weak self] in self?.placement.locked == false }
        menu.pick(String(localized: "Zoom In", bundle: .sketto), "+", enabled: canZoom) { [weak self] in self?.zoom(by: 1.25) }
        menu.pick(String(localized: "Zoom Out", bundle: .sketto), "-", enabled: canZoom) { [weak self] in self?.zoom(by: 0.8) }
        menu.pick(String(localized: "Reset Pin", bundle: .sketto), "0") { [weak self] in
            guard let self else { return }
            self.placement.reset(in: self.availableFrame)
            self.applyPlacement()
        }
        menu.line()
        menu.pick(String(localized: "Show on All Spaces", bundle: .sketto)) { [weak self] in
            self?.placement.allSpaces.toggle()
            self?.applyPlacement()
        }.state = placement.allSpaces ? .on : .off
        menu.pick(String(localized: "Lock Position", bundle: .sketto)) { [weak self] in
            self?.placement.locked.toggle()
            self?.applyPlacement()
        }.state = placement.locked ? .on : .off
        menu.pick(String(localized: "Click Through (restore in Capture)", bundle: .sketto)) { [weak self] in
            self?.setClickThrough(true)
        }
        menu.line()
        menu.pick(String(localized: "Close", bundle: .sketto), "w") { [weak self] in self?.perform(.close) }
        menuOpen = true
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        menuOpen = false
        exited()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { showMenu(); return }
        if event.clickCount == 2 {
            perform(UserDefaults.standard.bool(forKey: "pinDoubleClickEdits") ? .edit : .close)
            return
        }
        if isVisible { orderFrontRegardless() }
        dragOffset = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOffset, !placement.locked else { return }
        let point = convertPoint(toScreen: event.locationInWindow) - dragOffset
        if !dragging {
            guard (point - frame.origin).length > 2 else { return }
            dragging = true
            endLift()
            onPointerChange?()
            updateOpacity()
            hideControls()
        }
        setFrameOrigin(point)
        placement.frame.origin = frame.origin
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOffset != nil else { return }
        dragOffset = nil
        if dragging {
            dragging = false
            fitToScreen()
        } else {
            makeKey()
        }
        entered()
    }

    override func rightMouseDown(with event: NSEvent) { showMenu() }
    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.003 : 0.05)
        placement.opacity = min(1, max(0.15, placement.opacity + delta))
        updateOpacity()
    }

    override func performClose(_ sender: Any?) { perform(.close) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow, event.modifierFlags.intersection([.command, .option, .control]) == .command
        else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": perform(.copy)
        case "s": perform(.save)
        case "w": perform(.close)
        case "+", "=": zoom(by: 1.25)
        case "-": zoom(by: 0.8)
        case "0":
            placement.reset(in: availableFrame)
            applyPlacement()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { perform(.close) }
        else if event.keyCode == 36 { perform(.edit) }
        else { super.keyDown(with: event) }
    }
}

private final class PinSurface: NSView {
    weak var panel: PinPanel?
    private var tracking: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let panel else { return }
        if window === panel {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.interpolationQuality = .high
            context.draw(panel.image, in: bounds)
            context.setStrokeColor(CGColor(gray: 1, alpha: PinPanel.edgeOpacity))
            context.stroke(bounds.insetBy(dx: 0.5, dy: 0.5), width: 1)
        } else {
            // The usual window color is the same as most dark apps, so the toolbar needs a lighter one to stand out.
            let dark = effectiveAppearance.isDark
            (dark ? NSColor(white: 0.24, alpha: 1) : .windowBackgroundColor).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
            guard dark else { return }
            NSColor(white: 1, alpha: 0.22).setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9.5, yRadius: 9.5).stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if window === panel { panel?.updateGlow() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { panel?.entered() }
    override func mouseExited(with event: NSEvent) { panel?.exited() }
    override func mouseDown(with event: NSEvent) { if window === panel { panel?.mouseDown(with: event) } }
    override func mouseDragged(with event: NSEvent) { if window === panel { panel?.mouseDragged(with: event) } }
    override func mouseUp(with event: NSEvent) { if window === panel { panel?.mouseUp(with: event) } }
    override func rightMouseDown(with event: NSEvent) { panel?.rightMouseDown(with: event) }
    override func magnify(with event: NSEvent) { panel?.magnify(with: event) }
    override func scrollWheel(with event: NSEvent) { panel?.scrollWheel(with: event) }
}
