import AppKit

final class InlineTextView: NSTextView {
    var onEnd: ((Bool) -> Void)?
    var onResize: (() -> Void)?
    var singleLine = false

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 53 { onEnd?(false); return }
            if [36, 76].contains(event.keyCode), event.modifierFlags.contains(.command) || singleLine {
                onEnd?(true)
                return
            }
        }
        super.keyDown(with: event)
    }
    override func didChangeText() {
        super.didChangeText()
        onResize?()
    }
}

extension CanvasView {
    func type(on mark: Mark) {
        endTyping()
        resetGesture()
        editingMark = mark
        let view = InlineTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
        view.singleLine = mark.tool == .stamp
        view.isRichText = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.allowsUndo = true
        view.drawsBackground = true
        view.backgroundColor = .white.withAlphaComponent(0.93)
        view.insertionPointColor = .systemBlue
        view.textColor = mark.tool == .stamp ? mark.style.stamp.color.color : mark.style.ink.color
        if mark.style.ink.rgb == 0xFFFFFF && mark.tool == .text { view.backgroundColor = .darkGray }
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = CGSize(width: 4, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: 200_000, height: 200_000)
        view.string = mark.text
        view.wantsLayer = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.systemBlue.cgColor
        view.layer?.cornerRadius = 3
        view.setAccessibilityLabel(view.singleLine ? String(localized: "Stamp label", bundle: .sketto) : String(localized: "Annotation text", bundle: .sketto))
        view.onEnd = { [weak self] commit in self?.endTyping(commit: commit) }
        view.onResize = { [weak self] in self?.placeInline() }
        inline = view
        editor.selection = []
        addSubview(view)
        editor.update()
        placeInline()
        window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (mark.text as NSString).length, length: 0))
        needsDisplay = true
    }

    func placeInline() {
        guard let text = inline, let m = editingMark else { return }
        let font = m.tool == .stamp ? m.stampFont : m.style.font
        let size = max(10, font.pointSize * zoom)
        if text.font?.pointSize != size {
            text.font = NSFont(name: font.fontName, size: size) ?? .systemFont(ofSize: size, weight: .bold)
        }
        let s = (text.string + " ") as NSString
        let used = s.boundingRect(with: CGSize(width: 200_000, height: 200_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: text.font ?? .systemFont(ofSize: size)])
        var start = point(m.start) - CGPoint(x: 4, y: 4)
        if m.tool == .stamp { start.x += m.stampRadius * zoom; start.y -= size * 0.6 }
        let width = min(bounds.width, max(96, ceil(used.width + 20)))
        let height = min(bounds.height, max(ceil(size * 1.4) + 8, ceil(used.height + 12)))
        start.x = max(0, min(bounds.width - width, start.x))
        start.y = max(0, min(bounds.height - height, start.y))
        text.frame = CGRect(origin: start, size: CGSize(width: width, height: height))
        scrollToVisible(text.frame)
    }

    func endTyping(commit: Bool = true) {
        guard let view = inline, var m = editingMark else { return }
        inline = nil
        editingMark = nil
        if window?.firstResponder === view { window?.makeFirstResponder(self) }
        view.removeFromSuperview()
        if commit {
            let before = editor.document
            m.text = view.singleLine ? view.string.components(separatedBy: .newlines).joined(separator: " ") : view.string
            let empty = m.tool == .text && m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if let index = editor.marks.firstIndex(where: { $0.id == m.id }) {
                if empty { editor.marks.remove(at: index) }
                else { editor.marks[index] = m }
            } else if !empty { editor.marks.append(m) }
            editor.selection = empty ? [] : [m.id]
            editor.finish(before, m.tool == .text ? String(localized: "Text", bundle: .sketto) : String(localized: "Label", bundle: .sketto))
        } else { editor.update() }
    }
}
