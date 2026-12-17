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
    private var firstOpen = false
    let isPreview = Bundle.main.bundleIdentifier == "io.github.hiroki23.Sketto.preview"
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
        if !isPreview {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = symbol("viewfinder", 16, weight: .semibold)
            item.button?.toolTip = "Sketto"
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
            case .pinArea: self?.pins.capture()
            case .pinClipboard: self?.pins.paste()
            case .togglePins: self?.pins.toggleVisibility()
            }
        }
        if !isPreview || previewPinShortcuts { hotkeys.start() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !isPreview { NSApp.servicesProvider = self }
        if !firstOpen && editors.isEmpty {
            if isPreview { openExample() } else { blank() }
        }
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        let available = editors.filter { !pins.isPinned($0) }
        if !hasVisibleWindows || (pins.hasPins && !available.contains { $0.window?.isVisible == true }) {
            if let editor = available.last { editor.focus() }
            else { blank() }
        }
        return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        firstOpen = true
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
        if !fresh { empty?.window?.close() }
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
        NSApp.activate(ignoringOtherApps: true)
        editor.focus()
        return editor
    }

    func closed(_ editor: EditorWindow) {
        pins.closed(editor)
        editors.removeAll { $0 === editor }
        if editors.isEmpty { nextOrigin = .zero }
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
            NSApp.activate(ignoringOtherApps: true)
            open.focus()
            return
        }
        do {
            let doc = try Files.open(url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            present(doc, title: url.deletingPathExtension().lastPathComponent, url: url)
        } catch { showError(error, window: current?.window) }
    }

    func openExample() {
        do {
            guard let url = Bundle.sketto.url(forResource: "Shortcuts", withExtension: "skt") else {
                throw SkettoError.message(String(localized: "The sample is missing. Open the built Sketto.app to try it.", bundle: .sketto))
            }
            present(try Files.open(url), title: String(localized: "Keyboard Shortcuts (Sample)", bundle: .sketto))
            if isPreview, let editor = editors.last?.editor, let box = editor.marks.first(where: { $0.tool.isBox }) {
                editor.selection = [box.id]
                editor.update()
            }
        } catch { showError(error, window: current?.window) }
    }

    func preferences() {
        if settings == nil {
            settings = SettingsWindow(hotkeys: hotkeys)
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
