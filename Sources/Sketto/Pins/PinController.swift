import AppKit

/// Bridges the floating panels to Sketto. A fresh capture has no editor window.
/// After its first edit, the same editor owns the document, history and save state.
@MainActor
final class PinController {
    private enum Source {
        case captured(Document, String)
        case editor(EditorWindow)
    }

    private final class Session {
        var source: Source
        var placement: PinPlacement
        var panel: PinPanel?
        var hidden = false

        init(_ source: Source, _ placement: PinPlacement) {
            self.source = source
            self.placement = placement
        }
    }

    private unowned let app: AppDelegate
    // Only the active capture's completion owns this selection. Cancelling,
    // denying permission or finishing releases it before the next capture.
    private final class Selection {
        var allSpaces = !UserDefaults.standard.bool(forKey: "pinSingleCurrentSpace")
    }
    private weak var shortcutSelection: Selection?
    private var sessions = [Session]()
    var panels: [PinPanel] { sessions.compactMap(\.panel) }
    var hasPins: Bool { sessions.contains { $0.panel != nil } }

    init(app: AppDelegate) { self.app = app }

    func addCommands(to menu: NSMenu) {
        if !menu.items.isEmpty { menu.line() }
        let capture = menu.pick(ShortcutAction.pinArea.name, icon: "pin") { [weak self] in self?.capture() }
        capture.representedObject = ShortcutAction.pinArea
        let paste = menu.pick(ShortcutAction.pinClipboard.name, icon: "doc.on.clipboard") { [weak self] in self?.paste() }
        paste.representedObject = ShortcutAction.pinClipboard
        if app.isPreview {
            menu.pick(String(localized: "Pin Sample Image", bundle: .sketto), icon: "photo") { [weak self] in
                self?.app.openExample(asPin: true)
            }
        }
        let visibility = menu.pick(ShortcutAction.togglePins.name, icon: "eye",
                                   enabled: { [weak self] in self?.hasPins == true }) { [weak self] in
            self?.toggleVisibility()
        }
        visibility.representedObject = ShortcutAction.togglePins
        menu.pick(String(localized: "Turn Off Click Through for All Pins", bundle: .sketto), icon: "cursorarrow",
                  enabled: { [weak self] in self?.panels.contains(where: \.ignoresMouseEvents) == true }) { [weak self] in
            self?.restoreMouseEvents()
        }
    }

    func capture(fromShortcut: Bool = false) {
        guard let destination = captureDestination(fromShortcut: fromShortcut) else { return }
        // Interactive screencapture doesn't support including the pointer.
        let picker = UserDefaults.standard.bool(forKey: "showPointer") ? nil : PinCapture(pins: self)
        app.captures.start(.region, picker: picker, destination: destination)
    }

    func hideForCapture() -> () -> Void {
        let visible = sessions.filter { $0.panel?.isVisible == true }
        let focused = visible.first { $0.panel?.isKeyWindow == true }?.panel
        visible.forEach { $0.panel?.hidePin() }
        return { [weak focused] in
            for session in visible where !session.hidden { session.panel?.orderFrontRegardless() }
            // A cancelled selection leaves the previous pin ready for another command.
            if let focused, focused.acceptsPinFocus { focused.makeKey() }
        }
    }

    func captureDestination(fromShortcut: Bool) -> ((CGImage, CGRect?) -> Void)? {
        if fromShortcut, let shortcutSelection {
            shortcutSelection.allSpaces = UserDefaults.standard.bool(forKey: "pinDoubleAllSpaces")
            return nil
        }
        let selection = Selection()
        if fromShortcut { shortcutSelection = selection }
        return { [weak self] image, bounds in
            if self?.shortcutSelection === selection { self?.shortcutSelection = nil }
            let doc = Document(Sheet(paper: Paper(image)))
            // The nonactivating panel takes keyboard focus without bringing the
            // editor forward. AppKit returns input to the other app when it closes.
            let panel = self?.show(doc, title: Files.snapshotName(), captureBounds: bounds, allSpaces: selection.allSpaces)
            panel?.makeKey()
            panel?.lift()
        }
    }

    func paste(_ board: NSPasteboard = .general) {
        do {
            let doc = try Clipboard.read(board)
            show(doc, title: Files.snapshotName(String(localized: "Pasted Image", bundle: .sketto)))
        } catch { showError(error, window: app.current?.window) }
    }

    private func placement(for size: CGSize, on screen: NSScreen?) -> PinPlacement {
        let screen = screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? size.rect
        var position = PinPlacement.centered(size, in: area, scale: screen?.backingScaleFactor ?? 1)
        // Stagger repeated pastes, but never offset a capture from its selection.
        let occupied = panels.map(\.frame)
        while occupied.contains(where: { ($0.center - position.frame.center).length < 12 }) {
            let next = position.frame.offsetBy(dx: 24, dy: -24)
            guard area.contains(next) else { break }
            position = PinPlacement(frame: next)
        }
        return position
    }

