import AppKit
import Testing
@testable import Sketto

@Test func nativeCapturePositionsUseGlobalPointsAndRejectInvalidMetadata() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let pixels = CGSize(width: 640, height: 400)
    #expect(PinCapture.screenBounds(file, pixels: pixels) == nil)
    func writeBounds(_ values: [Double]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let result = data.withUnsafeBytes {
            setxattr(file.path, "com.apple.metadata:kMDItemScreenCaptureGlobalRect", $0.baseAddress, $0.count, 0, 0)
        }
        try #require(result == 0)
    }
    try writeBounds([0, 50, 320, 200])
    #expect(PinCapture.screenBounds(file, pixels: pixels) == CGRect(x: 0, y: 50, width: 320, height: 200))
    try writeBounds([-1280, -240, 640, 400])
    #expect(PinCapture.screenBounds(file, pixels: pixels) == CGRect(x: -1280, y: -240, width: 640, height: 400))
    for invalid in [[0.0, 20, 50], [0, 20, -5, 8], [0, 20, 100, 200], [Double.infinity, 5, 320, 200]] {
        try writeBounds(invalid)
        #expect(PinCapture.screenBounds(file, pixels: pixels) == nil)
    }
    #expect(PinCapture.centered(at: CGPoint(x: -150, y: 220), pixels: pixels, scale: 2)
            == CGRect(x: -310, y: 120, width: 320, height: 200))
}

@Test func pinPlacementUsesPointsAcrossDisplays() {
    let selection = CGRect(x: -1280, y: -240, width: 320, height: 200)
    var pin = PinPlacement.capture(selection, primaryTop: 900)
    let frame = CGRect(x: -1280, y: 940, width: 320, height: 200)
    #expect(pin.frame == frame)
    let screen = CGRect(x: -1600, y: 300, width: 1600, height: 1200)
    pin.zoom(by: 0.5, in: screen)
    #expect(pin.frame.size == CGSize(width: 160, height: 100))
    #expect(pin.frame.center == frame.center)
    let smaller = pin.frame
    pin.locked = true
    pin.zoom(by: 3, in: screen)
    #expect(pin.frame == smaller)
    pin.opacity = 0.4
    pin.fitImage(CGSize(width: 640, height: 400))
    #expect(pin.frame == smaller)
    pin.reset(in: screen)
    #expect(pin.frame == frame)
    #expect(!pin.locked && pin.opacity == 1)
    pin.fitImage(CGSize(width: 400, height: 640))
    #expect(pin.frame.center == frame.center)
    #expect(pin.frame.size == CGSize(width: 125, height: 200))
    let main = CGRect(x: 0, y: 50, width: 1300, height: 820)
    pin.constrain(to: main)
    #expect(main.contains(pin.frame))
    pin.zoom(by: 100, in: main)
    #expect(main.contains(pin.frame))
}

@Test func pastedPinsFitTheScreenAtBackingScale() {
    let screen = CGRect(x: 1400, y: -240, width: 1200, height: 800)
    let small = PinPlacement.centered(CGSize(width: 900, height: 480), in: screen, scale: 2)
    #expect(small.frame.size == CGSize(width: 450, height: 240))
    #expect(small.frame.center == screen.center)
    let large = PinPlacement.centered(CGSize(width: 5000, height: 4000), in: screen, scale: 2)
    #expect(large.frame.height == 560)
    #expect(screen.contains(large.frame))
}

