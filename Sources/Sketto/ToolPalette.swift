import AppKit

extension GlyphButton {
    func showSize(_ index: Int, for tool: Tool, style: Paint) {
        glyph = ""
        textSample = nil
        strokeSample = nil
        blockSample = nil
        pointSize = 12 + CGFloat(index) * 3
        switch tool {
        case .text: textSample = .size
        case .stamp: glyph = style.stamp.symbol
        case .mosaic: blockSample = [2, 3, 4, 6, 9][index]
        case .highlighter: strokeSample = [4, 7, 10, 13, 16][index]
        default: strokeSample = CGFloat((tool.sizes ?? .stroke).pixels[index])
        }
    }
}

final class ToolPalette: FlippedView {
    enum Scope: Equatable {
        case variants(Tool), size, color, mark(UUID)
    }
    private let editor: Editor
    let scope: Scope
    private var expanded = false
    private var markID: UUID? {
        if case .mark(let id) = scope { return id }
        return nil
    }
    private var current: Mark? {
        guard let id = markID, let mark = editor.single, mark.id == id else { return nil }
        return mark
    }
    private(set) var variants = [GlyphButton]()
    private(set) var levels = [GlyphButton]()
    private(set) var colors = [GlyphButton]()
    var dismiss: (() -> Void)?
    var reposition: (() -> Void)?
    var pinned = false
    private var y: CGFloat = 7
    private let width: CGFloat = 238

