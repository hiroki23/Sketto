import AppKit

extension CanvasView {
    private func location(_ event: NSEvent) -> CGPoint {
        pixel(convert(event.locationInWindow, from: nil))
    }

    private func expansionHandle(at point: CGPoint) -> Int? {
        guard editor.selection.isEmpty, imageRect.width > 40, imageRect.height > 40 else { return nil }
        return imageRect.handles.indices.dropFirst(4).first {
            let p = imageRect.handles[$0]
            return (point - (p + (p - imageRect.center).unit * 10)).length < 8
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard gesture == nil, editor.crop == nil else { return }
        _ = dismissPalette?(true)
        endTyping()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let p = pixel(point)
        guard editor.page.size.rect.contains(p) else { return }
        // Prefer visible strokes before falling back to an unfilled shape's interior.
        let mark = editor.hit(p, zoom: zoom) ?? editor.marks.reversed().first {
            $0.tool.isBox && $0.path.contains(p.rotated(-$0.rotation, around: $0.bounds.center))
        }
        guard let mark else { return }
        editor.selection = [mark.id]
        editor.update()
        onContext?(mark, point)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        if dismissPalette?(false) == true { return }
        endTyping()
        window?.makeFirstResponder(self)
        let viewPoint = convert(event.locationInWindow, from: nil)
        origin = pixel(viewPoint)
        initial = editor.document
        gesture = nil
        let shift = event.modifierFlags.contains(.shift)
        let drawOver = event.modifierFlags.contains(.command) && editor.tool != .select
        let tolerance = 8 / zoom
        if holdingSpace {
            gesture = .pan(visibleRect.origin)
            origin = event.locationInWindow
            return
        }
        if let crop = editor.crop {
            if event.clickCount == 2 && crop.contains(origin) { editor.applyCrop(); return }
            let handle = crop.handles.firstIndex { ($0 - origin).length < tolerance }
            if let handle { gesture = .crop(crop, handle) }
            else if crop != editor.page.size.rect && crop.contains(origin) { gesture = .crop(crop, -1) }
            else { gesture = .crop(crop, -2) }
            return
        }
        if let index = expansionHandle(at: viewPoint) {
            gesture = .expand(index)
            return
        }
        if let mark = editor.single, !drawOver, let index = mark.handles(at: zoom).firstIndex(where: { ($0 - origin).length < tolerance }) {
            gesture = .handle(index, mark)
            return
        }
        guard editor.page.size.rect.contains(origin) else {
            editor.selection.removeAll()
            editor.update()
            return
        }
        if !drawOver, let mark = editor.hit(origin, zoom: zoom),
           shift || !editor.tool.isMask || mark.tool == editor.tool {
            if event.clickCount >= 2 && (mark.tool == .text || mark.tool == .stamp) {
                type(on: mark)
                return
            }
            if shift {
                if editor.selection.contains(mark.id) { editor.selection.remove(mark.id) }
                else { editor.selection.insert(mark.id) }
            } else if !editor.selection.contains(mark.id) {
                editor.selection = [mark.id]
            }
            if editor.selection.contains(mark.id) { gesture = .move(editor.selection) }
        } else if editor.tool == .select {
            if !shift { editor.selection.removeAll() }
            gesture = .marquee(editor.selection)
        } else {
            editor.selection.removeAll()
            let mark = editor.start(origin)
            if mark.tool == .text { type(on: mark); return }
            gesture = .draw(mark)
            if mark.tool == .stamp { draft = mark }
        }
        editor.update()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture, let before = initial else { return }
        if case .pan(let start) = gesture {
            let d = event.locationInWindow - origin
            scrollTo(start + CGPoint(x: -d.x, y: d.y))
            return
        }
        let point = location(event)
        let delta = point - origin
        let constrained = event.modifierFlags.contains(.shift)
        let limit = editor.page.size.rect
        switch gesture {
        case .draw(var m):
            var end = point.clamped(to: limit)
            if constrained && (m.tool.hasEnds || m.tool.isBox || m.tool.isSketch || m.tool.isMask) {
                end = end.snapped(from: origin, square: m.tool.isBox || m.tool.isMask)
            }
            if m.tool.isSketch {
                if constrained { m.points = [origin, end] }
                else {
                    m.points = draft?.points ?? [origin]
                    if let last = m.points.last, (last - end).length * zoom > 0.6 { m.points.append(end) }
                }
            }
            m.end = end
            if m.tool == .arrow && event.modifierFlags.contains(.option) {
                m.start = end
                m.end = origin
            }
            draft = m
        case .move(let ids):
            var marks = before.page.marks
            var d = delta
            if constrained {
                if abs(d.x) > abs(d.y) { d.y = 0 } else { d.x = 0 }
            }
            for i in marks.indices where ids.contains(marks[i].id) { marks[i].move(by: d) }
            editor.marks = marks
        case .handle(let idx, var m):
            guard let i = editor.marks.firstIndex(where: { $0.id == m.id }) else { return }
            m.adjust(handle: idx, to: point, constrained: constrained)
            editor.marks[i] = m
        case .marquee(let ids):
            let b = CGRect(between: origin, and: point)
            marquee = b
            editor.selection = ids.union(editor.marks.filter { b.intersects($0.outerBounds) }.map(\.id))
        case .crop(let crop, let index):
            let b: CGRect
            if index == -1 {
                let valid = CGRect(x: 0, y: 0, width: limit.width - crop.width, height: limit.height - crop.height)
                b = CGRect(origin: (crop.origin + delta).clamped(to: valid), size: crop.size)
            } else if index == -2 {
                let end = constrained ? point.snapped(from: origin, square: true) : point
                b = CGRect(between: origin, and: end)
            } else {
                b = crop.movingHandle(index, to: point)
            }
            let clipped = b.integral.intersection(limit)
            if clipped.width >= 1, clipped.height >= 1 { editor.crop = clipped }
            editor.update()
        case .expand(let index):
            expansion = limit.union(limit.movingHandle(index, to: point)).integral
        case .pan: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            resetGesture()
            if editor.marks.isEmpty { editor.update() }
        }
        guard let gesture, let before = initial else { return }
        switch gesture {
        case .draw(let start):
            let mark = draft ?? start
            if mark.tool.isSketch || mark.tool == .stamp || (mark.end - mark.start).length * zoom >= 2 {
                if (mark.tool.isBox || mark.tool.isMask) && (mark.bounds.width < 1 || mark.bounds.height < 1) { return }
                editor.marks.append(mark)
                editor.selection = [mark.id]
                editor.finish(before, mark.tool.title)
            }
        case .move: editor.finish(before, String(localized: "Move", bundle: .sketto))
        case .handle: editor.finish(before, String(localized: "Resize or Move", bundle: .sketto))
        case .expand(let index):
            let limit = editor.page.size.rect
            let d = (limit.handles[index] - limit.center).unit
            let newArea = expansion ?? limit.movingHandle(index, to: limit.handles[index] + d * 50)
            editor.edit(String(localized: "Expand Canvas", bundle: .sketto)) { try $0.page.expand(newArea) }
        case .marquee, .crop: editor.update()
        case .pan: break
        }
    }

    func resetGesture() {
        gesture = nil
        initial = nil
        draft = nil
        expansion = nil
        marquee = nil
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if gesture != nil && ![49, 53].contains(event.keyCode) { return }
        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)
        let step: CGFloat = command ? 50 : (shift ? 10 : 1)
        switch event.keyCode {
        case 49:
            holdingSpace = true
            window?.invalidateCursorRects(for: self)
        case 53:
            _ = dismissPalette?(true)
            if let initial, gesture != nil {
                editor.document = initial
                resetGesture()
            } else if editor.crop != nil { editor.cancelCrop() }
            else { editor.selection.removeAll() }
            editor.update()
        case 51, 117: editor.removeSelection()
        case 36, 76:
            if editor.crop != nil { editor.applyCrop() }
            else if let mark = editor.single, mark.tool == .stamp || mark.tool == .text { type(on: mark) }
        case 123...126:
            let d = [CGPoint(x: -step, y: 0), CGPoint(x: step, y: 0),
                     CGPoint(x: 0, y: step), CGPoint(x: 0, y: -step)][Int(event.keyCode) - 123]
            if editor.selection.isEmpty { scrollTo(visibleRect.origin + d * 20) }
            else { editor.nudge(d) }
        default:
            if !command, event.modifierFlags.intersection([.control, .option]).isEmpty,
               let key = event.charactersIgnoringModifiers?.precomposedStringWithCompatibilityMapping.lowercased(),
               key == "n" || Tool.allCases.contains(where: { $0.key == key }) {
                _ = dismissPalette?(true)
                if let tool = Tool.allCases.first(where: { $0.key == key }) { editor.select(tool) }
                else { editor.selectSteps() }
            } else if let mark = editor.single, mark.tool == .stamp, !command,
                      let s = event.characters, !s.isEmpty, !s.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
                type(on: mark)
                inline?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
            } else { super.keyDown(with: event) }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { holdingSpace = false; window?.invalidateCursorRects(for: self) }
        else { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        holdingSpace = false
        return super.resignFirstResponder()
    }
}
