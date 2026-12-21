import AppKit
import Carbon.HIToolbox
import Testing
@testable import Sketto

@Test func frontmostWindowUsesZOrderAndSkipsHiddenLayers() {
    let point = CGPoint(x: -300, y: 144)
    let frame = CGRect(x: -380, y: 80, width: 200, height: 120)
    let own = WindowCandidate(id: 4, owner: 123, frame: frame, layer: 0, alpha: 1)
    let hidden = WindowCandidate(id: 3, owner: 111, frame: frame, layer: 10, alpha: 0)
    let off = WindowCandidate(id: 19, owner: 112, frame: frame.offsetBy(dx: 1000, dy: 0), layer: 0, alpha: 1)
    let floating = WindowCandidate(id: 2, owner: 555, frame: frame, layer: 4, alpha: 0.4)
    let normal = WindowCandidate(id: 1, owner: 556, frame: frame, layer: 0, alpha: 1)
    let hit = WindowCandidate.hit(point, in: [own, hidden, off, floating, normal], excluding: 123)
    #expect(hit == floating)
    #expect(WindowCandidate.hit(point, in: [own, hidden, off], excluding: 123) == nil)
}

@Test func cropUsesDisplayLocalPointsAndBackingPixels() throws {
    let source = try sampleSheet().paper.raster()
    let screen = FrozenScreen(id: 58, frame: CGRect(x: -60, y: 10, width: 60, height: 36), image: source)
    let region = CaptureRegion(display: 58, rect: CGRect(x: 40, y: 24, width: 20, height: 12))
    let cropped = try screen.image(in: region)
    #expect(cropped.pixelSize == CGSize(width: 40, height: 24))
    #expect(try colorAt(cropped, 0, 0) == Ink(0x0000ff))
    let wrongDisplay = CaptureRegion(display: 34, rect: region.rect)
    #expect(throws: SkettoError.self) { try screen.image(in: wrongDisplay) }
    let outside = CaptureRegion(display: 58, rect: region.rect.offsetBy(dx: 1, dy: 0))
    #expect(throws: SkettoError.self) { try screen.image(in: outside) }
}

@Test @MainActor func clipboardInteroperabilityWithoutUsingGeneralPasteboard() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var page = try sampleSheet()
    let arrow = Mark(.arrow, Paint(), at: CGPoint(x: 12, y: 40), to: CGPoint(x: 100, y: 40))
    page.marks = [arrow]
    try Clipboard.copy(page, selected: [arrow], to: board)
    #expect(Clipboard.marks(board) == [arrow])
    #expect(board.data(forType: .init("io.github.hiroki23.Sketto.annotations")) == nil)
    let result = try Clipboard.read(board)
    #expect(result.page.marks.isEmpty)
    #expect(try colorAt(result.page.paper.raster(), 76, 40) == arrow.style.ink)
    try Clipboard.copy(page, to: board)
    #expect(Clipboard.marks(board) == nil)
    #expect(board.data(forType: .png) != nil)
    #expect(board.data(forType: .tiff) != nil)
    let source = try sampleSheet()
    for type in [NSPasteboard.PasteboardType.png, .tiff] {
        board.clearContents()
        let bytes = try Files.encode(source.paper.raster(), as: type == .png ? .png : .tiff)
        board.setData(bytes, forType: type)
        let imported = try Clipboard.read(board)
        #expect(imported.page.size == source.size)
        #expect(try colorAt(imported.page.paper.raster(), 100, 60) == Ink(0x0000ff))
    }
}