    init(editor: Editor, scope: Scope) {
        self.editor = editor
        self.scope = scope
        super.init(frame: .zero)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 11, yRadius: 11)
        NSColor.windowBackgroundColor.setFill()
        panel.fill()
        NSColor.separatorColor.setStroke()
        panel.lineWidth = 0.5
        panel.stroke()
    }

    func refresh() {
        if markID != nil && current == nil { dismiss?(); return }
        if case .variants(let group) = scope, editor.tool.group != group { dismiss?(); return }
        if scope == .size && !editor.canSetSize { dismiss?(); return }
        let tool = current?.tool ?? editor.tool
        let paint = current?.style ?? editor.style
        subviews.forEach { $0.removeFromSuperview() }
        variants.removeAll()
        levels.removeAll()
        colors.removeAll()
        y = 7
        if scope == .variants(tool.group) || markID != nil {
            addVariants(tool, paint)
        }
        if (scope == .size || markID != nil), let sizes = tool.sizes {
            let active = sizes.closestLevel(to: paint.width)
            for (index, title) in ToolSizes.labels.enumerated() {
                let help = markID == nil ? "\(title)  ⌥⌘\(index + 1)" : title
                let item = GlyphButton("", help: help) { [weak self] in self?.chooseSize(index) }
                item.showSize(index, for: tool, style: paint)
                item.active = index == active
                levels.append(item)
            }
            row(levels)
        }
        if scope == .color || (markID != nil && !tool.isMask) {
            addColors(tool, paint)
        }
        if let id = markID {
            let duplicate = GlyphButton("plus.square.on.square", help: String(localized: "Duplicate", bundle: .sketto)) { [weak self] in
                guard let self, let mark = current, mark.id == id else { return }
                dismiss?()
                editor.paste([mark])
            }
            let delete = GlyphButton("trash", help: String(localized: "Delete", bundle: .sketto)) { [weak self] in
                guard let self, current?.id == id else { return }
                dismiss?()
                editor.removeSelection()
            }
            delete.tint = .systemRed
            let separator = NSBox()
            separator.boxType = .separator
            put(separator, 7, y + 1, width - 14, 1)
            y += 6
            row([duplicate, delete], height: 32)
        }
        setFrameSize(CGSize(width: width, height: y + 3))
        reposition?()
    }

    private func row(_ items: [GlyphButton], height: CGFloat = 36, pin: Bool = false) {
        guard !items.isEmpty else { return }
        let span = (width - 14 - (pin ? 32 : 0)) / CGFloat(items.count)
        for (index, item) in items.enumerated() {
            item.accent = Ink.palette[0].color
            put(item, 7 + CGFloat(index) * span, y, span, height)
        }
        if pin {
            let button = GlyphButton(pinned ? "pin.fill" : "pin", help: String(localized: "Pin tool options", bundle: .sketto), size: 13)
            button.active = pinned
            button.perform = { [weak self] in
                self?.pinned.toggle()
                self?.refresh()
            }
            put(button, width - 36, y + (height - 28) / 2, 28, 28)
        }
        y += height + 4
    }

    private func chooseSize(_ index: Int) {
        if let id = markID {
            editor.changeMark(id, name: String(localized: "Change Size", bundle: .sketto)) { mark in
                if let sizes = mark.tool.sizes { mark.style.width = sizes.width(at: index) }
            }
        } else {
            editor.setSize(index)
            dismiss?()
        }
    }

    private func changeStyle(_ change: (inout Paint) -> Void) {
        if let id = markID { editor.changeMark(id) { change(&$0.style) } }
        else { editor.setStyle(change) }
    }

    private func changeTool(_ tool: Tool, doubleHeaded: Bool = false) {
        if let id = markID {
            editor.changeMark(id) { mark in
                // Preserve the level across scales, and exact custom widths within a scale.
                if let old = mark.tool.sizes, let next = tool.sizes, old != next {
                    mark.style.width = next.width(at: old.closestLevel(to: mark.style.width))
                }
                mark.tool = tool
                if tool.hasEnds { mark.style.doubleHeaded = doubleHeaded ? true : nil }
            }
        } else {
            if tool.hasEnds { editor.setStyle { $0.doubleHeaded = doubleHeaded ? true : nil } }
            editor.select(tool)
        }
    }

    private func addVariants(_ tool: Tool, _ paint: Paint) {
        switch tool.group {
        case .text:
            for outline in [true, false] {
                let name = outline ? String(localized: "White outline", bundle: .sketto) : String(localized: "No outline", bundle: .sketto)
                let item = GlyphButton("", help: name, size: 25) { [weak self] in
                    guard let self else { return }
                    if markID != nil { changeStyle { $0.outline = outline } }
                    else { editor.setTextOutline(outline) }
                }
                item.active = paint.outline == outline
                item.textSample = .style(outlined: outline)
                variants.append(item)
            }
        case .stamp:
            for stamp in Stamp.allCases {
                let item = GlyphButton(stamp.symbol, help: stamp.title, size: 21) { [weak self] in
                    self?.changeStyle { $0.stamp = stamp }
                }
                item.active = paint.stamp == stamp
                item.tint = (paint.stampInk ?? stamp.color).color
                variants.append(item)
            }
        default:
            let choices: [Tool]
            switch tool.group {
            case .arrow: choices = [.arrow, .arrow, .line]
            case .rectangle: choices = [.rectangle, .rounded, .ellipse]
            case .pen: choices = [.pen, .highlighter]
            case .mosaic: choices = [.mosaic, .redact]
            default: return
            }
            for (index, choice) in choices.enumerated() {
                let both = choice == .arrow && index == 1
                let name = both ? String(localized: "Double-headed arrow", bundle: .sketto) : choice.title
                let item = GlyphButton(choice.symbol, help: name, size: 19) { [weak self] in
                    self?.changeTool(choice, doubleHeaded: both)
                }
                item.useArrow = choice == .arrow
                item.doubleHeaded = both
                item.active = choice == tool && (choice != .arrow || both == (paint.doubleHeaded == true))
                variants.append(item)
            }
        }
        if tool.usesInk {
            for item in variants { item.tint = paint.ink.color }
        }
        row(variants, height: tool == .text ? 48 : 36, pin: markID == nil)
    }

    private func chooseColor(_ ink: Ink) {
        let stamp = current?.tool == .stamp
        changeStyle {
            if stamp { $0.stampInk = ink }
            else { $0.ink = ink }
        }
        if markID == nil { dismiss?() }
    }

    private func addColors(_ tool: Tool, _ paint: Paint) {
        let names = [
            String(localized: "Pink", bundle: .sketto), String(localized: "Red", bundle: .sketto),
            String(localized: "Orange", bundle: .sketto), String(localized: "Yellow", bundle: .sketto),
            String(localized: "Green", bundle: .sketto), String(localized: "Light Blue", bundle: .sketto),
            String(localized: "Blue", bundle: .sketto), String(localized: "Purple", bundle: .sketto),
            String(localized: "Black", bundle: .sketto), String(localized: "Gray", bundle: .sketto),
            String(localized: "White", bundle: .sketto)
        ]
        let selected = current?.tool == .stamp ? paint.stampColor : paint.ink
        let quick = [0, 2, 4, 6, 7]
        let custom = String(localized: "Custom color", bundle: .sketto)
        var inks = expanded ? Ink.palette : quick.map { Ink.palette[$0] }
        if !expanded && !inks.contains(selected) { inks[inks.count - 1] = selected }
        for ink in inks {
            let help = Ink.palette.firstIndex(of: ink).map { names[$0] } ?? custom
            let item = GlyphButton("", help: help, size: 21) { [weak self] in self?.chooseColor(ink) }
            item.swatch = ink
            item.active = ink == selected
            colors.append(item)
        }
        let more = GlyphButton("ellipsis", help: String(localized: "Color and Style", bundle: .sketto)) { [weak self] in
            self?.expanded.toggle()
            self?.refresh()
        }
        if !expanded { row(colors + [more]); return }
        row(Array(colors.prefix(6)))
        row(Array(colors.suffix(5)) + [more])
        let well = NSColorWell(frame: .zero)
        well.colorWellStyle = .minimal
        well.color = selected.color
        well.target = self
        well.action = #selector(customColor)
        well.toolTip = custom
        well.setAccessibilityLabel(custom)
        put(well, 13, y + 4, 27, 26)
        if tool.isBox || (markID == nil && tool != .text) {
            let fill = GlyphButton("paintbrush.fill", help: String(localized: "Fill", bundle: .sketto)) { [weak self] in
                self?.changeStyle { $0.fill.toggle() }
            }
            fill.active = paint.fill
            put(fill, 49, y, 35, 34)
        }
        if tool != .text && (markID == nil || tool.isBox || tool.hasEnds || tool == .pen) {
            let outline = GlyphButton("square.on.square", help: String(localized: "White outline", bundle: .sketto)) { [weak self] in
                self?.changeStyle { $0.outline.toggle() }
            }
            outline.active = paint.outline
            put(outline, 87, y, 35, 34)
        }
        y += 37
        if tool == .text || markID == nil {
            let fonts = NSPopUpButton(frame: .zero)
            fonts.toolTip = String(localized: "Font", bundle: .sketto)
            fonts.addItem(withTitle: String(localized: "System Bold", bundle: .sketto))
            fonts.lastItem?.representedObject = ""
            let manager = NSFontManager.shared
            for family in manager.availableFontFamilies.sorted() {
                guard let font = manager.font(withFamily: family, traits: [], weight: 5, size: 14) else { continue }
                fonts.addItem(withTitle: family)
                fonts.lastItem?.representedObject = font.fontName
                if paint.fontName == font.fontName { fonts.select(fonts.lastItem) }
            }
            fonts.target = self
            fonts.action = #selector(changeTypeface)
            put(fonts, 8, y, width - 16, 29)
            y += 34
        }
    }

    @objc private func customColor(_ sender: NSColorWell) {
        guard sender.superview === self else { return }
        chooseColor(Ink(sender.color))
    }
    @objc private func changeTypeface(_ sender: NSPopUpButton) {
        let name = sender.selectedItem?.representedObject as? String ?? ""
        changeStyle { $0.fontName = name }
    }
}
