import AppKit

final class ToolStrip: FlippedView {
    let canvas: CanvasView
    var editor: Editor { canvas.editor }
    private let tools: [Tool] = [.arrow, .text, .rectangle, .pen, .stamp, .mosaic, .crop, .select]
    private var buttons = [Tool: GlyphButton]()
    private let color = GlyphButton("", help: String(localized: "Color and Style", bundle: .sketto), size: 24)
    private let size = GlyphButton("", help: String(localized: "Tool Size  ⌥⌘1–5", bundle: .sketto))
    private var flyout: NSView?
    private weak var originButton: NSView?
    private var pinned = false
    private var separatorY: CGFloat = 0

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        for t in tools {
            let button = GlyphButton(t.symbol, help: t.title, size: 19)
            button.useArrow = t == .arrow
            button.marker = [.text, .rectangle, .pen, .stamp, .mosaic].contains(t)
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
        size.perform = { [weak self] in self?.showSizes() }
        addSubview(color)
        addSubview(size)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let spacing = floor(min(47, (bounds.height - 24) / CGFloat(tools.count + 2)))
        let side = min(spacing - 2, bounds.width - 10)
        let x = floor((bounds.width - side) / 2)
        var y: CGFloat = 8
        for t in tools {
            buttons[t]?.frame = CGRect(x: x, y: y, width: side, height: side)
            y += spacing
        }
        separatorY = y + 3
        y += 12
        color.frame = CGRect(x: x, y: y, width: side, height: side)
        size.frame = CGRect(x: x, y: y + spacing, width: side, height: side)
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
            button.glyph = t == .stamp ? editor.style.stamp.symbol : t.symbol
            button.active = editor.tool.group == group
            let help = "\(t.title)  ⌥⌘\(t.key.uppercased())"
            button.toolTip = help
            button.setAccessibilityLabel(help)
        }
        color.swatch = editor.style.ink
        size.thickness = min(20, editor.style.width)
        size.tint = editor.style.ink.rgb == 0xFFFFFF ? .secondaryLabelColor : editor.style.ink.color
        needsDisplay = true
    }

    func choose(_ group: Tool) {
        guard let button = buttons[group] else { return }
        canvas.endTyping()
        canvas.window?.makeFirstResponder(canvas)
        if editor.tool != actual(group) { editor.select(actual(group)) }
        if !button.marker { hide(); return }
        if group == .text { showTextOptions(from: button); return }
        let view = FlippedView()
        let stamps = Stamp.allCases
        let choices: [Tool]
        switch group {
        case .rectangle: choices = [.rectangle, .rounded, .ellipse, .line]
        case .mosaic: choices = [.mosaic, .redact]
        default: choices = [.pen, .highlighter]
        }
        let count = group == .stamp ? stamps.count : choices.count
        view.frame.size = CGSize(width: 20 + CGFloat(count) * 39 + 30, height: 54)
        for i in 0..<count {
            let item: GlyphButton
            if group == .stamp {
                let stamp = stamps[i]
                let help = stamp == .step ? String(localized: "Numbered Stamp  ⌥⌘N", bundle: .sketto) : stamp.title
                item = GlyphButton(stamp.symbol, help: help, size: 22) { [weak self] in
                    self?.editor.setStyle { $0.stamp = stamp }
                    self?.picked(i)
                }
                item.tint = stamp.color.color
                item.active = stamp == editor.style.stamp
            } else {
                let t = choices[i]
                item = GlyphButton(t.symbol, help: "\(t.title)  ⌥⌘\(t.key.uppercased())", size: 18) { [weak self] in
                    self?.editor.select(t)
                    self?.picked(i)
                }
                item.active = editor.tool == t
            }
            item.tag = i + 1
            view.put(item, 8 + CGFloat(i) * 39, 8, 38, 38)
        }
        let pin = GlyphButton("pin", help: String(localized: "Pin tool options", bundle: .sketto), size: 13)
        pin.perform = { [weak self, weak pin] in
            guard let self else { return }
            pinned.toggle()
            pin?.active = pinned
            pin?.glyph = pinned ? "pin.fill" : "pin"
        }
        view.put(pin, view.frame.width - 35, 12, 28, 30)
        show(view, from: button)
    }

    private func picked(_ i: Int) {
        if !pinned { hide() }
        else {
            flyout?.subviews.compactMap { $0 as? GlyphButton }
                .filter { $0.tag > 0 }.forEach { $0.active = $0.tag == i + 1 }
        }
        canvas.window?.makeFirstResponder(canvas)
    }
    func hide() {
        flyout?.removeFromSuperview()
        flyout = nil
        originButton = nil
        pinned = false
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

    private func showTextOptions(from button: NSView) {
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 174, height: 52))
        for (i, outlined) in [true, false].enumerated() {
            let b = GlyphButton(outlined ? "a.square.fill" : "a.square", help: outlined ? String(localized: "White outline", bundle: .sketto) : String(localized: "No outline", bundle: .sketto), size: 19) { [weak self] in
                self?.editor.setStyle { $0.outline = outlined }
                self?.hide()
            }
            b.active = editor.style.outline == outlined
            view.put(b, 7 + CGFloat(i) * 37, 7, 37, 37)
        }
        let fonts = ActionButton(String(localized: "Font…", bundle: .sketto)) { [weak self, weak button] in self?.showPalette(from: button) }
        view.put(fonts, 81, 10, 87, 31)
        show(view, from: button)
    }
    func showSizes() {
        canvas.endTyping()
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 212, height: 58))
        for (i, thickness) in Paint.widths.enumerated() {
            let item = GlyphButton("", help: String(localized: "Size \(i + 1)  ⌥⌘\(i + 1)", bundle: .sketto)) { [weak self] in
                self?.editor.setStyle { $0.width = thickness }
                self?.hide()
            }
            item.thickness = thickness
            item.active = editor.style.width == thickness
            view.put(item, 8 + CGFloat(i) * 39, 9, 39, 39)
        }
        show(view, from: size)
    }
    func showPalette(from control: NSView? = nil) {
        canvas.endTyping()
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 222, height: 232))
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
        view.put(outline, 13, 109, 128, 24)
        let fill = NSButton(checkboxWithTitle: String(localized: "Fill", bundle: .sketto), target: self, action: #selector(toggleFill))
        fill.state = editor.style.fill ? .on : .off
        view.put(fill, 146, 109, 68, 24)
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
        view.put(fonts, 10, 172, 202, 30)
        view.put(label(String(localized: "Pick a size or press ⌥⌘1–5", bundle: .sketto), size: 11, color: .secondaryLabelColor), 13, 205, 200, 18)
        show(view, from: control ?? color)
    }
    @objc private func customColor(_ sender: NSColorWell) { editor.setStyle { $0.ink = Ink(sender.color) } }
    @objc private func toggleOutline(_ sender: NSButton) { editor.setStyle { $0.outline = sender.state == .on } }
    @objc private func toggleFill(_ sender: NSButton) { editor.setStyle { $0.fill = sender.state == .on } }
    @objc private func changeTypeface(_ sender: NSPopUpButton) {
        editor.setStyle { $0.fontName = sender.selectedItem?.representedObject as? String ?? "" }
    }
}
