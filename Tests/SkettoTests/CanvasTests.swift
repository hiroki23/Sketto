import AppKit
import Testing
@testable import Sketto

/// Exercise the real flipped canvas in a private, unordered test window.
/// Events are passed directly to the view without posting to the Window Server.
@MainActor
private final class CanvasFixture {
    let editor: Editor
    let space: Workspace
    let window: NSWindow
    var canvas: CanvasView { space.canvas }

    init(defaults: UserDefaults = .standard) throws {
        _ = NSApplication.shared
        editor = Editor(Document(try Sheet.blank()), defaults: defaults)
        space = Workspace(editor: editor, isNew: true)
        window = NSWindow(contentRect: space.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = space
        editor.onChange = { [weak space] in space?.refresh() }
        space.refresh()
        space.layoutSubtreeIfNeeded()
        canvas.adjustSize(.fit)
    }

    func mouse(_ kind: NSEvent.EventType, _ point: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) throws {
        let location = canvas.convert(canvas.point(point), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: flags,
            timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        switch kind {
        case .rightMouseDown: canvas.rightMouseDown(with: event)
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseDragged: canvas.mouseDragged(with: event)
        case .leftMouseUp: canvas.mouseUp(with: event)
        default: Issue.record("Unrecognized event")
        }
    }

    func drag(_ from: CGPoint, _ to: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
        try mouse(.leftMouseDown, from, flags: flags)
        try mouse(.leftMouseDragged, to, flags: flags)
        try mouse(.leftMouseUp, to, flags: flags)
    }

    func click(_ p: CGPoint, count: Int = 1) throws {
        try mouse(.leftMouseDown, p, clicks: count)
        try mouse(.leftMouseUp, p, clicks: count)
    }

    func key(_ code: UInt16) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code))
        canvas.keyDown(with: event)
    }
}

@Test @MainActor func canvasDimensionsSurviveFieldFocus() throws {
    _ = NSApplication.shared
    let size = CGSize(width: 1000, height: 680)
    let panel = SizePanel(size: size, newFile: true)
    panel.alert.layout()
    let window = panel.alert.window
    let width = try #require(window.initialFirstResponder as? NSTextField)
    #expect(window.makeFirstResponder(width))
    #expect(panel.targetSize == size)
    #expect(window.makeFirstResponder(nil))
    #expect(try Sheet.blank(size: panel.targetSize).size == size)

    for (input, expected) in [("1", 1), ("１２８０", 1280), (1000.formatted(), 1000), ("1,2x", 0), ("", 0)] {
        width.stringValue = input
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: width))
        #expect(panel.targetSize.width == CGFloat(expected))
        #expect(panel.alert.buttons[0].isEnabled == (expected > 0))
    }
}

@Test @MainActor func resizeDimensionsKeepFourDigitsAfterScaling() throws {
    _ = NSApplication.shared
    let panel = SizePanel(size: CGSize(width: 1920, height: 1080))
    panel.alert.layout()
    let view = try #require(panel.alert.accessoryView)
    let inputs = view.subviews.compactMap { $0 as? NSTextField }.filter { $0.isEditable }
    let width = try #require(inputs.first)
    let height = try #require(inputs.last)
    let window = panel.alert.window
    #expect(window.makeFirstResponder(width))
    #expect(window.makeFirstResponder(height))
    #expect(panel.targetSize == CGSize(width: 1920, height: 1080))
    height.stringValue = "1440"
    panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: height))
    #expect(window.makeFirstResponder(width))
    #expect(panel.targetSize == CGSize(width: 2560, height: 1440))

    let slider = try #require(view.subviews.compactMap { $0 as? NSSlider }.first)
    slider.integerValue = 150
    #expect(slider.sendAction(slider.action, to: slider.target))
    #expect(window.makeFirstResponder(height))
    #expect(panel.targetSize == CGSize(width: 2880, height: 1620))
}

