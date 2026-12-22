import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let captures = CaptureManager()
    private var previewPinShortcuts: Bool {
        isPreview && Bundle.main.object(forInfoDictionaryKey: "SkettoPreviewPinShortcuts") as? Bool == true
    }
    lazy var hotkeys = Hotkeys(actions: previewPinShortcuts ? ShortcutAction.pinActions : ShortcutAction.allCases)
    lazy var pins = PinController(app: self)
    private var status: NSStatusItem?
    private var editors: [EditorWindow] = []
    private var nextOrigin = CGPoint.zero
    private var settings: SettingsWindow?
    private var openedFiles = false
    let isPreview = ["io.github.hiroki23.Sketto.preview", "io.github.hiroki23.Sketto.preview.sample"]
        .contains(Bundle.main.bundleIdentifier ?? "")
    var usesMenuBar: Bool { !isPreview || previewPinShortcuts }
    var initialPolicy: NSApplication.ActivationPolicy {
        usesMenuBar && !UserDefaults.standard.bool(forKey: "alwaysShowInDock") ? .accessory : .regular
    }
    // A pinned editor still owns its document. Only open editors, including
    // minimized ones, need a Dock entry. Settings and capture panels do not.
    var hasOpenEditor: Bool { editors.contains { !pins.isPinned($0) } }

    // A preview can enter the Dock long after launch. Use this bundle's artwork
    // even when Launch Services still has another development build registered.
    private func applyPreviewIcon() {
        guard isPreview, let url = Bundle.main.url(forResource: "PreviewIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = icon
    }

    func updateDock() {
        guard status != nil else { return }
        let policy: NSApplication.ActivationPolicy = hasOpenEditor ? .regular : initialPolicy
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if policy == .regular { applyPreviewIcon() }
    }

    var current: EditorWindow? {
        let active = NSApp.keyWindow ?? NSApp.mainWindow
        return editors.first { $0.window === active }
    }

    override init() {
        UserDefaults.standard.register(defaults: ["quality": 0.92, "timerSeconds": 5, "format": "png"])
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        if usesMenuBar {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = symbol(isPreview ? "square.on.square" : "viewfinder", 16, weight: .semibold)
            let name = isPreview ? "Sketto Preview" : "Sketto"
            item.button?.toolTip = name
            item.button?.setAccessibilityLabel(name)
            let menu = NSMenu(title: "Sketto")
            menu.delegate = self
            item.menu = menu
            status = item
        }
        captures.onImage = { [weak self] image in
            self?.present(Document(Sheet(paper: Paper(image))), title: Files.snapshotName())
        }
        captures.onCountdown = { [weak self] count in
            self?.status?.button?.title = count.map { " \($0)" } ?? ""
        }
        hotkeys.perform = { [weak self] action in
            guard NSApp.modalWindow == nil else { return }
            switch action {
            case .region: self?.capture(.region)
            case .pointer: self?.capture(.pointer)
            case .clipboard: self?.receive(.general)
            case .repeatRegion: self?.capture(.repeatRegion)
            case .display: self?.capture(.display)
            case .pinArea: self?.pins.capture(fromShortcut: true)
            case .pinClipboard: self?.pins.paste()
            case .togglePins: self?.pins.toggleVisibility()
            }
        }
        if usesMenuBar { hotkeys.start() }
    }

    // Read the launch event while AppKit is delivering it. Being registered as
    // a login item doesn't tell us whether the user opened the app this time.
    static func opensEditorOnLaunch(event: NSAppleEventDescriptor?, isDefault: Bool) -> Bool {
        guard let event else { return isDefault }
        guard event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason != keyAELaunchedAsLogInItem && reason != keyAELaunchedAsServiceItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isDefault = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        applyPreviewIcon()
        if !isPreview { NSApp.servicesProvider = self }
        guard !openedFiles, editors.isEmpty, Self.opensEditorOnLaunch(event: event, isDefault: isDefault) else { return }
        if usesMenuBar { showEditor() } else { openExample() }
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // A settings window, a pin or a minimized editor can all count as visible.
        showEditor()
        return false
    }
    func showEditor() {
        let available = editors.filter { !pins.isPinned($0) }
        let front = NSApp.orderedWindows.compactMap { $0.windowController as? EditorWindow }
            .first { candidate in available.contains { $0 === candidate } }
        if let editor = front ?? available.last { editor.bringForward() }
        else { blank() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        openedFiles = true
        urls.forEach { open($0) }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for editor in editors where !editor.confirmClose() { return .terminateCancel }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        pins.removeAll()
        captures.cancel()
        hotkeys.stop()
        Delivery.removeStagedFiles()
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }

    func blank(_ size: CGSize = CGSize(width: 1000, height: 680), clear: Bool = false, welcome: Bool = true) {
        do {
            try present(Document(Sheet.blank(size: size, clear: clear)), title: String(localized: "Untitled", bundle: .sketto), fresh: welcome)
        } catch { showError(error) }
    }
    func blankCustom() {
        if current == nil { blank() }
        guard let window = current?.window else { return }
        SizePanel(size: CGSize(width: 1000, height: 680), newFile: true).present(on: window) { [weak self] size, clear in
            self?.blank(size, clear: clear, welcome: false)
        }
    }

    @discardableResult
    func present(_ document: Document, title: String, url: URL? = nil, fresh: Bool = false) -> EditorWindow {
        let empty = editors.first { $0.isUnused && $0.window?.attachedSheet == nil && !pins.isPinned($0) }
        let oldFrame = !fresh ? empty?.window?.frame : nil
        let editor = EditorWindow(app: self, document: document, title: title, url: url, fresh: fresh)
        if let oldFrame { editor.window?.setFrame(oldFrame, display: false) }
        else if !editors.isEmpty {
            if nextOrigin == .zero, let prior = editors.last?.window?.frame {
                nextOrigin = CGPoint(x: prior.minX + 22, y: prior.maxY - 22)
            }
            nextOrigin = editor.window?.cascadeTopLeft(from: nextOrigin) ?? .zero
        } else if UserDefaults.standard.string(forKey: "NSWindow Frame Sketto.editor") == nil {
            editor.window?.center()
        }
        editors.append(editor)
        if !fresh { empty?.window?.close() }
        editor.focus()
        return editor
    }

    func closed(_ editor: EditorWindow) {
        pins.closed(editor)
        editors.removeAll { $0 === editor }
        if editors.isEmpty { nextOrigin = .zero }
        updateDock()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        pins.fitToScreens()
    }

    func capture(_ mode: CaptureMode) {
        current?.prepare()
        captures.start(mode)
    }

    func receive(_ board: NSPasteboard, acceptText: Bool = false) {
        let urls = Clipboard.urls(board)
        if !urls.isEmpty { urls.forEach { open($0) }; return }
        do {
            let doc = try Clipboard.read(board)
            present(doc, title: Files.snapshotName(String(localized: "Pasted Image", bundle: .sketto)))
        } catch {
            if acceptText, let s = board.string(forType: .string), !s.isEmpty, let current {
                current.pasteText(s)
            } else {
                NSApp.activate(ignoringOtherApps: true)
                showError(error, window: current?.window)
            }
        }
    }

    func openFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = String(localized: "Open an Image, PDF, or Sketto Document", bundle: .sketto)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, Format.skt.type]
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }
    func open(_ url: URL) {
        if let open = editors.first(where: { $0.project?.standardizedFileURL == url.standardizedFileURL }) {
            open.focus()
            return
        }
        do {
            let doc = try Files.open(url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            present(doc, title: url.deletingPathExtension().lastPathComponent, url: url)
        } catch { showError(error, window: current?.window) }
    }

    func openExample(asPin: Bool = false) {
        do {
            guard let url = Bundle.sketto.url(forResource: "Shortcuts", withExtension: "skt") else {
                throw SkettoError.message(String(localized: "The sample is missing. Open the built Sketto.app to try it.", bundle: .sketto))
            }
            let document = try Files.open(url)
            if asPin {
                // Exercise the same completion as a screenshot, without reading the screen.
                let finish = pins.captureDestination(fromShortcut: false)
                try finish?(document.page.rendered(), nil)
                return
            }
            present(document, title: String(localized: "Keyboard Shortcuts (Sample)", bundle: .sketto))
            if isPreview, let editor = editors.last?.editor, let box = editor.marks.first(where: { $0.tool.isBox }) {
                editor.selection = [box.id]
                editor.update()
            }
        } catch { showError(error, window: current?.window) }
    }

    func preferences() {
        if settings == nil {
            settings = SettingsWindow(hotkeys: hotkeys, menuBarApp: usesMenuBar ? self : nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.showWindow(nil)
        settings?.window?.makeKeyAndOrderFront(nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let source = menu === status?.menu ? statusMenu() : recentMenu()
        menu.removeAllItems()
        for item in source.items {
            source.removeItem(item)
            menu.addItem(item)
        }
    }
    func recentMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Open Recent", bundle: .sketto))
        let urls = NSDocumentController.shared.recentDocumentURLs
        if urls.isEmpty { menu.pick(String(localized: "No Recent Documents", bundle: .sketto), enabled: { false }) {} }
        for url in urls {
            menu.pick(url.lastPathComponent) { [weak self] in self?.open(url) }.toolTip = url.path
        }
        if !urls.isEmpty {
            menu.line()
            menu.pick(String(localized: "Clear Menu", bundle: .sketto)) { NSDocumentController.shared.clearRecentDocuments(nil) }
        }
        return menu
    }
}