@Test @MainActor func pinPanelRoutesMouseAndPreservesPixels() throws {
    _ = NSApplication.shared
    let image = try sampleSheet().rendered()
    let original = CGRect(x: 170, y: 210, width: 120, height: 72)
    var closes = 0
    let panel = PinPanel(image: image, title: "Test", placement: PinPlacement(frame: original)) {
        if case .close = $0 { closes += 1 }
    }
    defer { panel.hidePin(); panel.close() }
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.canBecomeMain && !panel.hidesOnDeactivate)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.level == .floating)
    func mouse(_ kind: NSEvent.EventType, _ location: CGPoint, count: Int = 1) throws {
        let event = try #require(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
            timestamp: 1, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1))
        let view = try #require(panel.contentView)
        switch kind {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: Issue.record("Unexpected event")
        }
    }
    let start = CGPoint(x: 10, y: 12)
    try mouse(.leftMouseDown, start)
    try mouse(.leftMouseDragged, start + CGPoint(x: 35, y: 10))
    #expect(abs(panel.alphaValue - 0.7) < 0.001)
    try mouse(.leftMouseUp, start)
    #expect(panel.alphaValue == 1)
    #expect(panel.frame.origin == original.origin + CGPoint(x: 35, y: 10))
    try mouse(.leftMouseDown, start, count: 2)
    #expect(closes == 1)
    panel.zoom(by: 0.5)
    #expect(panel.placement.frame.width == 60)
    #expect(panel.image === image)
    #expect(try Files.image(Files.encode(panel.image)).pixelSize == image.pixelSize)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowShortcutChoosesSpaceBeforeSelectionFinishes() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    let pixels = try sampleSheet().rendered()
    let first = try #require(app.pins.captureDestination(fromShortcut: true))
    #expect(app.pins.captureDestination(fromShortcut: true) == nil)
    first(pixels, nil)
    #expect(app.pins.panels.count == 1)
    #expect(app.pins.panels.first?.placement.allSpaces == false)
    var cancelled = app.pins.captureDestination(fromShortcut: true)
    #expect(cancelled != nil)
    #expect(app.pins.captureDestination(fromShortcut: true) == nil)
    cancelled = nil
    let next = try #require(app.pins.captureDestination(fromShortcut: true))
    next(pixels, nil)
    #expect(app.pins.panels.count == 2)
    #expect(app.pins.panels.last?.placement.allSpaces == true)
    #expect(!app.hasOpenEditor)
    let menu = app.statusMenu()
    #expect(menu.items.first?.representedObject as? ShortcutAction == .pinArea)
    let editor1 = app.present(Document(try sampleSheet()), title: "One")
    let editor2 = app.present(Document(try sampleSheet()), title: "Two")
    defer { editor1.window?.close(); editor2.window?.close() }
    app.pins.pin(editor1)
    #expect(app.hasOpenEditor)
    editor2.window?.close()
    #expect(!app.hasOpenEditor)
    app.pins.edit(try #require(app.pins.panels.last))
    #expect(app.hasOpenEditor)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowPinsCloseInSequenceWithoutClicking() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    let image = try sampleSheet().rendered()
    func capture(fromShortcut: Bool = true) throws -> PinPanel {
        let finish = try #require(app.pins.captureDestination(fromShortcut: fromShortcut))
        let restore = app.pins.hideForCapture()
        restore()
        finish(image, nil)
        return try #require(app.pins.panels.last)
    }

    // The user's layout can put W on a different physical key. Exercise the
    // window's handler directly, without sending a shortcut to another app.
    let first = try capture(fromShortcut: false)
    #expect(first.isKeyWindow)
    let second = try capture()
    #expect(!first.isKeyWindow && second.isKeyWindow)
    let hover = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
        timestamp: 1, windowNumber: first.windowNumber, context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
    first.contentView?.mouseEntered(with: hover)
    #expect(first.childWindows?.first { !($0 is PinGlow) }?.isVisible == true && second.isKeyWindow)
    let close = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
        timestamp: 1, windowNumber: second.windowNumber, context: nil, characters: "w",
        charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 12))
    #expect(!first.performKeyEquivalent(with: close))
    #expect(second.performKeyEquivalent(with: close))
    #expect(!second.isVisible && first.isKeyWindow)
    #expect(app.pins.panels.count == 1)
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: 2, windowNumber: first.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    first.keyDown(with: escape)
    #expect(!app.pins.hasPins && !app.hasOpenEditor)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowPreviewSampleUsesCaptureFocusWithoutRecording() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    let title = String(localized: "Pin Sample Image", bundle: .sketto)
    #expect(app.captureMenu().item(withTitle: title) == nil)
    let previous = app.captures.previous
    app.openExample(asPin: true)
    let sample = try #require(app.pins.panels.first)
    #expect(sample.isVisible && sample.isKeyWindow)
    #expect(!app.captures.busy && app.captures.previous == previous)
    #expect(!app.hasOpenEditor)
    sample.performClose(nil)
    #expect(!app.pins.hasPins)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowPinFocusSkipsHiddenAndClickThroughPanels() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    let image = try sampleSheet().rendered()
    func capture() throws -> PinPanel {
        let finish = try #require(app.pins.captureDestination(fromShortcut: true))
        finish(image, nil)
        return try #require(app.pins.panels.last)
    }
    let hidden = try capture()
    app.pins.toggleVisibility()
    let first = try capture()
    let transparent = try capture()
    transparent.setClickThrough(true)
    let top = try capture()
    let cancel = app.pins.hideForCapture()
    #expect(!top.isVisible)
    cancel()
    #expect(top.isKeyWindow)
    app.pins.close(top)
    #expect(first.isKeyWindow && !transparent.isKeyWindow)
    app.pins.close(first)
    #expect(!hidden.isVisible && !hidden.isKeyWindow)
    #expect(transparent.isVisible && !transparent.isKeyWindow)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowBackgroundPinCloseLeavesOtherWindowFocused() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    let other = NSPanel(contentRect: CGRect(x: 100, y: 100, width: 100, height: 64),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    defer { other.close(); app.pins.removeAll() }
    let image = try sampleSheet().rendered()
    for _ in 0..<2 {
        let finish = try #require(app.pins.captureDestination(fromShortcut: true))
        finish(image, nil)
    }
    let top = try #require(app.pins.panels.last)
    #expect(top.isKeyWindow)
    other.makeKeyAndOrderFront(nil)
    try #require(other.isKeyWindow)
    top.performClose(nil)
    #expect(!top.isVisible && other.isKeyWindow)
    #expect(app.pins.panels.count == 1 && app.pins.panels.first?.isKeyWindow == false)
}

