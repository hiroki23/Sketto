import AppKit

final class ToolStrip: FlippedView {
    let canvas: CanvasView
    var editor: Editor { canvas.editor }
    private let tools: [Tool] = [.arrow, .text, .rectangle, .pen, .stamp, .mosaic, .crop, .select]
    private var buttons = [Tool: GlyphButton]()
    private let color = GlyphButton("", help: String(localized: "Color and Style", bundle: .sketto), size: 24)
    private var flyout: NSView?
    private weak var originButton: NSView?
    private var pinned = false
    private var paletteGroup: Tool?
    private var separatorY: CGFloat = 0

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        for t in tools {
            let button = GlyphButton(t.symbol, help: t.title, size: 19)
            button.accent = Ink.palette[0].color
            button.useArrow = t == .arrow
            button.marker = t.sizes != nil
            button.perform = { [weak self] in self?.choose(t) }
            button.right = button.perform
            buttons[t] = button
            addSubview(button)
        }
        canvas.onCanvasPress = { [weak self] in
            guard let self, !self.pinned else { return }
            self.hide()
        }
        color.perform = { [weak self] in self?.showPalette() }
        addSubview(color)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let spacing = floor(min(60, (bounds.height - 24) / CGFloat(tools.count + 1)))
        let side = bounds.width - 10
        let x = floor((bounds.width - side) / 2)
        var y: CGFloat = 8
        for t in tools {
            buttons[t]?.frame = CGRect(x: x, y: y, width: side, height: spacing - 2)
            y += spacing
        }
        separatorY = y + 3
        y += 12
        color.frame = CGRect(x: x, y: y, width: side, height: spacing - 2)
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
        case .rectangle: return editor.shape
        case .pen: return editor.sketch
        case .mosaic: return editor.mask
        default: return t
        }
    }

    func refresh() {
        for (group, button) in buttons {
            let t = actual(group)
            let style = editor.displayStyle(for: t)
            button.glyph = t == .stamp ? style.stamp.symbol : t.symbol
            button.active = editor.tool.group == group
            button.caption = t.sizes.map { "\(Int($0.size(for: style.width).rounded())) px" }
            let help = "\(t.title)  ⌥⌘\(t.key.uppercased())"
            button.toolTip = help
            button.setAccessibilityLabel(help)
            button.setAccessibilityValue(button.caption)
        }
        color.swatch = editor.style.ink
        if let paletteGroup, paletteGroup != editor.tool.group { hide() }
        else { (flyout as? ToolPalette)?.refresh() }
        needsDisplay = true
    }

    func choose(_ group: Tool) {
        guard let button = buttons[group] else { return }
        canvas.endTyping()
        canvas.window?.makeFirstResponder(canvas)
        if paletteGroup == group { hide(); return }
        hide()
        let tool = actual(group)
        if editor.tool != tool || editor.selected.contains(where: { $0.tool != tool }) {
            editor.select(tool)
        }
        guard button.marker else { return }
        let palette = ToolPalette(editor: editor, group: group)
        palette.togglePin = { [weak self] in
            guard let self else { return false }
            pinned.toggle()
            return pinned
        }
        show(palette, from: button)
        paletteGroup = group
    }

    func hide() {
        flyout?.removeFromSuperview()
        flyout = nil
        originButton = nil
        pinned = false
        paletteGroup = nil
    }
    private func show(_ view: NSView, from anchor: NSView) {
        hide()
        guard let root = superview else { return }
        // Keep the controls in the editor window. A transient popover can consume
        // the mouseDown that should start the next stroke on the canvas.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view.layer?.borderColor = NSColor.separatorColor.cgColor
        view.layer?.borderWidth = 0.5
        view.layer?.cornerRadius = 10
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.2
        view.layer?.shadowRadius = 8
        view.layer?.shadowOffset = CGSize(width: 0, height: -2)
        view.layer?.masksToBounds = false
        root.addSubview(view, positioned: .above, relativeTo: nil)
        originButton = anchor
        flyout = view
        placeFlyout()
        canvas.window?.makeFirstResponder(canvas)
    }

    func placeFlyout() {
        guard let view = flyout, let anchor = originButton, let root = superview else { return }
        let box = anchor.convert(anchor.bounds, to: root)
        let top = max(frame.minY + 4, min(box.midY - view.frame.height / 2, frame.maxY - view.frame.height - 4))
        view.setFrameOrigin(CGPoint(x: frame.maxX + 5, y: floor(top)))
    }

    func showPalette() {
        canvas.endTyping()
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 252, height: 214))
        view.put(label(String(localized: "Color", bundle: .sketto), weight: .semibold), 13, 9, 180, 20)
        let names = [
            String(localized: "Pink", bundle: .sketto),
            String(localized: "Red", bundle: .sketto),
            String(localized: "Orange", bundle: .sketto),
            String(localized: "Yellow", bundle: .sketto),
            String(localized: "Green", bundle: .sketto),
            String(localized: "Light Blue", bundle: .sketto),
            String(localized: "Blue", bundle: .sketto),
            String(localized: "Purple", bundle: .sketto),
            String(localized: "Black", bundle: .sketto),
            String(localized: "Gray", bundle: .sketto),
            String(localized: "White", bundle: .sketto)]
        for (i, ink) in Ink.palette.enumerated() {
            let item = GlyphButton("", help: names[i], size: 21) { [weak self] in
                self?.editor.setStyle { $0.ink = ink }
                self?.hide()
            }
            item.swatch = ink
            item.active = editor.style.ink == ink
            view.put(item, 9 + CGFloat(i % 6) * 34, 33 + CGFloat(i / 6) * 34, 33, 33)
        }
        let well = NSColorWell(frame: .zero)
        well.colorWellStyle = .minimal
        well.color = editor.style.ink.color
        well.target = self
        well.action = #selector(customColor)
        well.toolTip = String(localized: "Custom color", bundle: .sketto)
        view.put(well, 183, 72, 25, 24)
        let outline = NSButton(checkboxWithTitle: String(localized: "White outline", bundle: .sketto), target: self, action: #selector(toggleOutline))
        outline.state = editor.style.outline ? .on : .off
        view.put(outline, 13, 109, 122, 24)
        let fill = NSButton(checkboxWithTitle: String(localized: "Fill", bundle: .sketto), target: self, action: #selector(toggleFill))
        fill.state = editor.style.fill ? .on : .off
        view.put(fill, 144, 109, 103, 24)
        view.put(label(String(localized: "Font", bundle: .sketto), weight: .semibold), 13, 145, 180, 20)
        let fonts = NSPopUpButton(frame: .zero)
        fonts.addItem(withTitle: String(localized: "System Bold", bundle: .sketto))
        fonts.lastItem?.representedObject = ""
        let manager = NSFontManager.shared
        for family in manager.availableFontFamilies.sorted() {
            guard let font = manager.font(withFamily: family, traits: [], weight: 5, size: 14) else { continue }
            fonts.addItem(withTitle: family)
            fonts.lastItem?.representedObject = font.fontName
            if editor.style.fontName == font.fontName { fonts.select(fonts.lastItem) }
        }
        fonts.target = self
        fonts.action = #selector(changeTypeface)
        view.put(fonts, 10, 172, 232, 30)
        show(view, from: color)
    }
    @objc private func customColor(_ sender: NSColorWell) { editor.setStyle { $0.ink = Ink(sender.color) } }
    @objc private func toggleOutline(_ sender: NSButton) {
        if (editor.single?.tool ?? editor.tool) == .text { editor.setTextOutline(sender.state == .on) }
        else { editor.setStyle { $0.outline = sender.state == .on } }
    }
    @objc private func toggleFill(_ sender: NSButton) { editor.setStyle { $0.fill = sender.state == .on } }
    @objc private func changeTypeface(_ sender: NSPopUpButton) {
        editor.setStyle { $0.fontName = sender.selectedItem?.representedObject as? String ?? "" }
    }
}
