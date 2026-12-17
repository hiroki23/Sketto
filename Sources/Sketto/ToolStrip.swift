import AppKit

final class ToolStrip: FlippedView {
    let canvas: CanvasView
    var editor: Editor { canvas.editor }
    private let tools: [Tool] = [.arrow, .text, .rectangle, .pen, .stamp, .mosaic, .crop, .select]
    private var buttons = [Tool: GlyphButton]()
    let color = GlyphButton("", help: String(localized: "Color", bundle: .sketto), size: 23)
    let size = GlyphButton("", help: String(localized: "Tool Size", bundle: .sketto))
    private var flyout: ToolPalette?
    private weak var originButton: GlyphButton?
    private var contextPoint: CGPoint?
    private var separatorY: CGFloat = 0

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        for t in tools {
            let button = GlyphButton(t.symbol, help: t.title, size: 19)
            button.marker = t.sizes != nil
            button.perform = { [weak self] in self?.choose(t) }
            buttons[t] = button
        }
        color.marker = true
        size.marker = true
        color.perform = { [weak self] in self?.showPalette() }
        size.perform = { [weak self] in self?.showSizes() }
        for button in tools.compactMap({ buttons[$0] }) + [color, size] {
            button.accent = Ink.palette[0].color
            button.right = button.perform
            addSubview(button)
        }
        canvas.dismissPalette = { [weak self] force in
            guard let self, let flyout = self.flyout, force || !flyout.pinned else { return false }
            self.hide()
            // Clicking outside a context menu should not leave a dot or a stamp.
            if case .mark = flyout.scope { return true }
            return false
        }
        canvas.onContext = { [weak self] mark, point in
            guard let self else { return }
            self.contextPoint = point
            self.show(.mark(mark.id))
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let spacing = floor(min(47, (bounds.height - 28) / CGFloat(tools.count + 2)))
        let side = bounds.width - 10
        for (i, tool) in tools.enumerated() {
            buttons[tool]?.frame = CGRect(x: 5, y: 7 + CGFloat(i) * spacing, width: side, height: spacing - 2)
        }
        let y = bounds.height - 7 - spacing * 2
        separatorY = y - 7
        color.frame = CGRect(x: 5, y: y, width: side, height: spacing - 2)
        size.frame = CGRect(x: 5, y: y + spacing, width: side, height: spacing - 2)
        placeFlyout()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
        CGRect(x: 12, y: separatorY, width: bounds.width - 24, height: 1).fill()
    }

    private func actual(_ t: Tool) -> Tool {
        switch t {
        case .arrow: return editor.direction
        case .rectangle: return editor.shape
        case .pen: return editor.sketch
        case .mosaic: return editor.mask
        default: return t
        }
    }

    func refresh() {
        let style = editor.style
        for (group, button) in buttons {
            let t = actual(group)
            button.glyph = t == .stamp ? style.stamp.symbol : t.symbol
            button.useArrow = t == .arrow
            button.doubleHeaded = style.doubleHeaded == true
            button.tint = t == .stamp ? style.stampColor.color : nil
            button.active = editor.tool.group == group
            let help = "\(t.title)  ⌥⌘\(t.key.uppercased())"
            button.toolTip = help
            button.setAccessibilityLabel(help)
        }
        color.swatch = style.ink
        size.showSize(editor.sizeLevel, for: editor.tool, style: style)
        size.isEnabled = editor.canSetSize
        size.marker = size.isEnabled
        size.toolTip = editor.tool.sizeTitle
        size.setAccessibilityLabel(editor.tool.sizeTitle)
        size.setAccessibilityValue(ToolSizes.labels[editor.sizeLevel])
        flyout?.refresh()
        needsDisplay = true
    }

    func choose(_ group: Tool) {
        guard let button = buttons[group] else { return }
        canvas.endTyping()
        canvas.window?.makeFirstResponder(canvas)
        if flyout?.scope == .variants(group) { hide(); return }
        hide()
        editor.select(actual(group))
        if button.marker { show(.variants(group), from: button) }
    }