@Test @MainActor func firstDragAndUndoOnFittedCanvas() throws {
    let f = try CanvasFixture()
    defer { f.window.close() }
    #expect(f.canvas.zoom > 0 && f.canvas.zoom < 1)
    #expect(!f.space.welcome.isHidden)
    let origin = CGPoint(x: 100, y: 100)
    let target = CGPoint(x: 540, y: 105)
    try f.click(origin)
    #expect(!f.space.welcome.isHidden)
    try f.mouse(.leftMouseDown, origin)
    #expect(f.space.welcome.isHidden)
    try f.mouse(.leftMouseDragged, target, flags: [.option, .shift])
    try f.mouse(.leftMouseUp, target, flags: [.option, .shift])
    let arrow = try #require(f.editor.single)
    #expect(arrow.tool == .arrow)
    #expect((arrow.end - origin).length < 1)
    #expect(arrow.start.x > 530 && arrow.start.y == arrow.end.y)
    try f.drag(CGPoint(x: 280, y: 100), CGPoint(x: 280, y: 230), flags: .command)
    #expect(f.editor.marks.count == 2)
    f.editor.restore(undo: true)
    #expect(f.editor.marks == [arrow])
    f.editor.restore(undo: true)
    #expect(f.editor.marks.isEmpty && !f.editor.timeline.dirty)
    #expect(!f.space.welcome.isHidden)
}

@Test @MainActor func editMultilineUnicodeTextAndCoverItWithoutMovingIt() throws {
    let f = try CanvasFixture()
    defer { f.window.close() }
    f.space.tools.choose(.text)
    try f.click(CGPoint(x: 160, y: 150))
    let input = try #require(f.canvas.inline)
    #expect(f.space.welcome.isHidden)
    input.string = "Test ✓\nSecond line"
    f.canvas.endTyping()
    let original = try #require(f.editor.single)
    #expect(original.text == "Test ✓\nSecond line")
    try f.click(original.bounds.center, count: 2)
    let second = try #require(f.canvas.inline)
    second.string = "Check here"
    f.canvas.endTyping()
    let edited = try #require(f.editor.single)
    #expect(edited.id == original.id && edited.text == "Check here")
    f.editor.select(.mosaic)
    try f.drag(edited.bounds.center, edited.bounds.corners[2] + CGPoint(x: 18, y: 20))
    #expect(f.editor.marks.first == edited)
    #expect(f.editor.single?.tool == .mosaic)
    f.editor.restore(undo: true)
    #expect(f.editor.marks == [edited])
    f.editor.restore(undo: true)
    #expect(f.editor.marks == [original])
}