    @discardableResult
    func show(_ doc: Document, title: String, captureBounds: CGRect? = nil, allSpaces: Bool = true) -> PinPanel? {
        var position = captureBounds.map { PinPlacement.capture($0, primaryTop: NSScreen.screens.first?.frame.maxY ?? 0) }
            ?? placement(for: doc.page.size, on: nil)
        position.allSpaces = allSpaces
        let session = Session(.captured(doc, title), position)
        display(session, page: doc.page, title: title)
        return session.panel
    }

    private func session(for editor: EditorWindow) -> Session? {
        sessions.first {
            if case .editor(let owner) = $0.source { return owner === editor }
            return false
        }
    }

    func isPinned(_ editor: EditorWindow) -> Bool { session(for: editor)?.panel != nil }

    func pin(_ editor: EditorWindow) {
        guard let window = editor.window, window.attachedSheet == nil, editor.editor.crop == nil,
              editor.canvas.gesture == nil, !isPinned(editor) else { return }
        editor.prepare()
        let page = editor.editor.page
        let session = session(for: editor) ?? Session(.editor(editor), placement(for: page.size, on: window.screen))
        session.placement.fitImage(page.size)
        display(session, page: page, title: editor.title)
        guard session.panel != nil else { return }
        window.isExcludedFromWindowsMenu = true
        window.orderOut(nil)
        app.updateDock()
    }

    private func display(_ session: Session, page: Sheet, title: String) {
        do {
            let image = try page.rendered()
            let panel = PinPanel(image: image, title: title, placement: session.placement) { [weak self, weak session] action in
                guard let self, let session, let panel = session.panel else { return }
                switch action {
                case .edit: self.edit(panel)
                case .close: self.close(panel)
                case .copy:
                    do { try Clipboard.copy(Sheet(paper: Paper(panel.image))) }
                    catch { showError(error) }
                case .save: self.save(panel)
                }
            }
            panel.onPointerChange = { [weak hotkeys = app.hotkeys] in hotkeys?.updatePinClose() }
            if !sessions.contains(where: { $0 === session }) { sessions.append(session) }
            session.panel = panel
            panel.fitToScreen()
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            panel.orderFrontRegardless()
        } catch { showError(error, window: app.current?.window) }
    }

    private func detach(_ session: Session) {
        guard let panel = session.panel else { return }
        session.placement = panel.placement
        session.panel = nil
        session.hidden = false
        panel.hidePin()
        panel.close()
        if case .editor(let editor) = session.source { editor.window?.isExcludedFromWindowsMenu = false }
    }

    func edit(_ panel: PinPanel) {
        guard let session = sessions.first(where: { $0.panel === panel }) else { return }
        detach(session)
        switch session.source {
        case .captured(let doc, let title):
            session.source = .editor(app.present(doc, title: title))
        case .editor(let editor):
            editor.focus()
        }
    }

    // Opening an already pinned .skt file, or confirming edits on quit, can also
    // bring the editor forward. Never leave a stale second view of the document.
    func didShow(_ editor: EditorWindow) {
        if let session = session(for: editor) { detach(session) }
    }

    func close(_ panel: PinPanel) {
        guard let session = sessions.first(where: { $0.panel === panel }) else { return }
        let wasKey = panel.isKeyWindow
        if case .editor(let editor) = session.source {
            if editor.editor.timeline.dirty { edit(panel) }
            editor.window?.performClose(nil)
        } else {
            detach(session)
            sessions.removeAll { $0 === session }
        }
        // Closing a background pin or cancelling an editor's save prompt must
        // leave the user's current window alone.
        if wasKey, !sessions.contains(where: { $0 === session }) {
            panels.last(where: { $0.acceptsPinFocus })?.makeKeyAndOrderFront(nil)
        }
    }

    func closed(_ editor: EditorWindow) {
        guard let session = session(for: editor) else { return }
        detach(session)
        sessions.removeAll { $0 === session }
    }

    private func save(_ panel: PinPanel) {
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [Format.png.type]
        dialog.nameFieldStringValue = Files.filename(panel.title, format: .png)
        dialog.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try Files.encode(panel.image).write(to: url, options: .atomic) }
        catch { showError(error) }
    }

    func toggleVisibility() {
        // A new capture must not reveal pins the user has hidden.
        let show = sessions.contains(where: \.hidden)
        if show && NSApp.isHidden { NSApp.unhideWithoutActivation() }
        for session in sessions {
            guard let panel = session.panel, session.hidden == show else { continue }
            session.hidden = !show
            if session.hidden { panel.hidePin() }
            else { panel.orderFrontRegardless() }
        }
    }

    func restoreMouseEvents() { panels.forEach { $0.setClickThrough(false) } }
    func fitToScreens() { panels.forEach { $0.fitToScreen() } }
    func removeAll() {
        sessions.forEach(detach)
        sessions.removeAll()
    }
}
