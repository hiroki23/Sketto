import AppKit

final class ToolPalette: FlippedView {
    private let editor: Editor
    private let group: Tool
    private let choices: [Tool]
    private(set) var variants = [GlyphButton]()
    private(set) var levels = [GlyphButton]()
    private let width: CGFloat = 276
    private let rowY: CGFloat
    var togglePin: (() -> Bool)?

    init(editor: Editor, group: Tool) {
        self.editor = editor
        self.group = group
        switch group {
        case .rectangle: choices = [.rectangle, .rounded, .ellipse, .line]
        case .pen: choices = [.pen, .highlighter]
        case .mosaic: choices = [.mosaic, .redact]
        default: choices = []
        }
        switch group {
        case .arrow: rowY = 36
        case .rectangle, .stamp: rowY = 46
        default: rowY = 58
        }
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: rowY + 58))
        addVariants()
        if group == .arrow { put(label(group.sizeTitle, weight: .semibold), 14, 8, 200, 22) }
        let pin = GlyphButton("pin", help: String(localized: "Pin tool options", bundle: .sketto), size: 13)
        pin.perform = { [weak self, weak pin] in
            guard let pinned = self?.togglePin?() else { return }
            pin?.active = pinned
            pin?.glyph = pinned ? "pin.fill" : "pin"
        }
        put(pin, width - 36, (rowY - 28) / 2, 30, 28)
        for index in group.sizes?.pixels.indices ?? 0..<0 {
            let item = GlyphButton("", help: "", size: 12 + CGFloat(index) * 3) { [weak self] in
                guard let self else { return }
                self.editor.setSize(index, for: self.editor.tool)
            }
            item.accent = Ink.palette[0].color
            levels.append(item)
            put(item, 8 + CGFloat(index * 52), rowY, 52, 50)
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addVariants() {
        if group == .text {
            for outline in [true, false] {
                let name = outline ? String(localized: "White outline", bundle: .sketto) : String(localized: "No outline", bundle: .sketto)
                let item = GlyphButton("", help: name, size: 19) { [weak self] in
                    self?.editor.setTextOutline(outline)
                }
                item.textSample = outline
                item.caption = name
                variants.append(item)
            }
        } else if group == .stamp {
            for stamp in Stamp.allCases {
                let help = stamp == .step ? String(localized: "Numbered Stamp  ⌥⌘N", bundle: .sketto) : stamp.title
                let item = GlyphButton(stamp.symbol, help: help, size: 22) { [weak self] in
                    self?.editor.setStyle { $0.stamp = stamp }
                }
                item.tint = stamp.color.color
                variants.append(item)
            }
        } else {
            for tool in choices {
                let help = "\(tool.title)  ⌥⌘\(tool.key.uppercased())"
                let item = GlyphButton(tool.symbol, help: help, size: 17) { [weak self] in
                    guard let self, editor.tool != tool else { return }
                    editor.select(tool)
                }
                if group != .rectangle { item.caption = tool.title }
                variants.append(item)
            }
        }
        guard !variants.isEmpty else { return }
        let span = (width - 46) / CGFloat(variants.count)
        for (i, button) in variants.enumerated() {
            button.accent = Ink.palette[0].color
            put(button, 8 + CGFloat(i) * span, 6, span, rowY - 10)
        }
    }

    func refresh() {
        let tool = editor.tool
        let paint = editor.displayStyle(for: tool)
        for (i, item) in variants.enumerated() {
            switch group {
            case .stamp: item.active = Stamp.allCases[i] == paint.stamp
            case .text: item.active = item.textSample == paint.outline
            default: item.active = choices[i] == tool
            }
        }
        let hasSizes = tool.sizes != nil
        let height = rowY + (hasSizes ? 58 : 4)
        if frame.height != height {
            setFrameSize(CGSize(width: width, height: height))
            superview?.needsLayout = true
        }
        for item in levels { item.isHidden = !hasSizes }
        guard let sizes = tool.sizes else { return }
        let current = Int(sizes.size(for: paint.width).rounded())
        for (i, item) in levels.enumerated() {
            let px = sizes.pixels[i]
            let help = "\(tool.sizeTitle) \(px) px  ⌥⌘\(i + 1)"
            item.toolTip = help
            item.setAccessibilityLabel(help)
            item.caption = "\(px)"
            item.active = current == px
            switch tool {
            case .text: item.textSample = paint.outline
            case .stamp: item.glyph = paint.stamp.symbol
            case .mosaic: item.blockSample = [2, 3, 4, 6, 9][i]
            default: item.strokeSample = [1, 3, 5, 8, 12][i]
            }
        }
    }
}
