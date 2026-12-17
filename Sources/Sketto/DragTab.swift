import AppKit

@MainActor
enum Delivery {
    private static var staged = [URL: URL]()

    static func removeStagedFiles() {
        for folder in Array(staged.keys) { release(folder) }
    }
    private static func release(_ folder: URL) {
        guard let file = staged.removeValue(forKey: folder) else { return }
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: folder)
    }
    static func file(document: Document, title: String, format: Format, quality: Double) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sketto-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(Files.filename(title, format: format))
        let data = try Files.export(document, format: format, quality: quality)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        staged[folder] = url
        do { try data.write(to: url, options: .atomic) }
        catch { release(folder); throw error }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { release(folder) }
        return url
    }
}

final class DragTab: NSView, NSDraggingSource {
    var file: (() -> URL?)?
    var onClick: (() -> Void)?
    var format: Format = .png { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    private var hovered = false
    private var dragStart: NSEvent?

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = String(localized: "Drag to Finder or another app. Click to export.", bundle: .sketto)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "Drag or export image", bundle: .sketto))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let tab = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
        let color: NSColor = hovered ? .controlAccentColor : .secondaryLabelColor
        color.withAlphaComponent(hovered ? 0.15 : 0.09).setFill()
        tab.fill()
        color.withAlphaComponent(0.35).setStroke()
        tab.lineWidth = 1
        tab.stroke()
        let ink = hovered ? NSColor.controlAccentColor : NSColor.labelColor
        let label = String(localized: "Drag", bundle: .sketto) as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: ink]
        let size = label.size(withAttributes: attrs)
        let x = floor(bounds.midX - size.width / 2 + 15)
        label.draw(at: CGPoint(x: x, y: floor(bounds.midY - size.height / 2)), withAttributes: attrs)
        let stamp = format.fileExtension.uppercased() as NSString
        let badge = CGRect(x: x - 34, y: bounds.midY - 7, width: 29, height: 15)
        Ink.palette[0].color.setFill()
        NSBezierPath(roundedRect: badge, xRadius: 3.5, yRadius: 3.5).fill()
        let badgeAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5, weight: .heavy), .foregroundColor: NSColor.white]
        let badgeSize = stamp.size(withAttributes: badgeAttrs)
        stamp.draw(at: CGPoint(x: badge.midX - badgeSize.width / 2, y: badge.midY - badgeSize.height / 2),
                   withAttributes: badgeAttrs)
        color.setFill()
        for side: CGFloat in [-1, 1] {
            for i in 0..<3 {
                for j in 0..<2 {
                    let p = CGPoint(x: bounds.midX + side * (bounds.width / 2 - CGFloat(10 + 4 * j)),
                                    y: bounds.midY + CGFloat(i - 1) * 4)
                    NSBezierPath(ovalIn: CGRect(origin: p, size: .zero).outset(0.9)).fill()
                }
            }
        }
    }
    override func mouseDown(with event: NSEvent) { dragStart = event }
    override func mouseUp(with event: NSEvent) {
        if dragStart != nil { onClick?() }
        dragStart = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, (event.locationInWindow - start.locationInWindow).length > 3 else { return }
        dragStart = nil
        guard let url = file?() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(origin: p, size: .zero).outset(26), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
