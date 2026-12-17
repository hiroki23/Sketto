import AppKit

@MainActor
final class CanvasView: NSView {
    enum Gesture {
        case draw(Mark), move(Set<UUID>), handle(Int, Mark)
        case marquee(Set<UUID>), crop(CGRect, Int), expand(Int), pan(CGPoint)
    }
    enum Zoom { case fit, width, manual(CGFloat) }
    let editor: Editor
    let selectionButton = SelectionButton()
    var gesture: Gesture? { didSet { updateSelectionButton() } }
    var initial: Document?
    var origin = CGPoint.zero
    var draft: Mark?
    var marquee: CGRect?
    var expansion: CGRect?
    var holdingSpace = false { didSet { updateSelectionButton() } }
    var zoomMode = Zoom.fit
    private(set) var zoom: CGFloat = 1
    private(set) var imageRect: CGRect = .zero
    var onDrop: ((NSPasteboard) -> Void)?
    var onZoom: (() -> Void)?
    var onContext: ((Mark, CGPoint?) -> Void)?
    var dismissPalette: ((_ force: Bool) -> Bool)?
    var inline: InlineTextView?
    var editingMark: Mark?
    private var cache: (paper: Paper, marks: [Mark], image: CGImage)?
    private var dropping = false { didSet { updateSelectionButton() } }

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
        selectionButton.perform = { [weak self] in
            guard let self, !selectionButton.isHidden, let mark = editor.single else { return }
            if dismissPalette?(true) == true { return }
            onContext?(mark, nil)
        }
        addSubview(selectionButton)
        registerForDraggedTypes(Clipboard.types)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Editing canvas", bundle: .sketto))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func pixel(_ p: CGPoint) -> CGPoint { (p - imageRect.origin) * (1 / zoom) }
    func point(_ p: CGPoint) -> CGPoint { p * zoom + imageRect.origin }
    func rect(_ b: CGRect) -> CGRect {
        CGRect(origin: point(b.origin), size: CGSize(width: b.width * zoom, height: b.height * zoom))
    }

    func adjustSize(_ mode: Zoom? = nil, anchor: CGPoint? = nil) {
        guard let scroll = enclosingScrollView else { return }
        let viewport = scroll.contentView.bounds
        guard viewport.width > 1, viewport.height > 1 else { return }
        let a = anchor ?? viewport.center
        let position = pixel(a)
        let offset = a - viewport.origin
        if let mode { zoomMode = mode }
        let size = editor.page.size
        let margin: CGFloat = 25
        let available = viewport.insetBy(dx: margin, dy: margin).size
        switch zoomMode {
        case .fit: zoom = min(1, available.width / size.width, available.height / size.height)
        case .width: zoom = available.width / size.width
        case .manual(let requested): zoom = requested
        }
        zoom = min(16, max(0.005, zoom))
        let shown = CGSize(width: size.width * zoom, height: size.height * zoom)
        let next = CGSize(width: max(viewport.width, ceil(shown.width) + 2 * margin),
                          height: max(viewport.height, ceil(shown.height) + 2 * margin))
        let box = CGRect(x: floor((next.width - shown.width) / 2), y: floor((next.height - shown.height) / 2),
                         width: shown.width, height: shown.height)
        let changed = box != imageRect || next != frame.size
        imageRect = box
        if next != frame.size { setFrameSize(next) }
        if changed {
            let requested = anchor == nil && mode != nil ? next.rect.center - viewport.size.rect.center : point(position) - offset
            scrollTo(requested)
            placeInline()
            updateSelectionButton()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            onZoom?()
        }
    }