@Test @MainActor func toolbarSharesOneSizeAndColorAcrossToolsAndRelaunches() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(12, forKey: "size.pen")
    defaults.set(1, forKey: "size.rectangle")
    var legacy = Paint()
    legacy.width = 20
    legacy.ink = Ink(0x0055AA)
    defaults.set(try JSONEncoder().encode(legacy), forKey: "paint")
    let doc = Document(try Sheet.blank())
    let editor = Editor(doc, defaults: defaults)
    #expect(editor.sizeLevel == 2 && editor.style.ink == legacy.ink)
    let secondWindow = Editor(doc, defaults: defaults)
    editor.select(.pen)
    editor.setSize(1)
    editor.setStyle { $0.ink = Ink.palette[4] }
    editor.setTextOutline(false)
    #expect(!editor.timeline.dirty)
    for session in [editor, secondWindow, Editor(doc, defaults: defaults)] {
        for tool in Tool.allCases {
            session.select(tool)
            guard let sizes = tool.sizes else {
                #expect(!session.canSetSize)
                continue
            }
            let mark = session.start(.zero)
            #expect(mark.style.width == sizes.width(at: 1))
            #expect(mark.style.ink == Ink.palette[4])
            if tool == .text { #expect(!mark.style.outline && mark.style.fontSize == 24) }
            if tool == .highlighter { #expect(abs(mark.stroke - 12) < 0.001) }
            if tool == .pen { #expect(mark.stroke == 4) }
        }
    }
}

@Test @MainActor func allSizeLevelsMatchTheNewMarkAndPalette() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let editor = Editor(Document(try Sheet.blank()), defaults: defaults)
    let middle: [Tool: Int] = [
        .arrow: 9, .line: 6, .rectangle: 5, .rounded: 5, .ellipse: 5,
        .pen: 6, .highlighter: 20, .text: 32, .stamp: 48, .mosaic: 18
    ]
    #expect(editor.sizeLevel == 2)
    for tool in Tool.allCases {
        editor.select(tool)
        guard let sizes = tool.sizes else {
            #expect(middle[tool] == nil && !editor.canSetSize)
            continue
        }
        #expect(sizes.pixels.count == ToolSizes.labels.count)
        #expect(sizes.pixels[2] == middle[tool])
        var last: CGFloat = 0
        for level in sizes.pixels.indices {
            editor.setSize(level)
            let mark = editor.start(.zero)
            let actual: CGFloat
            switch tool {
            case .text: actual = mark.style.fontSize
            case .stamp: actual = 2 * mark.stampRadius
            case .mosaic: actual = ToolSizes.mosaic.size(for: mark.style.lineWidth).rounded()
            default: actual = mark.stroke
            }
            #expect(actual > last && abs(actual - CGFloat(sizes.pixels[level])) < 0.001)
            #expect(sizes.closestLevel(to: mark.style.width) == level)
            let menu = ToolPalette(editor: editor, scope: .size)
            #expect(menu.levels.map(\.active) == sizes.pixels.indices.map { $0 == level })
            if tool.isBox || tool.hasEnds || tool == .pen {
                #expect(menu.levels[level].strokeSample == actual)
            }
            last = actual
        }
    }
}

@Test @MainActor func toolIconsAndVariantsFollowDrawingInk() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let f = try CanvasFixture(defaults: defaults)
    defer { f.window.close() }
    let tools = f.space.tools
    let buttons = tools.subviews.compactMap { $0 as? GlyphButton }
    let blue = Ink.palette[6]
    let custom = Ink(0x306A42)
    for group in [Tool.arrow, .rectangle, .pen, .text] {
        tools.choose(group)
        let palette = try #require(f.space.subviews.last as? ToolPalette)
        let icon = try #require(buttons.first { $0.active && $0.glyph == group.symbol })
        for ink in [blue, custom] {
            f.editor.setStyle { $0.ink = ink }
            #expect(icon.tint == ink.color)
            #expect(!palette.variants.isEmpty && palette.variants.allSatisfy { $0.tint == ink.color })
        }
        if group != .text {
            let variant = try #require(palette.variants.last)
            variant.performClick(nil)
            #expect(f.editor.tool != group)
            #expect(icon.tint == custom.color && icon.glyph == f.editor.tool.symbol)
        }
        tools.hide()
        f.editor.select(.select)
        #expect(icon.tint == nil)
    }
    tools.choose(.stamp)
    let stamps = try #require(f.space.subviews.last as? ToolPalette)
    #expect(stamps.variants.compactMap(\.tint) == Stamp.allCases.map { $0.color.color })
    tools.choose(.mosaic)
    let masks = try #require(f.space.subviews.last as? ToolPalette)
    #expect(masks.variants.allSatisfy { $0.tint == nil })
    for tool in [Tool.mosaic, .redact, .crop, .select] {
        f.editor.select(tool)
        let icon = try #require(buttons.first { $0.active && $0.glyph == tool.symbol })
        #expect(icon.tint == nil)
    }
    #expect(!f.editor.timeline.dirty)
}

