import AppKit
import PDFKit

@MainActor
final class EditorWindow: NSWindowController, NSWindowDelegate {
    unowned let app: AppDelegate
    let editor: Editor
    let workspace: Workspace
    var canvas: CanvasView { workspace.canvas }
    var title: String
    var project: URL?
    private var sharing: NSSharingServicePicker?
    private var printDocument: PDFDocument?
    private var header: HeaderBar { workspace.header }
    private var footer: FooterBar { workspace.footer }
    var isUnused: Bool { workspace.isNew && !editor.timeline.dirty && editor.timeline.redoName == nil && canvas.inline == nil && project == nil }
    var format: Format {
        get { footer.formats[footer.format.indexOfSelectedItem] }
        set {
            footer.format.selectItem(at: footer.formats.firstIndex(of: newValue) ?? 0)
            footer.drag.format = newValue
        }
    }
    var quality: Double { UserDefaults.standard.double(forKey: "quality") }

    init(app: AppDelegate, document: Document, title: String, url: URL?, fresh: Bool) {
        self.app = app
        self.title = title
        editor = Editor(document)
        workspace = Workspace(editor: editor, isNew: fresh)
        if url?.pathExtension.lowercased() == "skt" { project = url }
        let window = NSWindow(contentRect: workspace.frame, styleMask: [.titled, .resizable, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = app.isPreview ? "Sketto Preview — " + title : title
        window.contentMinSize = CGSize(width: 665, height: 525)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentView = workspace
        window.initialFirstResponder = workspace.canvas
        window.delegate = self
        window.titlebarAppearsTransparent = true
        window.representedURL = project
        window.setFrameAutosaveName("Sketto.editor")
        if let screen = window.screen, !screen.visibleFrame.intersects(window.frame) { window.center() }
        let preferred = Format(rawValue: UserDefaults.standard.string(forKey: "format") ?? "") ?? .png
        format = document.pages.count > 1 || document.page.paper.pdf != nil ? .pdf : preferred
        bind()
        changed()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func bind() {
        editor.onChange = { [weak self] in self?.changed() }
        editor.onError = { [weak self] error in showError(error, window: self?.window) }
        canvas.onDrop = { [weak self] board in self?.app.drop(board) }
        header.open.perform = { [weak self] in self?.app.openFiles() }
        header.recent.perform = { [weak self] in self?.recentFiles() }
        header.paste.perform = { [weak self] in self?.app.receive(.general) }
        header.snap.perform = { [weak self] in self?.app.capture(.region) }
        header.modes.perform = { [weak self] in self?.modeMenu() }
        header.update.perform = { [weak self] in self?.app.updater.open() }
        header.pin.perform = { [weak self] in
            guard let self else { return }
            self.app.pins.pin(self)
        }
        header.copy.perform = { [weak self] in self?.copy(full: true) }
        header.save.perform = { [weak self] in self?.export() }
        header.share.perform = { [weak self] in self?.share() }
        header.cropApply.perform = { [weak self] in self?.editor.applyCrop() }
        header.cropCancel.perform = { [weak self] in self?.editor.cancelCrop() }
        header.resize.perform = { [weak self] in self?.resize() }
        footer.zoom.perform = { [weak self] in self?.zoomMenu() }
        footer.undo.perform = { [weak self] in self?.history(undo: true) }
        footer.redo.perform = { [weak self] in self?.history(undo: false) }
        footer.format.target = self
        footer.format.action = #selector(formatChanged)
        footer.drag.file = { [weak self] in self?.temporaryFile() }
        footer.drag.onClick = { [weak self] in self?.export() }
        let pages = workspace.pages
        pages.previous.perform = { [weak self] in self?.stepPage(forward: false) }
        pages.next.perform = { [weak self] in self?.stepPage(forward: true) }
        pages.counter.perform = { [weak self] in self?.pageMenu() }
        pages.delete.perform = { [weak self] in self?.deletePage() }
        pages.filter.target = self
        pages.filter.action = #selector(filterPages)
    }

    func showUpdate(_ version: String?) { header.setUpdate(version) }

    func windowDidBecomeKey(_ notification: Notification) {
        app.pins.didShow(self)
        workspace.tools.refresh()
    }

    func changed() {
        window?.isDocumentEdited = editor.timeline.dirty
        workspace.refresh()
    }

    // Reopening a visible or minimized editor must keep its zoom and first responder.
    func bringForward() {
        app.updateDock()
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func focus() {
        app.pins.didShow(self)
        bringForward()
        window?.makeFirstResponder(canvas)
        window?.contentView?.layoutSubtreeIfNeeded()
        canvas.adjustSize(.fit)
    }

    func prepare() {
        canvas.endTyping()
        workspace.tools.hide()
        window?.makeFirstResponder(canvas)
    }

    func choose(_ tool: Tool) {
        prepare()
        editor.select(tool)
    }

    func history(undo: Bool) {
        prepare()
        editor.restore(undo: undo)
    }

    func copy(full: Bool = false, cut: Bool = false) {
        prepare()
        do {
            let selected = full ? [] : editor.selected
            if cut && selected.isEmpty { return }
            try Clipboard.copy(editor.page, selected: selected)
            if cut { editor.removeSelection() }
            footer.flash(cut ? String(localized: "Cut", bundle: .sketto) : String(localized: "Copied", bundle: .sketto))
        } catch { showError(error, window: window) }
    }

    func paste() {
        prepare()
        if let marks = Clipboard.marks() { editor.paste(marks) }
        else { app.receive(.general, acceptText: true) }
    }

    func pasteText(_ string: String) {
        prepare()
        var m = Mark(.text, editor.styleForNewMark(.text), at: .zero)
        m.text = string
        m.move(by: editor.page.size.rect.center - m.bounds.center)
        editor.edit(String(localized: "Paste Text", bundle: .sketto)) { $0.page.marks.append(m) }
        editor.selection = [m.id]
        editor.update()
    }

    private func popup(_ menu: NSMenu, below button: NSView) {
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY + 3), in: button)
    }
    private func recentFiles() { popup(app.recentMenu(), below: header.recent) }
    private func modeMenu() { popup(app.captureMenu(toolbar: true), below: header.modes) }
    private func zoomMenu() {
        let menu = NSMenu()
        menu.pick(String(localized: "Zoom to Fit", bundle: .sketto), "0") { [weak self] in self?.canvas.adjustSize(.fit) }
        menu.pick(String(localized: "Fit Width", bundle: .sketto)) { [weak self] in self?.canvas.adjustSize(.width) }
        menu.line()
        for value in [25, 50, 75, 100, 150, 200, 400, 800] {
            let item = menu.pick("\(value)%") { [weak self] in self?.canvas.adjustSize(.manual(CGFloat(value) / 100)) }
            item.state = Int((canvas.zoom * 100).rounded()) == value ? .on : .off
        }
        popup(menu, below: footer.zoom)
    }

    @objc private func filterPages() {
        let list = workspace.pages.indices(editor.document)
        if let first = list.first, !list.contains(editor.document.current) { jump(first) }
        else { changed() }
    }
    func jump(_ index: Int) {
        prepare()
        editor.jump(to: index)
        canvas.adjustSize(.fit)
    }
    func stepPage(forward: Bool) {
        let list = workspace.pages.indices(editor.document)
        let index = editor.document.current
        if let next = forward ? list.first(where: { $0 > index }) : list.last(where: { $0 < index }) { jump(next) }
    }
    private func pageMenu() {
        let menu = NSMenu()
        for index in workspace.pages.indices(editor.document) {
            let count = editor.document.pages[index].marks.count
            let title = count == 0
                ? String(localized: "Page \(index + 1)", bundle: .sketto)
                : String(localized: "Page \(index + 1)  ·  Annotations: \(count)", bundle: .sketto)
            let item = menu.pick(title) { [weak self] in self?.jump(index) }
            item.state = editor.document.current == index ? .on : .off
        }
        popup(menu, below: workspace.pages.counter)
    }
    func deletePage() {
        prepare()
        guard editor.document.pages.count > 1 else { return }
        editor.edit(String(localized: "Delete Page", bundle: .sketto)) { $0.deletePage() }
    }

    func transform(_ title: String, _ action: (inout Sheet) throws -> Void) {
        prepare()
        editor.cancelCrop()
        editor.edit(title) { try action(&$0.page) }
        canvas.adjustSize(.fit)
    }
    func resize() {
        guard let window else { return }
        prepare()
        SizePanel(size: editor.page.size).present(on: window) { [weak self] size, _ in
            self?.transform(String(localized: "Resize", bundle: .sketto)) { try $0.resize(to: size) }
        }
    }
    @objc private func formatChanged() {
        footer.drag.format = format
        if !format.isPDF { UserDefaults.standard.set(format.rawValue, forKey: "format") }
    }
    private func temporaryFile() -> URL? {
        prepare()
        do {
            return try Delivery.file(document: editor.document, title: title, format: format, quality: quality)
        } catch { showError(error, window: window); return nil }
    }
    func share() {
        guard let url = temporaryFile() else { return }
        let picker = NSSharingServicePicker(items: [url])
        sharing = picker
        picker.show(relativeTo: header.share.bounds, of: header.share, preferredEdge: .minY)
    }
    func printPages() {
        prepare()
        do {
            let data = try Files.export(editor.document, format: .pdf)
            printDocument = PDFDocument(data: data)
            guard let op = printDocument?.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit,
                                                          autoRotate: true) else { throw SkettoError.encoding }
            op.run()
        } catch { showError(error, window: window) }
    }

    func export() {
        guard let window else { return }
        prepare()
        let panel = ExportPanel(title: title, format: format, hasPages: editor.document.pages.count > 1)
        panel.present(on: window) { [weak self] url, format, quality, only in
            guard let self else { return }
            do {
                let data = try Files.export(editor.document, format: format, quality: quality, annotatedOnly: only)
                try data.write(to: url, options: .atomic)
                self.format = format
                formatChanged()
                footer.flash(String(localized: "Exported", bundle: .sketto))
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            } catch { showError(error, window: window) }
        }
    }

    @discardableResult
    func save(asNew: Bool = false) -> Bool {
        prepare()
        var target = asNew ? nil : project
        if target == nil {
            let panel = NSSavePanel()
            panel.title = String(localized: "Save Sketto Document", bundle: .sketto)
            panel.message = String(localized: "The original image or PDF remains in this file, including anything you covered or pixelated. Use Export to create a copy for sharing.", bundle: .sketto)
            panel.allowedContentTypes = [Format.skt.type]
            panel.isExtensionHidden = false
            panel.nameFieldStringValue = Files.filename(title, format: .skt)
            guard panel.runModal() == .OK else { return false }
            target = panel.url
        }
        guard let url = target else { return false }
        do {
            let data = try Files.export(editor.document, format: .skt)
            try data.write(to: url, options: .atomic)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            project = url
            title = url.deletingPathExtension().lastPathComponent
            window?.title = app.isPreview ? "Sketto Preview — " + title : title
            window?.representedURL = url
            editor.timeline.markSaved()
            workspace.isNew = false
            changed()
            footer.flash(String(localized: "Saved", bundle: .sketto))
            return true
        } catch { showError(error, window: window); return false }
    }

    func confirmClose() -> Bool {
        prepare()
        guard editor.timeline.dirty else { return true }
        if app.pins.isPinned(self) { focus() }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = String(localized: "Save changes to “\(title)”?", bundle: .sketto)
        alert.informativeText = String(localized: "Save a Sketto document to edit your annotations later.", bundle: .sketto)
        alert.addButton(withTitle: String(localized: "Save", bundle: .sketto))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: .sketto)).keyEquivalent = "\u{1b}"
        let discard = alert.addButton(withTitle: String(localized: "Don’t Save", bundle: .sketto))
        discard.keyEquivalent = "d"
        discard.keyEquivalentModifierMask = .command
        discard.hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmClose() }
    func windowWillClose(_ notification: Notification) {
        workspace.tools.hide()
        app.closed(self)
    }
}
