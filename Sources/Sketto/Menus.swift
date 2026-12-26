import AppKit

extension AppDelegate {
    func makeMainMenu() -> NSMenu {
        let bar = NSMenu()
        let app = bar.sub("Sketto")
        app.standard(String(localized: "About Sketto", bundle: .sketto), "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.line()
        updateItem = app.pick(String(localized: "Check for Updates…", bundle: .sketto)) { [weak self] in self?.updater.open() }
        app.line()
        app.pick(String(localized: "Settings…", bundle: .sketto), ",") { [weak self] in self?.preferences() }
        app.pick(String(localized: "Set Up Sketto…", bundle: .sketto)) { [weak self] in self?.showSetup() }
        let services = app.sub(String(localized: "Services", bundle: .sketto))
        NSApp.servicesMenu = services
        app.line()
        app.standard(String(localized: "Hide Sketto", bundle: .sketto), "h", #selector(NSApplication.hide(_:)))
        app.standard(String(localized: "Hide Others", bundle: .sketto), "h", #selector(NSApplication.hideOtherApplications(_:)), [.command, .option])
        app.standard(String(localized: "Show All", bundle: .sketto), "", #selector(NSApplication.unhideAllApplications(_:)))
        app.line()
        app.standard(String(localized: "Quit \(appName)", bundle: .sketto), "q", #selector(NSApplication.terminate(_:)))
        let shifted: NSEvent.ModifierFlags = [.command, .shift]
        let option: NSEvent.ModifierFlags = [.command, .option]
        let file = bar.sub(String(localized: "File", bundle: .sketto))
        file.pick(String(localized: "New Window", bundle: .sketto), "n") { [weak self] in self?.blank() }
        file.pick(String(localized: "New Canvas…", bundle: .sketto), "n", shifted) { [weak self] in self?.blankCustom() }
        file.pick(String(localized: "Open…", bundle: .sketto), "o") { [weak self] in self?.openFiles() }
        file.sub(String(localized: "Open Recent", bundle: .sketto)).delegate = self
        file.line()
        file.standard(String(localized: "Close", bundle: .sketto), "w", #selector(NSWindow.performClose(_:)))
        file.edit(String(localized: "Save", bundle: .sketto), "s") { $0.save() }
        file.edit(String(localized: "Save As…", bundle: .sketto), "s", shifted) { $0.save(asNew: true) }
        file.edit(String(localized: "Export…", bundle: .sketto), "e") { $0.export() }
        file.line()
        file.standard(String(localized: "Page Setup…", bundle: .sketto), "p", #selector(NSApplication.runPageLayout(_:)), shifted)
        file.edit(String(localized: "Print…", bundle: .sketto), "p") { $0.printPages() }

        let edit = bar.sub(String(localized: "Edit", bundle: .sketto))
        edit.pick(String(localized: "Undo", bundle: .sketto), "z", enabled: { [weak self] in
            self?.textEditor?.undoManager?.canUndo ?? (self?.current?.editor.timeline.undoName != nil)
        }) { [weak self] in
            if let view = self?.textEditor { view.undoManager?.undo() } else { self?.current?.history(undo: true) }
        }
        edit.pick(String(localized: "Redo", bundle: .sketto), "z", shifted, enabled: { [weak self] in
            self?.textEditor?.undoManager?.canRedo ?? (self?.current?.editor.timeline.redoName != nil)
        }) { [weak self] in
            if let view = self?.textEditor { view.undoManager?.redo() } else { self?.current?.history(undo: false) }
        }
        edit.line()
        edit.pick(String(localized: "Cut", bundle: .sketto), "x") { [weak self] in
            if let view = self?.textEditor { view.cut(nil) } else { self?.current?.copy(cut: true) }
        }
        edit.pick(String(localized: "Copy", bundle: .sketto), "c") { [weak self] in
            if let view = self?.textEditor { view.copy(nil) } else { self?.current?.copy() }
        }
        edit.edit(String(localized: "Copy Image", bundle: .sketto), "c", shifted) { $0.copy(full: true) }
        edit.pick(String(localized: "Paste", bundle: .sketto), "v") { [weak self] in
            if let view = self?.textEditor { view.paste(nil) }
            else if let window = self?.current { window.paste() }
            else { self?.receive(.general) }
        }
        edit.pick(String(localized: "Select All", bundle: .sketto), "a") { [weak self] in
            if let view = self?.textEditor { view.selectAll(nil) }
            else if let editor = self?.current?.editor {
                editor.selection = Set(editor.marks.map(\.id))
                editor.update()
            }
        }
        edit.edit(String(localized: "Duplicate", bundle: .sketto), "d", when: { !$0.editor.selection.isEmpty }) { $0.editor.paste($0.editor.selected) }
        edit.edit(String(localized: "Delete", bundle: .sketto), when: { !$0.editor.selection.isEmpty }) { $0.editor.removeSelection() }
        edit.line()
        edit.edit(String(localized: "Bring to Front", bundle: .sketto), "]", when: { !$0.editor.selection.isEmpty }) { $0.editor.arrange(front: true) }
        edit.edit(String(localized: "Send to Back", bundle: .sketto), "[", when: { !$0.editor.selection.isEmpty }) { $0.editor.arrange(front: false) }
        edit.edit(String(localized: "Clear All Annotations", bundle: .sketto), when: { !$0.editor.marks.isEmpty }) { window in
            window.prepare()
            window.editor.edit(String(localized: "Clear Annotations", bundle: .sketto)) { $0.page.marks.removeAll() }
        }

        let view = bar.sub(String(localized: "View", bundle: .sketto))
        view.edit(String(localized: "Zoom In", bundle: .sketto), "+") { $0.canvas.zoomBy(1.25) }
        view.edit(String(localized: "Zoom Out", bundle: .sketto), "-") { $0.canvas.zoomBy(0.8) }
        view.edit(String(localized: "Actual Size", bundle: .sketto), "1") { $0.canvas.adjustSize(.manual(1)) }
        view.edit(String(localized: "Zoom to Fit", bundle: .sketto), "0") { $0.canvas.adjustSize(.fit) }
        view.edit(String(localized: "Fit Page Width", bundle: .sketto)) { $0.canvas.adjustSize(.width) }
        let zoom = view.sub(String(localized: "Zoom", bundle: .sketto))
        for number in [25, 50, 75, 100, 150, 200, 400, 800] {
            zoom.edit("\(number)%") { $0.canvas.adjustSize(.manual(CGFloat(number) / 100)) }
        }
        view.line()
        view.edit(String(localized: "Pin Image", bundle: .sketto), "p", option, when: { $0.editor.crop == nil }) {
            $0.app.pins.pin($0)
        }
        view.edit(String(localized: "Previous Page", bundle: .sketto), "[", shifted, when: { $0.editor.document.pages.count > 1 }) { $0.stepPage(forward: false) }
        view.edit(String(localized: "Next Page", bundle: .sketto), "]", shifted, when: { $0.editor.document.pages.count > 1 }) { $0.stepPage(forward: true) }
        view.standard(String(localized: "Enter Full Screen", bundle: .sketto), "f", #selector(NSWindow.toggleFullScreen(_:)), [.command, .control])

        let image = bar.sub(String(localized: "Image", bundle: .sketto))
        image.edit(String(localized: "Rotate Clockwise", bundle: .sketto), "r") { $0.transform(String(localized: "Rotate Right", bundle: .sketto)) { try $0.rotate(clockwise: true) } }
        image.edit(String(localized: "Rotate Counterclockwise", bundle: .sketto), "r", shifted) { $0.transform(String(localized: "Rotate Left", bundle: .sketto)) { try $0.rotate(clockwise: false) } }
        image.edit(String(localized: "Flip Horizontal", bundle: .sketto), "f", shifted) { $0.transform(String(localized: "Flip Horizontal", bundle: .sketto)) { try $0.flip(vertical: false) } }
        image.edit(String(localized: "Flip Vertical", bundle: .sketto)) { $0.transform(String(localized: "Flip Vertical", bundle: .sketto)) { try $0.flip(vertical: true) } }
        image.edit(String(localized: "Resize…", bundle: .sketto)) { $0.resize() }
        image.line()
        image.edit(String(localized: "Delete Current Page", bundle: .sketto), when: { $0.editor.document.pages.count > 1 }) { $0.deletePage() }
        let tools = bar.sub(String(localized: "Tools", bundle: .sketto))
        for tool in Tool.allCases {
            tools.edit(tool.title, tool.key, option) { $0.choose(tool) }
        }
        tools.edit(String(localized: "Numbered Stamp", bundle: .sketto), "n", option) {
            $0.prepare()
            $0.editor.selectSteps()
        }
        tools.line()
        let thickness = tools.sub(String(localized: "Tool Size", bundle: .sketto))
        for (i, name) in ToolSizes.labels.enumerated() {
            thickness.edit(name, String(i + 1), option, when: { $0.editor.canSetSize }) { window in
                window.prepare()
                window.editor.setSize(i)
            }
        }
        tools.edit(String(localized: "Color and Style…", bundle: .sketto)) { $0.workspace.tools.showPalette() }
        let capture = NSMenuItem()
        bar.addItem(capture)
        capture.submenu = captureMenu()
        let share = bar.sub(String(localized: "Share", bundle: .sketto))
        share.edit(String(localized: "Share…", bundle: .sketto)) { $0.share() }
        share.edit(String(localized: "Copy Image", bundle: .sketto)) { $0.copy(full: true) }
        let windows = bar.sub(String(localized: "Window", bundle: .sketto))
        windows.standard(String(localized: "Minimize", bundle: .sketto), "m", #selector(NSWindow.performMiniaturize(_:)))
        windows.standard(String(localized: "Zoom", bundle: .sketto), "", #selector(NSWindow.performZoom(_:)))
        windows.line()
        windows.standard(String(localized: "Bring All to Front", bundle: .sketto), "", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = windows
        let help = bar.sub(String(localized: "Help", bundle: .sketto))
        help.pick(String(localized: "Sketto Help", bundle: .sketto)) { [weak self] in self?.showGuide() }
        help.pick(String(localized: "Open Sample Document", bundle: .sketto)) { [weak self] in self?.openExample() }
        NSApp.helpMenu = help
        return bar
    }

    var textEditor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    func captureMenu(toolbar: Bool = false, pinsFirst: Bool = false) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Capture", bundle: .sketto))
        if pinsFirst {
            pins.addCommands(to: menu)
            menu.line()
        }
        for mode in CaptureMode.allCases {
            let shortcut = mode.shortcut
            let title = mode == .pointer ? String(localized: "\(mode.title) (2-second delay)", bundle: .sketto) : mode.title
            let item = menu.pick(title, shortcut.0, shortcut.1, icon: mode.icon, enabled: { [weak self] in
                mode != .repeatRegion || self?.captures.previous != nil
            }) { [weak self] in
                if mode == .pointer { self?.captures.start(.pointer, delayedPointer: true) }
                else { self?.capture(mode) }
            }
            if mode == .region { item.representedObject = ShortcutAction.region }
            if mode == .pointer { item.representedObject = ShortcutAction.pointer }
        }
        menu.line()
        let clipboard = menu.pick(String(localized: "Edit from Clipboard", bundle: .sketto), icon: "doc.on.clipboard") { [weak self] in self?.receive(.general) }
        clipboard.representedObject = ShortcutAction.clipboard
        if !pinsFirst { pins.addCommands(to: menu) }
        if toolbar {
            menu.line()
            menu.pick(String(localized: "Open Image or PDF…", bundle: .sketto), icon: "folder") { [weak self] in self?.openFiles() }
            menu.pick(String(localized: "New Canvas…", bundle: .sketto), icon: "square.and.pencil") { [weak self] in self?.blankCustom() }
        }
        return menu
    }

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        if captures.busy {
            menu.pick(String(localized: "Cancel Capture", bundle: .sketto), icon: "xmark.circle") { [weak self] in self?.captures.cancel() }
            menu.line()
        }
        let capture = captureMenu(toolbar: true, pinsFirst: true)
        for item in capture.items {
            capture.removeItem(item)
            if let action = item.representedObject as? ShortcutAction {
                let key = hotkeys.hint(action)
                if !key.isEmpty {
                    item.title = action == .pointer
                        ? String(localized: "\(item.title)  \(key) for instant capture", bundle: .sketto)
                        : item.title + "  " + key
                }
            }
            item.keyEquivalent = ""
            menu.addItem(item)
        }
        menu.line()
        menu.pick(String(localized: "Show Sketto", bundle: .sketto)) { [weak self] in self?.showEditor() }
        if isPreview {
            menu.pick(String(localized: "Open Sample Document", bundle: .sketto)) { [weak self] in self?.openExample() }
        }
        menu.pick(updater.title) { [weak self] in self?.updater.open() }
        menu.pick(String(localized: "Set Up Sketto…", bundle: .sketto)) { [weak self] in self?.showSetup() }
        menu.pick(String(localized: "Settings…", bundle: .sketto), ",") { [weak self] in self?.preferences() }
        menu.standard(String(localized: "Quit \(appName)", bundle: .sketto), "q", #selector(NSApplication.terminate(_:)))
        return menu
    }

    func showGuide() {
        let guide = NSAlert()
        guide.messageText = String(localized: "Sketto Help", bundle: .sketto)
        guide.informativeText = String(localized: "help.guide", defaultValue: """
        \(hotkeys.hint(.region))  Drag to capture. Press Space for windows.
        \(hotkeys.hint(.pointer))  Capture the window under the pointer.
        \(hotkeys.hint(.clipboard))  Edit an image from the clipboard.

        A Arrow   T Text   R Rectangle   U Rounded   O Ellipse
        L Line   M Pen   I Highlighter   S Stamp   N Step
        X Pixelate   B Black Out   K Crop   V Select

        Set the color and size for new marks at the bottom left. Right-click an annotation to edit just that item.

        Hold ⇧ to constrain angles or ⌥ to reverse an arrow. Drag an annotation to move it. Double-click text or a stamp label to edit it, then press ⌘↩ to finish.

        ⇧⌘C Copy Image   ⌘E Export   ⌘S Save
        Drag the tab at the bottom to share an image with another app.
        """, bundle: .sketto)
        guide.runModal()
    }
}

extension NSMenu {
    @MainActor
    func edit(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
              when: @escaping (EditorWindow) -> Bool = { _ in true }, action: @escaping (EditorWindow) -> Void) {
        func current() -> EditorWindow? { (NSApp.delegate as? AppDelegate)?.current }
        pick(title, key, mods, enabled: { current().map(when) ?? false }) {
            if let window = current() { action(window) }
        }
    }
}