@Test @MainActor func separateToolbarControlsLeaveExistingMarksAlone() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let f = try CanvasFixture(defaults: defaults)
    defer { f.window.close() }
    let tools = f.space.tools
    func palette() throws -> ToolPalette { try #require(f.space.subviews.last as? ToolPalette) }
    tools.choose(.text)
    let text = try palette()
    #expect(text.levels.isEmpty)
    #expect(text.variants.map(\.textSample) == [.style(outlined: true), .style(outlined: false)])
    #expect(tools.size.textSample == .size)
    text.variants[1].performClick(nil)
    #expect(!f.editor.style.outline)
    #expect(tools.size.textSample == .size)
    tools.showSizes()
    let textSizes = try palette()
    #expect(textSizes.levels.count == 5 && textSizes.levels.allSatisfy { $0.textSample == .size })
    tools.choose(.rectangle)
    let shapes = try palette()
    #expect(shapes.variants.count == 3)
    shapes.variants[2].performClick(nil)
    #expect(f.editor.tool == .ellipse)
    tools.choose(.pen)
    let pens = try palette()
    pens.variants[1].performClick(nil)
    #expect(f.editor.tool == .highlighter)
    pens.variants[0].performClick(nil)
    #expect(tools.color.marker && tools.size.marker)
    tools.size.performClick(nil)
    let sizes = try palette()
    #expect(sizes.levels.count == 5 && sizes.colors.isEmpty)
    sizes.levels[0].performClick(nil)
    #expect(sizes.superview == nil && !f.editor.timeline.dirty)
    try f.drag(CGPoint(x: 410, y: 100), CGPoint(x: 740, y: 102), flags: .shift)
    let mark = try #require(f.editor.single)
    #expect(mark.tool == .pen && mark.points.count == 2 && mark.stroke == 2)
    tools.color.performClick(nil)
    let colors = try palette()
    #expect(colors.levels.isEmpty)
    colors.colors[3].performClick(nil)
    tools.size.performClick(nil)
    try palette().levels[3].performClick(nil)
    #expect(f.editor.single == mark)
    #expect(f.editor.start(.zero).stroke == 10 && f.editor.style.ink == Ink.palette[6])
    f.editor.restore(undo: true)
    #expect(f.editor.marks.isEmpty)
}

@Test @MainActor func selectionButtonEditsOneMarkAndKeepsTheCanvasInteractive() throws {
    let f = try CanvasFixture()
    defer { f.window.close() }
    let button = f.canvas.selectionButton
    #expect(button.isHidden)
    f.editor.select(.rectangle)
    let origin = CGPoint(x: 150, y: 200)
    try f.drag(origin, CGPoint(x: 530, y: 370))
    let box = try #require(f.editor.single)
    #expect(!button.isHidden && button.frame.minX > f.canvas.rect(box.outerBounds).maxX)
    #expect(abs(button.frame.midY - f.canvas.rect(box.bounds).maxY) <= 0.5)
    #expect(button.toolTip == String(localized: "Edit (right-click)", bundle: .sketto))
    let parent = try #require(f.space.superview)
    let center = button.convert(button.bounds.center, to: parent)
    #expect(f.space.hitTest(center) === button)
    let defaultStyle = f.editor.style
    button.performClick(nil)
    let menu = try #require(f.space.subviews.last as? ToolPalette)
    #expect(menu.scope == .mark(box.id) && button.menuOpen)
    #expect(!menu.frame.intersects(button.convert(button.bounds, to: f.space)))
    #expect(f.window.firstResponder === f.canvas)
    menu.variants[1].performClick(nil)
    menu.levels[4].performClick(nil)
    #expect(f.editor.single?.tool == .rounded && f.editor.single?.stroke == 12)
    #expect(f.editor.single?.effectiveCornerRadius == 18)
    #expect(abs(button.frame.midY - f.canvas.rect(box.bounds).maxY) <= 0.5)
    #expect(f.editor.style == defaultStyle)
    button.performClick(nil)
    #expect(menu.superview == nil && !button.menuOpen)
    #expect(f.editor.marks.count == 1 && f.editor.single?.id == box.id)

    try f.mouse(.leftMouseDown, origin)
    try f.mouse(.leftMouseDragged, CGPoint(x: 60, y: 90))
    #expect(button.isHidden)
    try f.mouse(.leftMouseUp, CGPoint(x: 60, y: 90))
    #expect(!button.isHidden && f.editor.single?.bounds != box.bounds)
    f.editor.select(.text)
    #expect(button.isHidden)
    let text = f.editor.start(origin)
    f.canvas.type(on: text)
    #expect(button.isHidden)
    f.canvas.endTyping(commit: false)
    f.editor.marks.append(text)
    f.editor.selection = [box.id, text.id]
    f.editor.update()
    #expect(button.isHidden)
    f.editor.select(.crop)
    #expect(button.isHidden)
}

