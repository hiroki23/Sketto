import AppKit

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

func symbol(_ name: String, _ size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
}

/// The menu bar icon with a P inside, so Preview can run next to the installed app.
func previewSymbol() -> NSImage? {
    guard let frame = symbol("viewfinder", 16, weight: .semibold) else { return nil }
    let letter = NSAttributedString(string: "P", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .heavy)])
    let image = NSImage(size: frame.size, flipped: false) { area in
        frame.draw(in: area)
        let size = letter.size()
        letter.draw(at: CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
        return true
    }
    image.isTemplate = true
    return image
}

@MainActor
func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular,
           color: NSColor = .labelColor, alignment: NSTextAlignment = .left) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.alignment = alignment
    field.lineBreakMode = .byTruncatingTail
    field.maximumNumberOfLines = 1
    return field
}

final class ActionItem: NSMenuItem {
    var perform: () -> Void
    var enabledWhen: (() -> Bool)?

    init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, icon: String? = nil,
         enabled: (() -> Bool)? = nil, action: @escaping () -> Void) {
        perform = action
        enabledWhen = enabled
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = mods
        if let icon { image = symbol(icon, 14) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { perform() }
}

extension ActionItem: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { enabledWhen?() ?? true }
}

class ActionButton: NSButton {
    var perform: (() -> Void)?
    init(_ title: String, icon: String? = nil, help: String? = nil, action: (() -> Void)? = nil) {
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        target = self
        self.action = #selector(invoke)
        toolTip = help
        setAccessibilityLabel(help ?? title)
        perform = action
        if let icon {
            image = symbol(icon, 14, weight: .medium)
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func invoke() { perform?() }
}

private extension NSColor {
    var sampleBrightness: CGFloat {
        0.299 * redComponent + 0.587 * greenComponent + 0.114 * blueComponent
    }
}

final class GlyphButton: ActionButton {
    private var tracking: NSTrackingArea?
    private var hovered = false
    var active = false { didSet { needsDisplay = true; setAccessibilityValue(active) } }
    var marker = false
    var swatch: Ink? { didSet { needsDisplay = true } }
    var accent = NSColor.controlAccentColor
    var strokeSample: CGFloat?
    var blockSample: CGFloat?
    enum TextSample: Equatable {
        case size
        case style(outlined: Bool)
    }
    var textSample: TextSample? { didSet { needsDisplay = true } }
    var useArrow = false
    var doubleHeaded = false
    var tint: NSColor? { didSet { needsDisplay = true } }
    var pointSize: CGFloat
    var glyph: String { didSet { needsDisplay = true } }
    var right: (() -> Void)?

    init(_ icon: String, help: String, size: CGFloat = 17, action: (() -> Void)? = nil) {
        pointSize = size
        glyph = icon
        super.init("", help: help, action: action)
        isBordered = false
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func rightMouseDown(with event: NSEvent) { right?() }

    private var dark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func drawTextStyle(outlined: Bool) {
        // Keep the white edge visible even when the annotation itself is white.
        let neutral = Ink(dark ? 0x171E2B : 0x202733).color
        let selected = tint?.usingColorSpace(.sRGB) ?? neutral
        let ink = min(selected.redComponent, selected.greenComponent, selected.blueComponent) > 0.88
            ? neutral : selected
        let background: NSColor
        switch ink.sampleBrightness {
        case 0.45...: background = Ink(0x303C4C).color
        case 0.3...: background = Ink(dark ? 0xCBD2DC : 0xD8DEE8).color
        default: background = Ink(dark ? 0xA6ADBA : 0xC6CCD6).color
        }
        let tile = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8)
        background.setFill()
        tile.fill()
        if hovered || isHighlighted {
            NSColor.white.withAlphaComponent(isHighlighted ? 0.23 : 0.1).setFill()
            tile.fill()
        }
        if active {
            accent.setStroke()
            tile.lineWidth = 2
            tile.stroke()
            let y = isFlipped ? tile.bounds.minY + 9 : tile.bounds.maxY - 9
            accent.setFill()
            NSBezierPath(ovalIn: CGRect(x: tile.bounds.maxX - 12, y: y - 3, width: 6, height: 6)).fill()
        }

        let sample = "Aa" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: pointSize, weight: .bold),
            .foregroundColor: ink
        ]
        let size = sample.size(withAttributes: attrs)
        let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        if outlined {
            // Paint the fill last so the stroke cannot thin the letterforms.
            var edge = attrs
            edge[.strokeWidth] = -16
            edge[.strokeColor] = NSColor.white
            edge[.foregroundColor] = NSColor.white
            let shadow = NSShadow()
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 1.5
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
            edge[.shadow] = shadow
            sample.draw(at: origin, withAttributes: edge)
        }
        sample.draw(at: origin, withAttributes: attrs)
    }

