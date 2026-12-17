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

    init() throws {
        _ = NSApplication.shared
        editor = Editor(Document(try Sheet.blank()))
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