@Test @MainActor func selectionButtonAvoidsTheLowerRightViewportCorner() {
    let button = SelectionButton()
    let viewport = CGRect(x: 80, y: 60, width: 460, height: 300)
    let box = CGRect(x: 270, y: 240, width: 266, height: 116)
    button.place(by: box, handles: box.handles, in: viewport)
    #expect(!button.isHidden && viewport.contains(button.frame))
    #expect(button.frame.maxX < box.minX && button.frame.midY > box.midY)
    let oversized = viewport.outset(120)
    button.place(by: oversized, handles: oversized.handles, in: viewport)
    #expect(!button.isHidden && viewport.contains(button.frame))
    #expect(button.frame.midX > viewport.midX && button.frame.midY > viewport.midY)
}

@Test @MainActor func selectionButtonStaysClearOfHandlesAndFollowsZoomAndScroll() throws {
    let f = try CanvasFixture()
    defer { f.window.close() }
    let canvas = f.canvas
    let button = canvas.selectionButton
    func check() throws {
        let mark = try #require(f.editor.single)
        #expect(!button.isHidden && canvas.visibleRect.contains(button.frame))
        for handle in mark.handles(at: canvas.zoom) {
            #expect(!button.frame.outset(8).contains(canvas.point(handle)))
        }
        button.performClick(nil)
        let menu = try #require(f.space.subviews.last as? ToolPalette)
        #expect(f.space.bounds.contains(menu.frame))
        #expect(!menu.frame.intersects(button.convert(button.bounds, to: f.space)))
        f.space.tools.hide()
    }
    f.editor.select(.rectangle)
    canvas.adjustSize(.width)
    try f.drag(CGPoint(x: 670, y: 215), CGPoint(x: 999, y: 415))
    try check()
    let box = try #require(f.editor.single)
    #expect(button.frame.minY > canvas.rect(box.outerBounds).maxY)
    #expect(abs(button.frame.maxX - canvas.rect(box.outerBounds).maxX) <= 0.5)
    canvas.adjustSize(.manual(2))
    canvas.scrollTo(.zero)
    #expect(button.isHidden)
    canvas.scrollTo(CGPoint(x: 1150, y: 340))
    try check()
    canvas.scrollTo(CGPoint(x: 860, y: 380))
    try check()
    canvas.adjustSize(.fit)
    for tool in [Tool.arrow, .line, .stamp, .text, .ellipse, .mosaic, .redact, .pen, .highlighter] {
        f.editor.select(tool)
        var mark = f.editor.start(CGPoint(x: 435, y: 180))
        mark.end = CGPoint(x: 635, y: 315)
        if tool.isSketch { mark.points = [mark.start, mark.end] }
        if tool.isBox { mark.rotation = .pi / 6 }
        if tool == .text { mark.text = "Example" }
        f.editor.marks = [mark]
        f.editor.selection = [mark.id]
        f.editor.update()
        try check()
    }
    f.editor.removeSelection()
    #expect(button.isHidden)
}