    override func draw(_ dirtyRect: NSRect) {
        if case .style(let outlined) = textSample {
            drawTextStyle(outlined: outlined)
            return
        }
        if active || ((hovered || isHighlighted) && isEnabled) {
            let back = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
            if active { accent.withAlphaComponent(isHighlighted ? 0.27 : 0.16).setFill() }
            else { NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.17 : 0.08).setFill() }
            back.fill()
            if active {
                back.lineWidth = 1
                accent.withAlphaComponent(0.7).setStroke()
                back.stroke()
            }
        }
        drawGlyph()
        if marker {
            let tip = NSBezierPath()
            tip.move(to: CGPoint(x: bounds.maxX - 8, y: bounds.maxY - 5))
            tip.line(to: CGPoint(x: bounds.maxX - 4, y: bounds.maxY - 9))
            tip.line(to: CGPoint(x: bounds.maxX - 4, y: bounds.maxY - 5))
            tip.close()
            NSColor.secondaryLabelColor.setFill()
            tip.fill()
        }
    }

    private func drawGlyph() {
        let ink: NSColor = isEnabled ? (tint ?? (active ? accent : .labelColor)) : .disabledControlTextColor
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if isEnabled, let color = tint?.usingColorSpace(.sRGB),
           dark ? color.sampleBrightness < 0.3 : color.sampleBrightness > 0.65 {
            // Separate low-contrast ink from the toolbar without changing the selected color.
            let shadow = NSShadow()
            shadow.shadowColor = dark ? .white : NSColor.black.withAlphaComponent(0.8)
            shadow.shadowOffset = .zero
            shadow.shadowBlurRadius = 1.5
            shadow.set()
        }
        let center = bounds.center
        if let swatch {
            let r = pointSize / 2
            let path = NSBezierPath(ovalIn: CGRect(origin: center, size: .zero).outset(r))
            swatch.color.setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.24).setStroke()
            path.lineWidth = 1
            path.stroke()
            if active {
                let check = NSBezierPath()
                check.move(to: center + CGPoint(x: -4, y: 0))
                check.line(to: center + CGPoint(x: -1, y: 3))
                check.line(to: center + CGPoint(x: 4, y: -3))
                check.lineWidth = 2.2
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                (swatch.color.sampleBrightness > 0.65 ? NSColor.black : .white).setStroke()
                check.stroke()
            }
        } else if let blockSample {
            for x in 0..<2 {
                for y in 0..<2 {
                    ink.withAlphaComponent(x == y ? 0.95 : 0.32).setFill()
                    CGRect(x: center.x + CGFloat(x - 1) * blockSample,
                           y: center.y + CGFloat(y - 1) * blockSample, width: blockSample, height: blockSample).fill()
                }
            }
        } else if let strokeSample {
            let line = NSBezierPath()
            let dx = (bounds.width * 0.61 - strokeSample) / 2
            line.move(to: CGPoint(x: center.x - dx, y: center.y))
            line.line(to: CGPoint(x: center.x + dx, y: center.y))
            line.lineWidth = strokeSample
            line.lineCapStyle = .round
            ink.setStroke()
            line.stroke()
        } else if textSample == .size {
            let text = "A" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: pointSize, weight: .bold), .foregroundColor: NSColor.labelColor
            ]
            let size = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attrs)
        } else if useArrow {
            let delta = CGPoint(x: pointSize * 0.52, y: -pointSize * 0.52)
            var paint = Paint()
            paint.width = pointSize * 0.156
            paint.doubleHeaded = doubleHeaded
            let arrow = Mark(.arrow, paint, at: center - delta, to: center + delta)
            if let g = NSGraphicsContext.current?.cgContext {
                g.setFillColor(ink.cgColor)
                g.addPath(arrow.arrowPath)
                g.fillPath()
            }
        } else if glyph == "textformat" {
            let text = "Aa" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: ink
            ]
            let s = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: center.x - s.width / 2, y: center.y - s.height / 2), withAttributes: attrs)
        } else if glyph == "squareshape.split.3x3" {
            let start = center - CGPoint(x: 10, y: 10)
            for i in 0..<4 {
                for j in 0..<4 {
                    ink.withAlphaComponent((i + j) % 2 == 0 ? 0.9 : 0.25).setFill()
                    CGRect(x: start.x + CGFloat(i) * 5, y: start.y + CGFloat(j) * 5, width: 5, height: 5).fill()
                }
            }
        } else if glyph == "rectangle.roundedtop" || glyph == "rectangle" {
            ink.setStroke()
            let r: CGFloat = glyph == "rectangle" ? 0.5 : 5
            let shape = NSBezierPath(roundedRect: CGRect(x: center.x - 10, y: center.y - 8, width: 20, height: 16), xRadius: r, yRadius: r)
            shape.lineWidth = 2.2
            shape.stroke()
        } else if let icon = symbol(glyph, pointSize, weight: .medium) ?? symbol("square", pointSize) {
            let box = NSRect(x: round(center.x - icon.size.width / 2), y: round(center.y - icon.size.height / 2),
                             width: icon.size.width, height: icon.size.height)
            let tinted = NSImage(size: icon.size, flipped: false) { rect in
                icon.draw(in: rect)
                ink.setFill()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

final class CaptureButton: ActionButton {
    let dropdown: Bool

    init(dropdown: Bool) {
        self.dropdown = dropdown
        super.init(dropdown ? "" : String(localized: "Capture", bundle: .sketto), help: dropdown ? String(localized: "Choose a capture mode", bundle: .sketto) : String(localized: "Capture Area", bundle: .sketto))
        isBordered = false
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        var box = bounds
        if dropdown { box.origin.x -= 12 }
        box.size.width += 12
        let background = NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9)
        let color = isHighlighted ? Ink(0xC71950).color : Ink(0xE32160).color
        color.setFill()
        background.fill()
        if dropdown {
            NSColor.white.withAlphaComponent(0.35).setFill()
            CGRect(x: 0, y: 7, width: 1, height: bounds.height - 14).fill()
            let chevron = NSBezierPath()
            chevron.move(to: bounds.center + CGPoint(x: -4, y: -1.5))
            chevron.line(to: bounds.center + CGPoint(x: 0, y: 2.5))
            chevron.line(to: bounds.center + CGPoint(x: 4, y: -1.5))
            NSColor.white.setStroke()
            chevron.lineWidth = 1.8
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            chevron.stroke()
        } else {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
            let text = title as NSString
            let size = text.size(withAttributes: attrs)
            let x = floor((bounds.width - size.width - 23) / 2)
            let y = floor((bounds.height - size.height) / 2)
            text.draw(at: CGPoint(x: x + 23, y: y), withAttributes: attrs)
            if let icon = symbol("camera", 14, weight: .medium), let context = NSGraphicsContext.current?.cgContext {
                let iconBox = CGRect(x: x, y: round(bounds.midY - icon.size.height / 2), width: icon.size.width, height: icon.size.height)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                icon.draw(in: iconBox, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSColor.white.setFill()
                iconBox.fill(using: .sourceAtop)
                context.endTransparencyLayer()
            }
        }
    }
}

extension NSView {
    @discardableResult
    func put<T: NSView>(_ child: T, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> T {
        child.frame = CGRect(x: x, y: y, width: w, height: h)
        addSubview(child)
        return child
    }
}

extension NSMenu {
    func sub(_ title: String) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        addItem(item)
        item.submenu = sub
        return sub
    }
    func line() { addItem(.separator()) }
    @discardableResult
    func pick(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
              icon: String? = nil, enabled: (() -> Bool)? = nil, action: @escaping () -> Void) -> NSMenuItem {
        let item = ActionItem(title, key: key, mods: mods, icon: icon, enabled: enabled, action: action)
        addItem(item)
        return item
    }
    func standard(_ title: String, _ key: String, _ cmd: Selector, _ mods: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) {
        let item = NSMenuItem(title: title, action: cmd, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = mods
        addItem(item)
    }
}

@MainActor
func showError(_ error: Error, window: NSWindow? = nil) {
    if case SkettoError.cancelled = error { return }
    let alert = NSAlert()
    alert.messageText = error.localizedDescription
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "OK", bundle: .sketto))
    if let window, window.attachedSheet == nil { alert.beginSheetModal(for: window) }
    else { alert.runModal() }
}