@Test @MainActor func selectedAnnotationsCanBeRestyledAndReused() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let settings = try #require(UserDefaults(suiteName: domain))
    defer { settings.removePersistentDomain(forName: domain) }
    let editor = try Editor(Document(sampleSheet()), defaults: settings)
    editor.select(.arrow)
    let arrow = Mark(.arrow, editor.style, at: CGPoint(x: 10, y: 50), to: CGPoint(x: 63, y: 29))
    editor.edit("Arrow") { $0.page.marks.append(arrow) }
    editor.selection = [arrow.id]
    editor.changeMark(arrow.id) { $0.style.ink = Ink(0x111111) }
    editor.paste(editor.selected)
    #expect(editor.marks.count == 2)
    #expect(editor.marks.first?.id != editor.marks.last?.id)
    #expect(editor.marks.last?.style.ink == Ink(0x111111))
    editor.nudge(CGPoint(x: 10, y: -1))
    #expect(editor.single?.start == CGPoint(x: 32, y: 61))
    editor.removeSelection()
    #expect(editor.marks.count == 1)
    editor.restore(undo: true)
    #expect(editor.marks.count == 2)
    editor.select(.crop)
    editor.crop = CGRect(x: 0, y: 0, width: 99, height: 59)
    editor.applyCrop()
    #expect(editor.tool == .arrow)
    #expect(editor.page.size == CGSize(width: 99, height: 59))
    editor.restore(undo: true)
    #expect(editor.page.size.width == 120)
}

@Test @MainActor func stepStampsKeepNumbersAcrossEditsAndRestartPerPage() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let settings = try #require(UserDefaults(suiteName: domain))
    defer { settings.removePersistentDomain(forName: domain) }
    let editor = try Editor(Document(pages: [Sheet.blank(), Sheet.blank()]), defaults: settings)
    editor.selectSteps()
    for i in 1...3 {
        let mark = editor.start(CGPoint(x: i * 120, y: 100))
        #expect(mark.stepNumber == i)
        editor.edit("Step") { $0.page.marks.append(mark) }
    }
    editor.selection = [editor.marks[1].id]
    editor.removeSelection()
    #expect(editor.marks.compactMap(\.stepNumber) == [1, 3])
    editor.paste(editor.marks)
    #expect(editor.marks.compactMap(\.stepNumber) == [1, 3, 4, 5])
    let copied = editor.selected
    editor.selection = [copied[1].id]
    editor.changeMark(copied[1].id) { $0.style.width = 12 }
    #expect(editor.marks.compactMap(\.stepNumber) == [1, 3, 4, 5])
    editor.changeMark(copied[1].id) { $0.style.stamp = .approved }
    #expect(editor.nextStep == 5)
    editor.restore(undo: true)
    #expect(editor.nextStep == 6)
    editor.jump(to: 1)
    #expect(editor.nextStep == 1)
    editor.jump(to: 0)
    let url = URL(fileURLWithPath: ".claude/tmp/\(UUID().uuidString).skt")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Files.export(editor.document, format: .skt).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let restored = try Files.open(url)
    #expect(restored.page.marks == editor.marks)
    #expect(try colorAt(restored.page.rendered(), 105, 100) == Stamp.step.color)
}

@Test @MainActor func keyboardLayoutMatchesShortcutLetters() throws {
    let layout = KeyboardLayout(characters: [17: "k", 40: "t", 15: "\u{FF50}", 35: "r", 33: "w"])
    #expect(layout.code(for: Shortcut(17, "T")) == 40)
    #expect(layout.code(for: Shortcut(35, "P")) == 15)
    #expect(layout.code(for: Shortcut(15, "R")) == 35)
    #expect(layout.code(for: Shortcut(9, "V")) == 9)
    let pointer = try #require(ShortcutAction.pointer.standard)
    #expect(layout.code(for: pointer) == 33)
    #expect(pointer.label == "⌃⌥W")
    let current = KeyboardLayout.current()
    let codes = ShortcutAction.allCases.compactMap(\.standard).map { current.code(for: $0) }
    #expect(Set(codes).count == 5)
    #expect(ShortcutAction.pinArea.standard?.label == "⌃⌥F")
    #expect(ShortcutAction.pinClipboard.standard?.label == "⌃⌥P")
}

@Test @MainActor func pinPreviewLeavesEditorShortcutsAlone() {
    let pins = Hotkeys(actions: ShortcutAction.pinActions)
    #expect(pins.actions == [.pinArea, .pinClipboard, .togglePins])
    #expect(pins.actions.compactMap(\.standard).map(\.label) == ["⌃⌥F", "⌃⌥P"])
    for action in [ShortcutAction.region, .pointer, .clipboard, .repeatRegion, .display] {
        #expect(pins.shortcut(action) == nil)
    }
    #expect(Hotkeys().actions == ShortcutAction.allCases)
}

