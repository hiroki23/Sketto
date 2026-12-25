import AppKit

final class Workspace: FlippedView {
    let editor: Editor
    let canvas: CanvasView
    let tools: ToolStrip
    let scroll = NSScrollView()
    let header = HeaderBar()
    let footer = FooterBar()
    let pages = PageBar()
    let welcome = CanvasHint()
    var isNew: Bool

    init(editor: Editor, isNew: Bool) {
        self.editor = editor
        self.isNew = isNew
        canvas = CanvasView(editor: editor)
        tools = ToolStrip(canvas: canvas)
        super.init(frame: CGRect(x: 0, y: 0, width: 968, height: 680))
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = canvas
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        [scroll, tools, header, pages, footer].forEach { addSubview($0) }
        canvas.addSubview(welcome)
        canvas.onZoom = { [weak self] in
            self?.refreshZoom()
            self?.tools.placeFlyout()
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    @objc private func viewportChanged(_ notification: Notification) {
        canvas.updateSelectionButton()
        tools.placeFlyout()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let top: CGFloat = 51, bottom: CGFloat = 45, side: CGFloat = 56
        let bar: CGFloat = pages.isHidden ? 0 : 38
        header.frame = CGRect(x: 0, y: 0, width: w, height: top)
        footer.frame = CGRect(x: 0, y: h - bottom, width: w, height: bottom)
        tools.frame = CGRect(x: 0, y: top, width: side, height: h - top - bottom)
        pages.frame = CGRect(x: side, y: top, width: w - side, height: bar)
        let frame = CGRect(x: side, y: top + bar, width: w - side, height: h - top - bottom - bar)
        if scroll.frame != frame { scroll.frame = frame }
        canvas.adjustSize()
        tools.placeFlyout()
        refreshZoom()
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.labelColor.withAlphaComponent(0.075).setFill()
        bounds.fill()
    }
    func refreshZoom() {
        let z = canvas.zoom * 100
        footer.zoom.title = (z < 10 ? String(format: "%.1f", z) : "\(Int(z.rounded()))") + "%"
        let b = canvas.imageRect
        welcome.frame = CGRect(x: b.midX - 190, y: b.midY - 80, width: 380, height: 160)
    }
    func refresh() {
        let doc = editor.document
        let hidePages = doc.pages.count <= 1
        if hidePages != pages.isHidden {
            pages.isHidden = hidePages
            needsLayout = true
        }
        if !hidePages { pages.refresh(doc) }
        header.setCrop(editor.crop)
        footer.undo.isEnabled = editor.timeline.undoName != nil
        footer.redo.isEnabled = editor.timeline.redoName != nil
        footer.dimension.stringValue = doc.page.size.label + " px"
        footer.dimension.toolTip = editor.tool.hint
        footer.hint.stringValue = editor.tool == .stamp && editor.style.stamp == .step
            ? String(localized: "Next step \(editor.nextStep)   Drag for a leader", bundle: .sketto) : editor.tool.hint
        welcome.isHidden = !isNew || editor.timeline.dirty || editor.crop != nil ||
            canvas.inline != nil || canvas.gesture != nil || !editor.marks.isEmpty
        canvas.refresh()
        tools.refresh()
        refreshZoom()
    }
}

final class CanvasHint: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let shade = NSColor(srgbRed: 0.47, green: 0.50, blue: 0.55, alpha: 1)
        func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
            let width = (s as NSString).size(withAttributes: attrs).width
            (s as NSString).draw(at: CGPoint(x: (bounds.width - width) / 2, y: y), withAttributes: attrs)
        }
        let icon = NSImage(size: CGSize(width: 76, height: 76), flipped: false) { box in
            let tile = NSBezierPath(roundedRect: box.insetBy(dx: 6, dy: 6), xRadius: 18, yRadius: 18)
            NSColor(srgbRed: 1, green: 0.93, blue: 0.952, alpha: 1).setFill()
            tile.fill()
            if let glyph = symbol("photo.badge.plus", 30, weight: .medium) {
                let rect = CGRect(x: (box.width - glyph.size.width) / 2, y: (box.height - glyph.size.height) / 2,
                                  width: glyph.size.width, height: glyph.size.height)
                NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                glyph.draw(in: rect)
                Ink.palette[0].color.setFill()
                rect.fill(using: .sourceAtop)
                NSGraphicsContext.current?.cgContext.endTransparencyLayer()
            }
            return true
        }
        icon.draw(in: CGRect(x: bounds.midX - 38, y: 5, width: 76, height: 76), from: .zero,
                  operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        text(String(localized: "Drop an image or PDF", bundle: .sketto), 91, 18, .semibold, NSColor(white: 0.25, alpha: 1))
        text(String(localized: "Paste with ⌘V or start drawing here", bundle: .sketto), 123, 13, .regular, shade)
    }
}

