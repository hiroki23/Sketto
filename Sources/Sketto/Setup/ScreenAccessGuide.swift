import AppKit

/// A panel beside System Settings that explains the one switch Sketto needs.
/// The app icon can be dragged straight into the list of allowed apps.
@MainActor
final class ScreenAccessGuide: NSObject, NSWindowDelegate {
    static let size = CGSize(width: 288, height: 392)
    private static let settingsID = "com.apple.systempreferences"
    private var panel: NSPanel?
    private var timer: Timer?
    private var followed: CGRect?
    private weak var art: MarkView?
    private var settingsOnLeft = true
    private let isAllowed: () -> Bool
    var onAllowed: (() -> Void)?
    var onRestart: (() -> Void)?
    var onCancel: (() -> Void)?
    var openSettings = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
    var isOpen: Bool { panel != nil }

    init(isAllowed: @escaping () -> Bool) { self.isAllowed = isAllowed }

    /// `retrying` means permission is still missing after a restart, so an old entry may be in the way.
    func show(retrying: Bool) {
        close()
        let panel = NSPanel(contentRect: Self.size.rect, styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = String(localized: "Screen Recording", bundle: .sketto)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = content(retrying: retrying)
        self.panel = panel
        followed = nil
        openSettings()
        follow()
        panel.orderFrontRegardless()
        art?.animate()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
    }
    func cancel() {
        close()
        onCancel?()
    }
    func windowWillClose(_ notification: Notification) { cancel() }

    /// Since macOS 27.3, the list takes no dropped apps. The window behind its + button still does.
    static var listTakesDrops: Bool {
        !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }
    /// `name` is what the list shows, so nobody removes another copy's entry.
    static func instructions(retrying: Bool, listTakesDrops: Bool, name: String) -> (steps: [String], hint: String) {
        let remove = String(localized: "If \(name) is already listed, select it and click −.", bundle: .sketto)
        let turnOn = String(localized: "Turn on the switch and reopen Sketto.", bundle: .sketto)
        let check = String(localized: "Make sure \(name)’s switch is on.", bundle: .sketto)
        let reopen = String(localized: "If macOS asks, reopen Sketto.\nYou’ll continue here.", bundle: .sketto)
        let old = String(localized: "An older entry can keep the new one from working.", bundle: .sketto)
        guard listTakesDrops else {
            let drop = String(localized: "Drag this icon into the window that opens and click Add.", bundle: .sketto)
            return retrying ? ([remove, String(localized: "Click +, drag this icon into the window, and click Add.", bundle: .sketto), turnOn], old)
                : ([String(localized: "Click + under the upper list and confirm it’s you.", bundle: .sketto), drop, check], reopen)
        }
        return retrying ? ([remove, String(localized: "Drag this icon into the list again.", bundle: .sketto), turnOn], old)
            : ([String(localized: "Drag this icon into the list.", bundle: .sketto), check, reopen],
               String(localized: "Can’t drag? Click + and choose Sketto.", bundle: .sketto))
    }

    private func content(retrying: Bool) -> NSView {
        let root = CanvasBackdrop(frame: Self.size.rect)
        let name = Bundle.main.bundleURL.resolvingSymlinksInPath().deletingPathExtension().lastPathComponent
        let (steps, hint) = Self.instructions(retrying: retrying, listTakesDrops: Self.listTakesDrops, name: name)
        root.put(AppIconSource(bundle: Bundle.main.bundleURL), 82, 20, 190, 116)
        for (i, step) in steps.enumerated() {
            root.put(wrapped(step, 13), 58, 156 + CGFloat(i) * 50, 214, 38)
        }
        root.put(wrapped(hint, 11.5, .secondaryLabelColor), 18, 306, 254, 30)
        let restart = SetupButton(.soft) { [weak self] in self?.onRestart?() }
        restart.title = String(localized: "Quit and Reopen Sketto", bundle: .sketto)
        restart.setAccessibilityLabel(restart.title)
        root.put(restart, 18, 342, 252, 34)
        let art = root.put(MarkView(), 0, 0, Self.size.width, Self.size.height)
        self.art = art
        drawArt()
        return root
    }

    /// The arrow points at System Settings, whichever side it is on.
    private func drawArt() {
        let left = settingsOnLeft
        art?.marks = { t in
            let grow = min(1.06, max(0.1, t))
            let start = CGPoint(x: left ? 80 : 14, y: 78), end = CGPoint(x: left ? 14 : 80, y: 78)
            return [SetupArt.arrow(from: start, to: start + (end - start) * grow, width: 6)]
                + (0..<3).map { SetupArt.stamp($0 + 1, done: false, at: CGPoint(x: 34, y: 166 + CGFloat($0) * 50), diameter: 28) }
        }
    }

    private func wrapped(_ text: String, _ size: CGFloat, _ color: NSColor = .labelColor) -> NSTextField {
        let field = label(text, size: size, color: color)
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        return field
    }

    private func tick() {
        if isAllowed() {
            close()
            onAllowed?()
        } else { follow() }
    }

    // Window bounds are available without any permission. If they are missing, the
    // panel simply stays where it is and still works as separate instructions.
    private func follow() {
        guard let panel else { return }
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).map(\.processIdentifier))
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        // Steps for a window that is gone would only confuse, so return to setup.
        if followed != nil, pids.isEmpty { return cancel() }
        guard let found = Self.settingsFrame(in: rows, owners: pids) else {
            if followed == nil, let screen = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(CGPoint(x: screen.maxX - panel.frame.width - 24, y: screen.midY - panel.frame.height / 2))
            }
            return
        }
        guard found != followed else { return }
        followed = found
        let settings = CGRect(x: found.minX, y: top - found.maxY, width: found.width, height: found.height)
        let screen = NSScreen.screens.max { a, b in
            let x = a.frame.intersection(settings), y = b.frame.intersection(settings)
            return x.width * x.height < y.width * y.height
        }
        panel.setFrameOrigin(Self.origin(for: panel.frame.size, beside: settings, in: screen?.visibleFrame ?? settings))
        let onLeft = settings.midX < panel.frame.midX
        if onLeft != settingsOnLeft {
            settingsOnLeft = onLeft
            drawArt()
        }
    }

    nonisolated static func settingsFrame(in rows: [[String: Any]], owners: Set<pid_t>) -> CGRect? {
        rows.lazy.compactMap { row -> CGRect? in
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, owners.contains(pid),
                  row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 300, rect.height > 200 else { return nil }
            return rect
        }.first
    }

    /// Prefer the right side, then the left. On a small screen, overlap the far edge rather than leave the screen.
    nonisolated static func origin(for size: CGSize, beside settings: CGRect, in screen: CGRect, gap: CGFloat = 12) -> CGPoint {
        var x = settings.maxX + gap
        if x + size.width > screen.maxX {
            let left = settings.minX - gap - size.width
            x = left >= screen.minX ? left : screen.maxX - size.width
        }
        let y = min(max(settings.maxY - 90 - size.height, screen.minY), screen.maxY - size.height)
        return CGPoint(x: x, y: y)
    }
}

private final class AppIconSource: NSView, NSDraggingSource {
    private let bundle: URL
    private let icon: NSImage

    init(bundle: URL) {
        self.bundle = bundle.resolvingSymlinksInPath()
        icon = NSWorkspace.shared.icon(forFile: self.bundle.path)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Sketto icon. Drag it into System Settings.", bundle: .sketto))
    }
    required init?(coder: NSCoder) { fatalError() }

    private var iconRect: CGRect { CGRect(x: bounds.midX - 34, y: bounds.midY - 24, width: 68, height: 68) }
    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        NSColor.textBackgroundColor.withAlphaComponent(0.7).setFill()
        box.fill()
        SetupArt.pink.color.withAlphaComponent(0.75).setStroke()
        box.lineWidth = 1.5
        box.setLineDash([5, 4], count: 2, phase: 0)
        box.stroke()
        icon.draw(in: iconRect)
        let name = (bundle.lastPathComponent as NSString).deletingPathExtension as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
        name.draw(at: CGPoint(x: bounds.midX - name.size(withAttributes: attributes).width / 2, y: 7), withAttributes: attributes)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    // Without this, dragging inside the panel would move the panel itself.
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: bundle as NSURL)
        item.setDraggingFrame(iconRect, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}