@Test @MainActor func recordedCaptureKeyStaysAtItsPhysicalPosition() throws {
    let canary = KeyboardLayout(characters: [3: "t", 4: "f", 17: "k"])
    let ansi = KeyboardLayout(characters: [3: "f", 17: "t"])
    let recorded = Shortcut(3, "T", [.command, .shift], physical: true)
    let restored = try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(recorded))
    #expect(canary.label(for: restored) == "⇧⌘T")
    #expect(ansi.label(for: restored) == "⇧⌘F")
    #expect(canary.code(for: restored) == 3)
    #expect(ansi.code(for: restored) == 3)
    let old = try JSONDecoder().decode(Shortcut.self, from: Data(#"{"key":3,"name":"T","modifiers":768}"#.utf8))
    #expect(ansi.code(for: old) == 17)
    #expect(canary.code(for: old) == 3)
}

@Test @MainActor func holdingTheShortcutIsOnlyOnePress() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys = Hotkeys(actions: ShortcutAction.pinActions, defaults: defaults)
    keys.pinShortcutsEnabled = true
    var presses = 0
    keys.perform = { _ in presses += 1 }
    keys.handle(.pinArea, down: true)
    keys.handle(.pinArea, down: true)
    #expect(presses == 1)
    keys.handle(.pinArea, down: false)
    keys.handle(.pinArea, down: true)
    #expect(presses == 2)
    keys.suspend()
    keys.handle(.pinArea, down: true)
    #expect(presses == 2)
}

@Test @MainActor func pinShortcutsRequireOptInAndRememberAssignments() throws {
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys = Hotkeys(defaults: defaults)
    var fired: [ShortcutAction] = []
    keys.perform = { fired.append($0) }
    #expect(!keys.pinShortcutsEnabled)
    for action in keys.actions {
        #expect(keys.isEnabled(action) == !action.isPin)
        keys.handle(action, down: true)
        keys.handle(action, down: false)
    }
    #expect(fired == [.region, .pointer, .clipboard])
    let custom = Shortcut(4, "F", [.command, .shift], physical: true)
    keys.pinShortcutsEnabled = true
    keys.set(.pinArea, to: custom)
    keys.set(.pinClipboard, to: nil)
    keys.set(.togglePins, to: Shortcut(9, "V", [.command, .shift]))
    keys.handle(.pinArea, down: true)
    keys.handle(.pinClipboard, down: true)
    keys.handle(.togglePins, down: true)
    #expect(fired.suffix(2) == [.pinArea, .togglePins])
    keys.disabled = true
    #expect(keys.pinShortcutsEnabled && !keys.isEnabled(.pinArea) && !keys.isEnabled(.region))
    keys.disabled = false
    #expect(keys.isEnabled(.pinArea) && keys.isEnabled(.region))
    keys.pinShortcutsEnabled = false
    fired.removeAll()
    keys.handle(.pinArea, down: true)
    keys.handle(.togglePins, down: true)
    keys.handle(.region, down: true)
    #expect(fired == [.region])
    keys.pinShortcutsEnabled = true
    keys.handle(.region, down: true)
    #expect(fired == [.region]) // Still held through a pin-only settings change.
    keys.pinShortcutsEnabled = false
    let relaunched = Hotkeys(defaults: defaults)
    #expect(!relaunched.pinShortcutsEnabled && relaunched.isEnabled(.region))
    #expect(relaunched.shortcut(.pinArea) == custom)
    #expect(relaunched.shortcut(.pinClipboard) == nil)
    relaunched.pinShortcutsEnabled = true
    let preview = Hotkeys(actions: ShortcutAction.pinActions, defaults: defaults)
    #expect(preview.isEnabled(.pinArea) && !preview.isEnabled(.region))
    #expect(preview.shortcut(.pinArea) == custom)
    preview.pinShortcutsEnabled = false
    preview.reset()
    #expect(!preview.pinShortcutsEnabled)
    #expect(preview.shortcut(.pinArea) == ShortcutAction.pinArea.standard)
}