@Test @MainActor func contextEditsOnlyTheHitMarkAndSupportsHistory() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let f = try CanvasFixture(defaults: defaults)
    defer { f.window.close() }
    f.editor.select(.rectangle)
    try f.drag(CGPoint(x: 690, y: 300), CGPoint(x: 967, y: 600))
    let original = try #require(f.editor.single)
    f.editor.select(.pen)
    try f.drag(CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 100))
    let other = try #require(f.editor.single)
    let style = f.editor.style
    f.editor.selection = [other.id, original.id]
    try f.mouse(.rightMouseDown, original.bounds.center)
    let palette = try #require(f.space.subviews.last as? ToolPalette)
    #expect(palette.scope == .mark(original.id))
    #expect(f.space.bounds.contains(palette.frame))
    #expect(f.editor.single == original)
    palette.variants[2].performClick(nil)
    palette.levels[3].performClick(nil)
    palette.colors[3].performClick(nil)
    let changed = try #require(f.editor.single)
    #expect(changed.tool == .ellipse && changed.bounds == original.bounds)
    #expect(changed.stroke == 8 && changed.style.ink == Ink.palette[6])
    #expect(palette.variants.allSatisfy { $0.tint == changed.style.ink.color })
    let pen = try #require(f.space.tools.subviews.compactMap { $0 as? GlyphButton }.first { $0.glyph == Tool.pen.symbol })
    #expect(pen.tint == style.ink.color)
    #expect(f.editor.marks == [changed, other])
    #expect(f.editor.tool == .pen && f.editor.shape == .rectangle)
    #expect(f.editor.style == style && f.space.tools.color.swatch == style.ink)
    let reopenedEditor = Editor(f.editor.document, defaults: defaults)
    #expect(reopenedEditor.styleForNewMark(.pen) == style)
    #expect(reopenedEditor.styleForNewMark(.rectangle) == original.style)
    try f.key(53)
    #expect(palette.superview == nil && f.editor.selection.isEmpty)
    try f.mouse(.leftMouseDown, changed.bounds.center, flags: .control)
    try f.mouse(.leftMouseUp, changed.bounds.center, flags: .control)
    let reopened = try #require(f.space.subviews.last as? ToolPalette)
    #expect(reopened.levels[3].active && reopened.colors[3].active && reopened.variants[2].active)
    func action(_ name: String) throws {
        let button = try #require(reopened.subviews.compactMap { $0 as? GlyphButton }.first { $0.glyph == name })
        button.performClick(nil)
    }
    try action("plus.square.on.square")
    #expect(f.editor.marks.count == 3 && f.editor.single?.id != changed.id)
    f.editor.restore(undo: true)
    try f.mouse(.rightMouseDown, changed.bounds.center)
    let again = try #require(f.space.subviews.last as? ToolPalette)
    let trash = try #require(again.subviews.compactMap { $0 as? GlyphButton }.first { $0.glyph == "trash" })
    trash.performClick(nil)
    #expect(f.editor.marks == [other] && again.superview == nil)
    for _ in 0..<4 { f.editor.restore(undo: true) }
    #expect(f.editor.marks == [original, other])
    f.editor.restore(undo: false)
    #expect(f.editor.marks.first?.tool == .ellipse)
}

