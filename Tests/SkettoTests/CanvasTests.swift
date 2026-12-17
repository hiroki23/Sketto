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

@Test @MainActor func sizesAreLocalToEachToolAndSurviveRelaunch() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    var legacy = Paint()
    legacy.width = 20
    legacy.ink = Ink(0x0055AA)
    defaults.set(try JSONEncoder().encode(legacy), forKey: "paint")
    let doc = Document(try Sheet.blank())
    let editor = Editor(doc, defaults: defaults)
    #expect(editor.start(.zero).stroke == 7)
    #expect(editor.start(.zero).style.ink == legacy.ink)
    let levels: [(Tool, Int, Int)] = [
        (.pen, 0, 1), (.highlighter, 3, 24), (.arrow, 3, 12), (.rectangle, 1, 2),
        (.rounded, 4, 12), (.ellipse, 3, 7), (.line, 0, 1), (.text, 3, 32),
        (.stamp, 2, 40), (.mosaic, 1, 9)
    ]
    for (tool, level, _) in levels {
        editor.select(tool)
        editor.setSize(level)
    }
    editor.select(.text)
    editor.setTextOutline(false)
    #expect(!editor.timeline.dirty)
    let next = Editor(doc, defaults: defaults)
    for (tool, _, px) in levels {
        next.select(tool)
        let mark = next.start(.zero)
        let size: CGFloat
        switch tool {
        case .stamp: size = 2 * mark.stampRadius
        case .text:
            #expect(!mark.style.outline)
            size = mark.style.font.pointSize
        case .mosaic: size = ToolSizes.mosaic.size(for: mark.style.width)
        default: size = mark.stroke
        }
        #expect(abs(size - CGFloat(px)) < 0.001)
    }
    for tool in [Tool.crop, .redact, .select] {
        next.select(tool)
        #expect(!next.canSetSize)
    }
}

@Test @MainActor func colorFollowsToolChangesWhileSizesStayIndependent() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let doc = Document(try Sheet.blank())
    let editor = Editor(doc, defaults: defaults)
    let red = Ink(0xFF0000)
    let blue = Ink(0x0055AA)

    editor.select(.pen)
    editor.setSize(0)
    editor.setStyle { $0.ink = red }
    editor.select(.highlighter)
    #expect(editor.start(.zero).style.ink == red)
    editor.setSize(3)
    editor.setStyle { $0.ink = blue }

    for session in [editor, Editor(doc, defaults: defaults)] {
        for tool in [Tool.arrow, .text, .rectangle, .rounded, .ellipse, .line, .pen, .highlighter] {
            session.select(tool)
            let mark = session.start(.zero)
            #expect(mark.style.ink == blue)
            if tool == .pen { #expect(mark.stroke == 1) }
            if tool == .highlighter { #expect(abs(mark.stroke - 24) < 0.001) }
        }
    }
}

@Test @MainActor func paletteKeepsSubtoolsAndFirstStroke() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let f = try CanvasFixture(defaults: defaults)
    defer { f.window.close() }
    let tools = f.space.tools
    func palette() throws -> ToolPalette { try #require(f.space.subviews.last as? ToolPalette) }
    tools.choose(.text)
    let text = try palette()
    text.variants[1].performClick(nil)
    text.levels[3].performClick(nil)
    #expect(!f.editor.style.outline && f.editor.style.fontSize == 32)
    tools.choose(.rectangle)
    let shapes = try palette()
    #expect(shapes.variants.count == 4)
    shapes.variants[2].performClick(nil)
    shapes.levels[3].performClick(nil)
    #expect(f.editor.tool == .ellipse && f.editor.style.lineWidth == 7)
    shapes.variants[0].performClick(nil)
    #expect(f.editor.tool == .rectangle && f.editor.style.lineWidth == 4)
    tools.choose(.pen)
    let pens = try palette()
    #expect(pens.variants.count == 2)
    pens.variants[1].performClick(nil)
    pens.levels[3].performClick(nil)
    #expect(abs(f.editor.start(.zero).stroke - 24) < 0.001)
    pens.variants[0].performClick(nil)
    pens.levels[0].performClick(nil)
    #expect(pens.superview != nil && !f.editor.timeline.dirty)
    try f.drag(CGPoint(x: 410, y: 100), CGPoint(x: 740, y: 102), flags: .shift)
    let mark = try #require(f.editor.single)
    #expect(pens.superview == nil)
    #expect(mark.tool == .pen && mark.points.count == 2 && mark.stroke == 1)
    tools.choose(.pen)
    try palette().levels[2].performClick(nil)
    #expect(f.editor.single?.stroke == 4)
    f.editor.restore(undo: true)
    #expect(f.editor.marks == [mark])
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