class BarView: FlippedView {
    var bottom = true
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: bottom ? bounds.height - 1 : 0, width: bounds.width, height: 1).fill()
    }
}

final class HeaderBar: BarView {
    let open = GlyphButton("folder", help: String(localized: "Open Image or PDF  ⌘O", bundle: .sketto))
    let paste = GlyphButton("doc.on.clipboard", help: String(localized: "Edit from Clipboard  ⌘V", bundle: .sketto))
    let recent = GlyphButton("clock.arrow.circlepath", help: String(localized: "Open Recent", bundle: .sketto))
    let snap = CaptureButton(dropdown: false)
    let modes = CaptureButton(dropdown: true)
    let pin = GlyphButton("pin", help: String(localized: "Pin Image  ⌥⌘P", bundle: .sketto))
    let copy = GlyphButton("doc.on.doc", help: String(localized: "Copy Image  ⇧⌘C", bundle: .sketto))
    let save = GlyphButton("square.and.arrow.down", help: String(localized: "Export  ⌘E", bundle: .sketto))
    let share = GlyphButton("square.and.arrow.up", help: String(localized: "Share", bundle: .sketto))
    let cropCancel = ActionButton(String(localized: "Cancel", bundle: .sketto))
    let cropApply = ActionButton(String(localized: "Apply", bundle: .sketto))
    let resize = ActionButton(String(localized: "Resize…", bundle: .sketto), icon: "arrow.up.left.and.arrow.down.right")
    let cropSize = label("", size: 13, weight: .medium, alignment: .center)
    let update = SetupButton(.notice)
    private var cropping = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        cropApply.bezelColor = NSColor.controlAccentColor
        [open, paste, recent, snap, modes, pin, copy, save, share, cropCancel, cropApply, resize, cropSize, update].forEach { addSubview($0) }
        setCrop(nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setCrop(_ crop: CGRect?) {
        cropping = crop != nil
        [open, paste, recent, snap, modes, pin, copy, save, share].forEach { $0.isHidden = cropping }
        [cropCancel, cropApply, resize, cropSize].forEach { $0.isHidden = !cropping }
        update.isHidden = cropping || update.toolTip == nil
        if let crop { cropSize.stringValue = crop.size.label + " px" }
    }
    func setUpdate(_ version: String?) {
        update.toolTip = version.map { String(localized: "Sketto \($0) is available", bundle: .sketto) }
        update.setAccessibilityLabel(update.toolTip ?? "")
        update.isHidden = cropping || version == nil
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let w = bounds.width
        for (i, button) in [open, paste, recent].enumerated() {
            button.frame = CGRect(x: 12 + CGFloat(i) * 39, y: 6, width: 37, height: 37)
        }
        for (i, button) in [share, save, copy, pin].enumerated() {
            button.frame = CGRect(x: w - 49 - CGFloat(i) * 39, y: 6, width: 37, height: 37)
        }
        snap.frame = CGRect(x: floor(w / 2) - 91, y: 8, width: 148, height: 33)
        modes.frame = CGRect(x: floor(w / 2) + 57, y: 8, width: 34, height: 33)
        // Between Open Recent and Capture. In a narrow window only the arrow remains.
        let room = floor(w / 2) - 91 - 137 - 12
        update.title = "↑ " + String(localized: "New version available", bundle: .sketto)
        if update.fittingWidth > room { update.title = "↑" }
        update.frame = CGRect(x: 137, y: 11, width: max(28, update.fittingWidth), height: 27)
        cropSize.frame = CGRect(x: w / 2 - 92, y: 15, width: 184, height: 22)
        resize.frame = CGRect(x: 12, y: 8, width: 146, height: 34)
        cropCancel.frame = CGRect(x: w - 200, y: 8, width: 109, height: 34)
        cropApply.frame = CGRect(x: w - 90, y: 8, width: 78, height: 34)
    }
}

final class FooterBar: BarView {
    let zoom = ActionButton("100%", icon: "magnifyingglass", help: String(localized: "Change zoom", bundle: .sketto))
    let dimension = label("", size: 11.5, color: .secondaryLabelColor)
    let undo = GlyphButton("arrow.uturn.backward", help: String(localized: "Undo  ⌘Z", bundle: .sketto), size: 15)
    let redo = GlyphButton("arrow.uturn.forward", help: String(localized: "Redo  ⇧⌘Z", bundle: .sketto), size: 15)
    let hint = label("", size: 11, color: .secondaryLabelColor, alignment: .right)
    let drag = DragTab(frame: .zero)
    let format = NSPopUpButton(frame: .zero)
    let formats = Format.forSharing
    let notice = label("", size: 12, weight: .medium, color: .systemGreen, alignment: .right)
    private var clear: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        bottom = false
        zoom.bezelStyle = .accessoryBarAction
        zoom.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        format.addItems(withTitles: formats.map(\.title))
        format.toolTip = String(localized: "File format for dragging", bundle: .sketto)
        format.controlSize = .small
        format.setAccessibilityLabel(String(localized: "Export format", bundle: .sketto))
        notice.isHidden = true
        [zoom, dimension, drag, format, undo, redo, hint, notice].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let w = bounds.width, center = floor(w / 2)
        zoom.frame = CGRect(x: 8, y: 8, width: 84, height: 29)
        dimension.frame = CGRect(x: 95, y: 15, width: max(0, center - 213), height: 18)
        drag.frame = CGRect(x: center - 109, y: 6, width: 132, height: 33)
        format.frame = CGRect(x: center + 28, y: 9, width: 133, height: 26)
        undo.frame = CGRect(x: w - 80, y: 6, width: 33, height: 33)
        redo.frame = CGRect(x: w - 43, y: 6, width: 33, height: 33)
        hint.frame = CGRect(x: center + 168, y: 14, width: max(0, center - 258), height: 18)
        notice.frame = hint.frame
        hint.isHidden = !notice.isHidden || hint.frame.width < 175
    }
    func flash(_ text: String) {
        clear?.cancel()
        notice.stringValue = text
        notice.isHidden = false
        hint.isHidden = true
        let pending = DispatchWorkItem { [weak self] in
            self?.notice.isHidden = true
            self?.needsLayout = true
        }
        clear = pending
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: pending)
    }
}