@Test @MainActor func contextVariantsPreserveGeometryAndUseCompatibleOptions() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let f = try CanvasFixture(defaults: defaults)
    defer { f.window.close() }
    let a = CGPoint(x: 95, y: 95), b = CGPoint(x: 325, y: 200)
    func open(_ tool: Tool) throws -> ToolPalette {
        var m = Mark(tool, f.editor.styleForNewMark(tool), at: a, to: b)
        if m.tool == .text { m.text = "Example" }
        if m.tool.isSketch { m.points = [a, b] }
        f.editor.marks = [m]
        try f.mouse(.rightMouseDown, a + CGPoint(x: 1, y: 1))
        return try #require(f.space.subviews.last as? ToolPalette)
    }
    let arrow = try open(.arrow)
    arrow.variants[1].performClick(nil)
    let two = try #require(f.editor.single)
    #expect(two.style.doubleHeaded == true && f.editor.style.doubleHeaded == nil)
    #expect(two.arrowPath.contains(a + (b - a).unit * 10))
    #expect(try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(two)) == two)
    arrow.variants[2].performClick(nil)
    #expect(f.editor.single?.tool == .line && f.editor.single?.start == a && f.editor.single?.end == b)
    #expect(f.editor.single?.stroke == 6 && arrow.levels[2].active)
    arrow.variants[0].performClick(nil)
    #expect(f.editor.single?.stroke == 9 && arrow.levels[2].active)
    arrow.levels[4].performClick(nil)
    arrow.variants[2].performClick(nil)
    #expect(f.editor.single?.stroke == 16 && arrow.levels[4].active)
    arrow.colors[2].performClick(nil)
    #expect(arrow.variants.allSatisfy { $0.tint == Ink.palette[4].color })
    let pen = try open(.pen)
    pen.variants[1].performClick(nil)
    #expect(f.editor.single?.tool == .highlighter && f.editor.single?.points == [a, b])
    #expect(pen.levels[2].active && f.editor.single?.stroke == 20)
    pen.variants[0].performClick(nil)
    #expect(pen.levels[2].active && f.editor.single?.stroke == 6)
    pen.colors[3].performClick(nil)
    #expect(pen.variants.allSatisfy { $0.tint == Ink.palette[6].color })
    let text = try open(.text)
    #expect(text.variants.map(\.textSample) == [.style(outlined: true), .style(outlined: false)])
    #expect(text.variants.map(\.active) == [true, false])
    #expect(text.levels.count == 5 && text.levels.allSatisfy { $0.textSample == .size })
    let sizes = text.levels.map(\.pointSize)
    text.variants[1].performClick(nil)
    #expect(f.editor.single?.style.outline == false && f.editor.styleForNewMark(.text).outline)
    #expect(text.variants.map(\.active) == [false, true])
    #expect(text.levels.map(\.pointSize) == sizes && text.levels.allSatisfy { $0.textSample == .size })
    text.variants[0].performClick(nil)
    #expect(f.editor.single?.style.outline == true && text.variants[0].active)
    let shared = f.editor.styleForNewMark(.text).ink
    text.colors[3].performClick(nil)
    #expect(text.variants.allSatisfy { $0.tint == Ink.palette[6].color })
    #expect(f.editor.single?.style.ink == Ink.palette[6])
    #expect(f.editor.styleForNewMark(.text).ink == shared)
    let stamp = try open(.stamp)
    stamp.variants[5].performClick(nil)
    stamp.colors[3].performClick(nil)
    #expect(f.editor.single?.stepNumber == 1 && f.editor.single?.style.stampColor == Ink.palette[6])
    let mask = try open(.mosaic)
    #expect(mask.colors.isEmpty && mask.levels.count == 5)
    mask.variants[1].performClick(nil)
    #expect(f.editor.single?.tool == .redact && mask.levels.isEmpty && mask.colors.isEmpty)
    f.editor.select(.stamp)
    let redaction = try #require(f.editor.marks.first)
    try f.mouse(.rightMouseDown, redaction.bounds.center)
    let menu = try #require(f.space.subviews.last as? ToolPalette)
    try f.click(CGPoint(x: 40, y: 480))
    #expect(menu.superview == nil && f.editor.marks == [redaction])
    try f.click(CGPoint(x: 40, y: 480))
    #expect(f.editor.marks.count == 2)
    let before = f.editor.marks
    try f.mouse(.rightMouseDown, redaction.bounds.center)
    f.editor.select(.crop)
    try f.mouse(.rightMouseDown, redaction.bounds.center)
    #expect(f.space.subviews.last as? ToolPalette == nil && f.editor.marks == before)
}

@Test @MainActor func cancelMoveAndCropAtManualZoom() throws {
    let f = try CanvasFixture()
    defer { f.window.close() }
    f.canvas.adjustSize(.manual(1.25))
    f.space.tools.choose(.rectangle)
    try f.drag(CGPoint(x: 200, y: 150), CGPoint(x: 600, y: 350))
    let rect = try #require(f.editor.single)
    #expect(rect.tool == .rectangle)
    try f.mouse(.leftMouseDown, CGPoint(x: 300, y: 150))
    try f.mouse(.leftMouseDragged, CGPoint(x: 350, y: 200))
    #expect(f.editor.marks != [rect])
    try f.key(53)
    try f.mouse(.leftMouseUp, CGPoint(x: 350, y: 200))
    #expect(f.editor.marks == [rect])
    f.editor.select(.crop)
    try f.drag(CGPoint(x: 100, y: 100), CGPoint(x: 780, y: 500))
    try f.key(36)
    #expect(f.editor.page.size == CGSize(width: 680, height: 400))
    #expect(f.editor.marks.first?.start == CGPoint(x: 100, y: 50))
    f.editor.restore(undo: true)
    #expect(f.editor.marks == [rect])
    #expect(f.editor.page.size == CGSize(width: 1000, height: 680))
}