    func showPalette() {
        canvas.endTyping()
        if flyout?.scope == .color { hide() }
        else { show(.color, from: color) }
    }

    func showSizes() {
        canvas.endTyping()
        if flyout?.scope == .size || !editor.canSetSize { hide() }
        else { show(.size, from: size) }
    }

    func hide() {
        flyout?.removeFromSuperview()
        flyout = nil
        originButton = nil
        canvas.selectionButton.menuOpen = false
        color.active = false
        size.active = false
    }

    private func show(_ scope: ToolPalette.Scope, from anchor: GlyphButton? = nil) {
        hide()
        guard let root = superview else { return }
        // An in-window panel lets the next canvas press start a stroke.
        let view = ToolPalette(editor: editor, scope: scope)
        view.dismiss = { [weak self] in self?.hide() }
        view.reposition = { [weak self] in self?.placeFlyout() }
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view.layer?.borderColor = NSColor.separatorColor.cgColor
        view.layer?.borderWidth = 0.5
        view.layer?.cornerRadius = 11
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.2
        view.layer?.shadowRadius = 8
        view.layer?.shadowOffset = CGSize(width: 0, height: -2)
        view.layer?.masksToBounds = false
        root.addSubview(view, positioned: .above, relativeTo: nil)
        originButton = anchor
        flyout = view
        if case .mark = scope { canvas.selectionButton.menuOpen = true }
        color.active = scope == .color
        size.active = scope == .size
        placeFlyout()
        canvas.window?.makeFirstResponder(canvas)
    }

    private func selectionMenuFrame(anchor: CGRect, box: CGRect, size: CGSize, area: CGRect) -> CGRect {
        let w = size.width, h = size.height
        let limits = CGRect(origin: area.origin, size: CGSize(width: max(0, area.width - w), height: max(0, area.height - h)))
        let options = [
            CGPoint(x: anchor.maxX, y: anchor.midY - h / 2),
            CGPoint(x: anchor.minX - w, y: max(box.maxY, anchor.maxY)),
            CGPoint(x: anchor.minX - w, y: min(box.minY, anchor.minY) - h),
            CGPoint(x: box.minX - w, y: anchor.midY - h / 2),
            CGPoint(x: anchor.minX - w, y: anchor.midY - h / 2)
        ].map { CGRect(origin: $0.clamped(to: limits), size: size) }
        let clear = options.filter { !$0.intersects(anchor) }
        return clear.first { !$0.intersects(box) } ?? clear.last ?? options[0]
    }

    func placeFlyout() {
        guard let view = flyout, let root = superview else { return }
        let w = view.frame.width, h = view.frame.height
        let left = frame.maxX + 5, right = root.bounds.maxX - w - 5
        let top = frame.minY + 4, bottom = frame.maxY - h - 4
        var x = left, y = top
        if let anchor = originButton {
            y = anchor.convert(anchor.bounds, to: root).midY - h / 2
        } else if let mark = editor.single {
            let box = canvas.convert(canvas.rect(mark.outerBounds), to: root).outset(12)
            let button = canvas.selectionButton
            let point = canvas.convert(contextPoint ?? button.frame.center, to: root)
            if contextPoint == nil && !button.isHidden {
                let anchor = button.convert(button.bounds, to: root).outset(5)
                let area = CGRect(x: left, y: top, width: right + w - left, height: bottom + h - top)
                let frame = selectionMenuFrame(anchor: anchor, box: box, size: view.frame.size, area: area)
                view.setFrameOrigin(frame.origin)
                return
            }
            y = point.y - h * 0.6
            if box.maxX <= right { x = box.maxX }
            else if box.minX - w >= left { x = box.minX - w }
            else {
                x = point.x + 10 <= right ? point.x + 10 : point.x - w - 10
                if box.minY - h >= top { y = box.minY - h }
                else if box.maxY <= bottom { y = box.maxY }
            }
        }
        view.setFrameOrigin(CGPoint(x: floor(max(left, min(right, x))), y: floor(max(top, min(bottom, y)))))
    }
}