// Exercise the real hit test and registration without sending ⌘W to another app.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowHoverClosePreservesTypingFocus() async throws {
    _ = NSApplication.shared
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let app = AppDelegate()
    let keys = Hotkeys(actions: [.pinArea], defaults: defaults)
    keys.set(.pinArea, to: nil)
    app.hotkeys = keys
    keys.start()
    let other = NSPanel(contentRect: CGRect(x: 100, y: 100, width: 140, height: 64),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    let input = NSTextView(frame: .zero)
    other.contentView = input
    defer { keys.stop(); other.close(); app.pins.removeAll() }
    app.openExample(asPin: true)
    app.openExample(asPin: true)
    let first = try #require(app.pins.panels.first)
    let second = try #require(app.pins.panels.last)
    let point = first.frame.center
    second.setFrame(first.frame, display: true)
    // The window server commits ordering changes after AppKit returns to the run loop.
    func waitForHit(_ panel: PinPanel) async throws {
        for _ in 0..<40 where PinPanel.at(point) !== panel {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(PinPanel.at(point) === panel)
    }
    try await waitForHit(second)
    try #require(second.isKeyWindow)
    other.makeKeyAndOrderFront(nil)
    try #require(other.isKeyWindow && other.makeFirstResponder(input))
    keys.updatePinClose(at: point)
    keys.closeHoveredPin(second.windowNumber, at: point)
    #expect(second.isVisible) // Pin shortcuts are off.
    keys.pinShortcutsEnabled = true
    keys.updatePinClose(at: point)
    keys.closeHoveredPin(first.windowNumber, at: point)
    #expect(first.isVisible && second.isVisible) // A stale event can't close the wrong image.
    keys.closeHoveredPin(second.windowNumber, at: point)
    #expect(!second.isVisible && first.isVisible && other.isKeyWindow)
    #expect(other.firstResponder === input)
    try await waitForHit(first)
    keys.updatePinClose(at: point)
    keys.updatePinClose(at: CGPoint(x: first.frame.maxX + 10, y: first.frame.midY))
    keys.closeHoveredPin(first.windowNumber, at: point)
    #expect(first.isVisible && other.isKeyWindow)
    first.setClickThrough(true)
    #expect(PinPanel.at(point) == nil)
    first.setClickThrough(false)
    try await waitForHit(first)
    keys.updatePinClose(at: point)
    keys.suspend()
    keys.closeHoveredPin(first.windowNumber, at: point)
    #expect(first.isVisible && other.isKeyWindow)
    keys.register()
    keys.updatePinClose(at: point)
    keys.pinShortcutsEnabled = false
    keys.closeHoveredPin(first.windowNumber, at: point)
    #expect(first.isVisible && other.isKeyWindow)
    app.pins.toggleVisibility()
    #expect(PinPanel.at(point) == nil)
}

// Like the capture test, this runs only in an opted-in graphical session. It uses
// synthetic pixels and a private pasteboard, never the user's clipboard or screen.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowPinAndEditRoundTrip() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); app.pins.removeAll() }
    let source = try sampleSheet()
    try Clipboard.copy(source, to: board)
    let previous = NSApp.keyWindow
    app.pins.paste(board)
    app.pins.show(Document(source), title: "Another pin", allSpaces: false)
    let pin = try #require(app.pins.panels.first)
    let other = try #require(app.pins.panels.last)
    #expect(app.pins.panels.count == 2)
    #expect(!app.hasOpenEditor)
    #expect(pin.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(!other.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(NSApp.keyWindow === previous)
    #expect(pin.isVisible && other.isVisible)
    let hover = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
        modifierFlags: [], timestamp: 1, windowNumber: pin.windowNumber, context: nil, eventNumber: 1,
        trackingNumber: 1, userData: nil))
    pin.contentView?.mouseEntered(with: hover)
    let toolbar = try #require(pin.childWindows?.first { !($0 is PinGlow) })
    let buttons = try #require(toolbar.contentView?.subviews.compactMap { $0 as? NSButton })
    #expect(toolbar.isVisible && toolbar.styleMask.contains(.nonactivatingPanel))
    #expect(buttons.count == 6)
    #expect(buttons.allSatisfy { $0.image != nil && $0.toolTip != nil })
    let width = pin.placement.frame.width
    let zoomOut = try #require(buttons.first)
    #expect(zoomOut.sendAction(zoomOut.action, to: zoomOut.target))
    #expect(pin.placement.frame.width < width)
    pin.setClickThrough(true)
    #expect(!toolbar.isVisible && toolbar.parent == nil)
    #expect(pin.ignoresMouseEvents && !other.ignoresMouseEvents)
    app.pins.restoreMouseEvents()
    #expect(!pin.ignoresMouseEvents)
    app.pins.toggleVisibility()
    #expect(!pin.isVisible && !other.isVisible)
    app.pins.paste(board)
    let fresh = try #require(app.pins.panels.last)
    #expect(fresh.isVisible && !pin.isVisible && !other.isVisible)
    let restore = app.pins.hideForCapture()
    #expect(!fresh.isVisible && !pin.isVisible && !other.isVisible)
    restore()
    #expect(fresh.isVisible && !pin.isVisible && !other.isVisible)
    app.pins.toggleVisibility()
    #expect(pin.isVisible && other.isVisible && fresh.isVisible)
    let finishCapture = app.pins.hideForCapture()
    app.pins.close(fresh)
    finishCapture()
    #expect(!fresh.isVisible && pin.isVisible && other.isVisible)
    pin.zoom(by: 1.5)
    let size = pin.placement.frame
    let pencil = buttons[3]
    #expect(pencil.sendAction(pencil.action, to: pencil.target))
    #expect(app.hasOpenEditor)
    let editor = try #require(NSApp.windows.compactMap { $0.windowController as? EditorWindow }.first { $0.app === app })
    defer { if editor.window?.isVisible == true { editor.window?.close() } }
    #expect(!pin.isVisible && other.isVisible)
    #expect(editor.editor.page.size == source.size)
    let arrow = Mark(.arrow, Paint(), at: CGPoint(x: 10, y: 36), to: CGPoint(x: 100, y: 36))
    editor.editor.edit("Arrow") { $0.page.marks.append(arrow) }
    let revision = editor.editor.timeline.revision
    editor.workspace.header.pin.perform?()
    #expect(!app.hasOpenEditor)
    let edited = try #require(app.pins.panels.first)
    #expect(edited !== other && edited.isVisible && other.isVisible)
    #expect(editor.window?.isVisible == false)
    #expect(edited.placement.frame == size)
    #expect(edited.image.pixelSize == source.size)
    #expect(try colorAt(edited.image, 78, 36) == arrow.style.ink)
    app.pins.edit(edited)
    #expect(app.hasOpenEditor)
    #expect(editor.window?.isVisible == true)
    #expect(editor.editor.timeline.revision == revision)
    #expect(editor.editor.timeline.dirty)
    editor.history(undo: true)
    #expect(editor.editor.marks.isEmpty)
    #expect(!editor.editor.timeline.dirty)
    app.pins.pin(editor)
    app.pins.close(try #require(app.pins.panels.first))
    #expect(app.pins.panels.count == 1)
    app.pins.close(other)
    #expect(!app.pins.hasPins)
    #expect(!app.hasOpenEditor)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowLiftsOnlyNewCaptures() async throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    let finish = try #require(app.pins.captureDestination(fromShortcut: false))
    finish(try sampleSheet().rendered(), CGRect(x: 300, y: 300, width: 200, height: 120))
    let pin = try #require(app.pins.panels.first), frame = pin.frame
    func lift() -> PinLift? { pin.childWindows?.compactMap { $0 as? PinLift }.first }
    #expect(lift()?.ignoresMouseEvents == true)
    #expect(pin.isKeyWindow)
    // Starting another capture hides pins at once. They come back without the effect.
    let restore = app.pins.hideForCapture()
    #expect(lift() == nil)
    restore()
    #expect(lift() == nil)
    pin.lift()
    #expect(lift() != nil)
    try await Task.sleep(for: .milliseconds(600))
    #expect(lift() == nil)
    #expect(pin.frame == frame)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowGlowFollowsPinsInDarkMode() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    defer { app.pins.removeAll() }
    app.openExample(asPin: true)
    let pin = try #require(app.pins.panels.first)
    func glows() -> [PinGlow] { NSApp.windows.compactMap { $0 as? PinGlow }.filter(\.isVisible) }
    func fits() -> Bool {
        glows().count == 1 && glows()[0].frame == pin.frame.insetBy(dx: -PinGlow.margin, dy: -PinGlow.margin)
            && glows()[0].alphaValue == pin.alphaValue && glows()[0].collectionBehavior == pin.collectionBehavior
    }
    pin.appearance = NSAppearance(named: .aqua)
    pin.fitToScreen()
    #expect(glows().isEmpty)
    // Switching the appearance updates pins that are already open.
    pin.appearance = NSAppearance(named: .darkAqua)
    pin.contentView?.viewDidChangeEffectiveAppearance()
    #expect(fits())
    #expect(glows().first?.ignoresMouseEvents == true && glows().first?.canBecomeKey == false)
    #expect(PinPanel.at(CGPoint(x: pin.frame.minX - 10, y: pin.frame.midY)) !== pin)
    pin.zoom(by: 0.8)
    #expect(fits())
    pin.setFrameOrigin(pin.frame.origin + CGPoint(x: 30, y: -20))
    #expect(fits())
    let restore = app.pins.hideForCapture()
    #expect(glows().isEmpty) // Never part of the next capture.
    restore()
    #expect(fits())
    pin.setClickThrough(true)
    #expect(fits())
    app.pins.toggleVisibility()
    #expect(glows().isEmpty)
    app.pins.toggleVisibility()
    #expect(fits())
    pin.appearance = NSAppearance(named: .aqua)
    pin.contentView?.viewDidChangeEffectiveAppearance()
    #expect(glows().isEmpty)
    pin.appearance = NSAppearance(named: .darkAqua)
    pin.fitToScreen()
    #expect(fits())
    app.pins.close(pin)
    #expect(glows().isEmpty)
}

@Test @MainActor func liftShadowContrastsWithTheCapture() throws {
    func solid(_ gray: CGFloat) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 300, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 40))
        return try #require(context.makeImage())
    }
    for (gray, dark) in [(0, true), (0.15, true), (0.8, false), (1, false)] {
        let image = try solid(gray)
        #expect(PinLift.isDark(image) == dark)
    }
}