final class PageBar: BarView {
    let previous = GlyphButton("chevron.left", help: String(localized: "Previous Page", bundle: .sketto), size: 13)
    let next = GlyphButton("chevron.right", help: String(localized: "Next Page", bundle: .sketto), size: 13)
    let counter = ActionButton("", help: String(localized: "Choose a page", bundle: .sketto))
    let filter = NSButton(checkboxWithTitle: String(localized: "Annotated pages only", bundle: .sketto), target: nil, action: nil)
    let delete = GlyphButton("trash", help: String(localized: "Delete this page", bundle: .sketto), size: 13)
    override init(frame: NSRect) {
        super.init(frame: frame)
        filter.controlSize = .small
        [previous, next, counter, filter, delete].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let mid = floor(bounds.midX)
        previous.frame = CGRect(x: mid - 103, y: 3, width: 31, height: 30)
        next.frame = CGRect(x: mid + 72, y: 3, width: 31, height: 30)
        counter.frame = CGRect(x: mid - 70, y: 3, width: 140, height: 30)
        filter.frame = CGRect(x: 12, y: 6, width: 165, height: 24)
        delete.frame = CGRect(x: bounds.width - 44, y: 3, width: 31, height: 30)
    }
    func indices(_ doc: Document) -> [Int] {
        doc.pages.indices.filter { filter.state != .on || !doc.pages[$0].marks.isEmpty }
    }
    func refresh(_ doc: Document) {
        counter.title = "\(doc.current + 1) / \(doc.pages.count)"
        if !doc.pages.contains(where: { !$0.marks.isEmpty }) { filter.state = .off; filter.isEnabled = false }
        else { filter.isEnabled = true }
        let list = indices(doc)
        previous.isEnabled = list.contains { $0 < doc.current }
        next.isEnabled = list.contains { $0 > doc.current }
    }
}