// Use uncommon function keys in an opted-in GUI session, without touching the
// developer's shortcut defaults or sending keystrokes to other applications.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowPinSwitchReleasesOnlyPinKeys() throws {
    _ = NSApplication.shared
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys = Hotkeys(actions: [.region, .pinArea, .pinClipboard, .togglePins], defaults: defaults)
    let codes = [kVK_F16, kVK_F17, kVK_F18, kVK_F19]
    for (i, action) in keys.actions.enumerated() {
        keys.set(action, to: Shortcut(codes[i], "F\(16 + i)",
                                    [.command, .option, .control, .shift], physical: true))
    }
    keys.start()
    defer { keys.stop() }
    let settings = SettingsWindow(hotkeys: keys)
    let window = try #require(settings.window)
    defer { window.close() }
    let buttons = try #require(window.contentView?.subviews.compactMap { $0 as? NSButton })
    let toggle = try #require(buttons.first { $0.title == String(localized: "Use pin shortcuts", bundle: .sketto) })
    let editor = try #require(buttons.first { $0.title == keys.label(.region) })
    let pin = try #require(buttons.first { $0.title == keys.label(.pinArea) })
    #expect(toggle.state == .off && editor.isEnabled && !pin.isEnabled)
    #expect(!keys.hint(.region).isEmpty)
    for action in ShortcutAction.pinActions {
        #expect(keys.hint(action).isEmpty && !keys.conflict(action))
    }
    toggle.performClick(nil)
    #expect(toggle.state == .on && editor.isEnabled && pin.isEnabled)
    for action in keys.actions { #expect(!keys.hint(action).isEmpty) }
    toggle.performClick(nil)
    #expect(toggle.state == .off && editor.isEnabled && !pin.isEnabled)
    #expect(!keys.hint(.region).isEmpty)
    for action in ShortcutAction.pinActions {
        #expect(keys.hint(action).isEmpty && !keys.conflict(action))
    }
    let app = AppDelegate()
    app.hotkeys = keys
    let item = try #require(app.statusMenu().items.first)
    #expect(item.title == ShortcutAction.pinArea.name && item.isEnabled)
    toggle.performClick(nil)
    #expect(pin.isEnabled && !keys.hint(.pinArea).isEmpty)
    #expect(app.statusMenu().items.first?.title.contains(keys.hint(.pinArea)) == true)
}

@Test @MainActor func toolKeysDoNotAffectDrawingHistory() throws {
    let editor = try Editor(Document(sampleSheet()))
    let canvas = CanvasView(editor: editor)
    let arrow = Mark(.arrow, Paint(), at: .zero, to: CGPoint(x: 100, y: 30))
    editor.edit("Arrow") { $0.page.marks.append(arrow) }
    editor.selection = [arrow.id]
    let revision = editor.timeline.revision
    let keys: [(String, UInt16, Tool)] = [("r", 15, .rectangle), ("t", 17, .text), ("x", 7, .mosaic), ("a", 0, .arrow)]
    for (letter, code, expected) in keys {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter,
            isARepeat: false, keyCode: code))
        canvas.keyDown(with: event)
        #expect(editor.tool == expected)
        #expect(editor.timeline.revision == revision)
        #expect(editor.marks == [arrow])
    }
}

@Test func editableAndFlattenedPDFRemainDistinct() throws {
    let page = try sampleSheet()
    let doc = try Document(pages: [page, page])
    var imported = try Document(pdf: Files.export(doc, format: .pdf))
    imported.current = 1
    var style = Paint()
    style.width = 50
    imported.page.marks = [Mark(.mosaic, style, at: .zero, to: CGPoint(x: 150, y: 30))]
    let pdf = try Files.export(imported, format: .pdf)
    let output = try Document(pdf: pdf)
    let image = try output.pages[1].paper.raster()
    #expect(try colorAt(image, 12, 10) == colorAt(image, 112, 10))
    #expect(try colorAt(output.pages[0].paper.raster(), 12, 10) == Ink(0xff0000))
    let saved = try Files.export(imported, format: .skt)
    let url = URL(fileURLWithPath: ".claude/tmp/\(UUID().uuidString).skt")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try saved.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let reopened = try Files.open(url)
    #expect(reopened.page.marks == imported.page.marks)
    #expect(reopened.page.paper.pdf != nil)
    #expect(reopened.pages.count == 2)
}