    func scrollTo(_ p: CGPoint) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let target = clip.constrainBoundsRect(CGRect(origin: p, size: clip.bounds.size))
        clip.scroll(to: target.origin)
        scroll.reflectScrolledClipView(clip)
    }

    func zoomBy(_ factor: CGFloat, around anchor: CGPoint? = nil) {
        adjustSize(.manual(min(16, max(0.01, zoom * factor))), anchor: anchor ?? visibleRect.center)
    }
    override func magnify(with event: NSEvent) {
        zoomBy(1 + event.magnification, around: convert(event.locationInWindow, from: nil))
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoomBy(pow(1.01, event.scrollingDeltaY), around: convert(event.locationInWindow, from: nil))
        } else { super.scrollWheel(with: event) }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor: NSCursor
        switch editor.tool {
        case .text: cursor = .iBeam
        case .select: cursor = .arrow
        default: cursor = .crosshair
        }
        addCursorRect(imageRect, cursor: holdingSpace ? .openHand : cursor)
        for (i, pt) in imageRect.handles.enumerated() where i >= 4 && editor.crop == nil {
            let arrow = pt + (pt - imageRect.center).unit * 10
            addCursorRect(CGRect(origin: arrow, size: .zero).outset(8), cursor: i % 2 == 0 ? .resizeUpDown : .resizeLeftRight)
        }
        if let mark = editor.single {
            for pt in mark.handles(at: zoom) {
                addCursorRect(CGRect(origin: point(pt), size: .zero).outset(6), cursor: .openHand)
            }
        }
    }

    func updateSelectionButton() {
        guard gesture == nil, !holdingSpace, !dropping, inline == nil,
              editor.crop == nil, let mark = editor.single else {
            selectionButton.isHidden = true
            return
        }
        selectionButton.place(by: rect(mark.outerBounds), handles: mark.handles(at: zoom).map(point), in: visibleRect)
    }

    func refresh() {
        adjustSize()
        updateSelectionButton()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = NSGraphicsContext.current?.cgContext, imageRect.width > 0 else { return }
        let page = editor.page
        g.withState {
            g.setShadow(offset: CGSize(width: 0, height: -1), blur: 7, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            g.setFillColor(NSColor.white.cgColor)
            g.fill(imageRect)
        }
        do {
            let base = try page.paper.raster()
            g.saveGState()
            defer { g.restoreGState() }
            g.clip(to: imageRect)
            g.translateBy(x: imageRect.minX, y: imageRect.minY)
            g.scaleBy(x: zoom, y: zoom)
            g.interpolationQuality = zoom > 1.5 ? .none : .high
            let visible = editingMark == nil ? page.marks : page.marks.filter { $0.id != editingMark?.id }
            var paint = visible
            if let draft { paint.append(draft) }
            if let last = paint.lastIndex(where: { $0.tool == .mosaic }) {
                let prior = Array(paint.prefix(last))
                let underlay: CGImage
                if let cache, cache.paper === page.paper && prior == cache.marks {
                    underlay = cache.image
                } else {
                    underlay = try Drawing.render(base, prior)
                    cache = (page.paper, prior, underlay)
                }
                g.paint(underlay, in: page.size.rect)
                try Drawing.mosaic(paint[last], over: underlay, in: g)
                for mark in paint.dropFirst(last + 1) { Drawing.draw(mark, in: g) }
            } else {
                cache = nil
                g.paint(base, in: page.size.rect)
                for mark in paint { Drawing.draw(mark, in: g) }
            }
        } catch {
            let message = error.localizedDescription as NSString
            message.draw(in: imageRect.insetBy(dx: 12, dy: 12), withAttributes: [.foregroundColor: NSColor.systemRed])
        }
        if let crop = editor.crop {
            drawCrop(rect(crop), in: g)
        } else if let expansion {
            drawMarquee(rect(expansion), in: g)
        } else if inline == nil && draft == nil {
            for mark in editor.selected { drawSelection(mark, in: g) }
            if editor.selection.isEmpty && marquee == nil { drawExpanders(in: g) }
        }
        if let marquee { drawMarquee(rect(marquee), in: g) }
        if dropping {
            g.setStrokeColor(NSColor.controlAccentColor.cgColor)
            g.stroke(visibleRect.insetBy(dx: 2, dy: 2), width: 4)
        }
    }

    private func handle(_ center: CGPoint, in g: CGContext) {
        let dot = CGRect(origin: center, size: .zero).outset(4.5)
        g.setFillColor(NSColor.white.cgColor)
        g.fillEllipse(in: dot)
        g.setLineWidth(1.8)
        g.setStrokeColor(NSColor.systemBlue.cgColor)
        g.strokeEllipse(in: dot)
    }

    private func drawSelection(_ m: Mark, in g: CGContext) {
        let handles = m.handles(at: zoom).map(point)
        g.withState {
            g.setStrokeColor(NSColor.systemBlue.cgColor)
            g.setLineWidth(1)
            if !m.tool.hasEnds && m.tool != .stamp {
                let corners = Array(handles.prefix(4))
                g.addLines(between: corners)
                g.closePath()
                if handles.count == 9 { g.move(to: handles[4]); g.addLine(to: handles[8]) }
                g.strokePath()
            }
            for p in handles { handle(p, in: g) }
        }
    }

    private func drawMarquee(_ box: CGRect, in g: CGContext) {
        g.withState {
            g.setFillColor(NSColor.systemBlue.withAlphaComponent(0.12).cgColor)
            g.fill(box)
            g.setStrokeColor(NSColor.systemBlue.cgColor)
            g.setLineDash(phase: 0, lengths: [4, 3])
            g.stroke(box, width: 1)
        }
    }

    private func drawCrop(_ b: CGRect, in g: CGContext) {
        g.withState {
            g.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            g.addRect(imageRect)
            g.addRect(b)
            g.fillPath(using: .evenOdd)
            g.setStrokeColor(NSColor.white.cgColor)
            g.stroke(b, width: 1.5)
            g.setAlpha(0.55)
            for f in [CGFloat(1) / 3, CGFloat(2) / 3] {
                g.move(to: CGPoint(x: b.minX + b.width * f, y: b.minY))
                g.addLine(to: CGPoint(x: b.minX + b.width * f, y: b.maxY))
                g.move(to: CGPoint(x: b.minX, y: b.minY + b.height * f))
                g.addLine(to: CGPoint(x: b.maxX, y: b.minY + b.height * f))
            }
            g.strokePath()
            g.setAlpha(1)
            for pt in b.handles { handle(pt, in: g) }
        }
    }

    private func drawExpanders(in g: CGContext) {
        guard imageRect.width > 40 && imageRect.height > 40 else { return }
        g.withState {
            g.setFillColor(NSColor.secondaryLabelColor.withAlphaComponent(0.48).cgColor)
            for (i, pt) in imageRect.handles.enumerated() where i >= 4 {
                let direction = (pt - imageRect.center).unit
                let center = pt + direction * 10
                g.move(to: center + direction * 3)
                g.addLine(to: center - direction * 2 + direction.normal * 4.5)
                g.addLine(to: center - direction * 2 - direction.normal * 4.5)
                g.closePath()
                g.fillPath()
            }
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource is DragTab { return [] }
        dropping = true
        needsDisplay = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropping = false; needsDisplay = true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropping = false
        needsDisplay = true
        onDrop?(sender.draggingPasteboard)
        return true
    }
}
