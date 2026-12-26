import AppKit
import ServiceManagement

// The system is the source of truth. Tests can exercise the controls without
// registering the test runner or opening System Settings on the developer's Mac.
@MainActor
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func showLoginItems()
}

extension SMAppService: LoginItemService {
    func showLoginItems() { Self.openSystemSettingsLoginItems() }
}

/// macOS keeps one login item per app and refuses a copy signed differently, as versions up to
/// 0.2.1 were. Its error only says "Operation not permitted", so explain what clears it.
@MainActor
func showLoginProblem(_ item: any LoginItemService, window: NSWindow?) {
    let alert = NSAlert()
    alert.messageText = String(localized: "Sketto couldn’t be set to open at login", bundle: .sketto)
    alert.informativeText = String(localized: "An older version may still be in the list. In Login Items, select Sketto and click –. Then turn this on again.", bundle: .sketto)
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "Open Login Items", bundle: .sketto))
    alert.addButton(withTitle: String(localized: "Cancel", bundle: .sketto))
    let answer: (NSApplication.ModalResponse) -> Void = { if $0 == .alertFirstButtonReturn { item.showLoginItems() } }
    if let window, window.attachedSheet == nil { alert.beginSheetModal(for: window, completionHandler: answer) }
    else { answer(alert.runModal()) }
}

@MainActor
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let hotkeys: Hotkeys
    private var fields = [ShortcutAction: ActionButton]()
    private var clear = [ShortcutAction: GlyphButton]()
    private let enabled = NSButton(checkboxWithTitle: String(localized: "Enable shortcuts while using other apps", bundle: .sketto), target: nil, action: nil)
    private let pinShortcuts = NSButton(checkboxWithTitle: String(localized: "Use pin shortcuts", bundle: .sketto), target: nil, action: nil)
    private let cursor = NSButton(checkboxWithTitle: String(localized: "Include the pointer in screenshots", bundle: .sketto), target: nil, action: nil)
    private let seconds = NSPopUpButton()
    private let hint = label("", size: 11.5, color: .secondaryLabelColor)
    private var recording: ShortcutAction?
    private var monitor: Any?
    private weak var menuBarApp: AppDelegate?
    private let loginItem: any LoginItemService
    private let login = NSButton(checkboxWithTitle: String(localized: "Open in the menu bar at login", bundle: .sketto), target: nil, action: nil)
    private let dock = NSButton(checkboxWithTitle: String(localized: "Show in Dock only while editing", bundle: .sketto), target: nil, action: nil)
    private let updates = NSButton(checkboxWithTitle: String(localized: "Tell me about new versions (checks GitHub once a day)", bundle: .sketto), target: nil, action: nil)
    private let approval = label(String(localized: "Allow in System Settings", bundle: .sketto), size: 11.5, color: .secondaryLabelColor, alignment: .right)

    init(hotkeys: Hotkeys, menuBarApp: AppDelegate? = nil,
         loginItem: any LoginItemService = SMAppService.mainApp) {
        self.hotkeys = hotkeys
        self.menuBarApp = menuBarApp
        self.loginItem = loginItem
        let shortcutsTop: CGFloat = menuBarApp == nil ? 0 : 133
        let firstPin = hotkeys.actions.firstIndex(where: \.isPin)
        let rowHeight: CGFloat = 32
        let shortcutsBottom = shortcutsTop + 81 + CGFloat(hotkeys.actions.count + (firstPin == nil ? 0 : 1)) * rowHeight
        let frame = CGRect(x: 0, y: 0, width: 496, height: shortcutsBottom + 191)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        hotkeys.onLayoutChange = { [weak self] in self?.refresh() }
        w.title = menuBarApp?.isPreview == true ? String(localized: "Sketto Preview Settings", bundle: .sketto)
            : String(localized: "Sketto Settings", bundle: .sketto)
        let root = FlippedView(frame: frame)
        w.contentView = root
        if menuBarApp != nil {
            root.put(label(String(localized: "Startup and Dock", bundle: .sketto), size: 14, weight: .semibold), 25, 15, 440, 24)
            login.target = self
            login.action = #selector(toggleLogin)
            root.put(login, 25, 43, 274, 24)
            root.put(approval, 299, 43, 172, 24)
            dock.target = self
            dock.action = #selector(toggleDock)
            root.put(dock, 25, 71, 446, 24)
            updates.target = self
            updates.action = #selector(toggleUpdates)
            updates.state = menuBarApp?.updater.automatic == true ? .on : .off
            updates.toolTip = String(localized: "Sketto asks GitHub for the latest version number. It sends no personal data.", bundle: .sketto)
            root.put(updates, 25, 99, 446, 24)
            let divider = NSBox()
            divider.boxType = .separator
            root.put(divider, 24, shortcutsTop, 448, 1)
            refreshStartup()
        }
        root.put(label(String(localized: "Keyboard Shortcuts", bundle: .sketto), size: 14, weight: .semibold), 25, shortcutsTop + 15, 220, 24)
        enabled.target = self
        enabled.action = #selector(toggle)
        root.put(enabled, 25, shortcutsTop + 46, 451, 24)
        var y = shortcutsTop + 81
        for (i, a) in hotkeys.actions.enumerated() {
            if i == firstPin {
                pinShortcuts.target = self
                pinShortcuts.action = #selector(togglePinShortcuts)
                pinShortcuts.toolTip = String(localized: "Point at a pin and press ⌘W to close it, even in another app.", bundle: .sketto)
                root.put(pinShortcuts, 25, y + 3, 446, 24)
                y += rowHeight
            }
            root.put(label(a.name, size: 13), 45, y + 5, 232, 24)
            let button = ActionButton("", help: String(localized: "Change shortcut for \(a.name)", bundle: .sketto)) { [weak self] in self?.record(a) }
            fields[a] = root.put(button, 280, y, 150, 31)
            let remove = GlyphButton("xmark.circle", help: String(localized: "Clear shortcut for \(a.name)", bundle: .sketto), size: 13) { [weak self] in
                self?.stopRecording()
                self?.hotkeys.set(a, to: nil)
                self?.refresh()
            }
            clear[a] = root.put(remove, 435, y, 30, 30)
            y += rowHeight
        }
        root.put(hint, 28, shortcutsBottom + 5, 440, 22)
        let reset = ActionButton(String(localized: "Reset Defaults", bundle: .sketto)) { [weak self] in
            self?.stopRecording()
            self?.hotkeys.reset()
            self?.refresh()
        }
        root.put(reset, 320, shortcutsBottom + 32, 146, 31)
        if menuBarApp != nil {
            let behavior = ActionButton(String(localized: "Pin Settings…", bundle: .sketto)) { [weak self] in
                guard let self, let window = self.window else { return }
                self.stopRecording()
                PinSettings.present(on: window)
            }
            root.put(behavior, 22, shortcutsBottom + 32, 215, 31)
        }
        let line = NSBox()
        line.boxType = .separator
        root.put(line, 24, shortcutsBottom + 72, 448, 1)
        root.put(label(String(localized: "Capture", bundle: .sketto), size: 14, weight: .semibold), 25, shortcutsBottom + 84, 110, 24)
        root.put(label(String(localized: "Timer delay", bundle: .sketto), size: 13), 28, shortcutsBottom + 118, 190, 24)
        seconds.addItems(withTitles: [
            String(localized: "3 seconds", bundle: .sketto),
            String(localized: "5 seconds", bundle: .sketto),
            String(localized: "10 seconds", bundle: .sketto)])
        seconds.selectItem(at: [3, 5, 10].firstIndex(of: UserDefaults.standard.integer(forKey: "timerSeconds")) ?? 1)
        seconds.target = self
        seconds.action = #selector(setTimer)
        root.put(seconds, 346, shortcutsBottom + 111, 118, 30)
        cursor.state = UserDefaults.standard.bool(forKey: "showPointer") ? .on : .off
        cursor.target = self
        cursor.action = #selector(toggleCursor)
        root.put(cursor, 25, shortcutsBottom + 146, 445, 25)
        refresh()
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refreshStartup() {
        guard menuBarApp != nil else { return }
        let status = loginItem.status
        login.state = status == .enabled ? .on : .off
        approval.isHidden = status != .requiresApproval
        dock.state = UserDefaults.standard.bool(forKey: "alwaysShowInDock") ? .off : .on
    }

    @objc private func toggleLogin() {
        let enable = login.state == .on
        let status = loginItem.status
        defer { refreshStartup() }
        do {
            if enable && status != .requiresApproval && status != .enabled { try loginItem.register() }
            if !enable && status == .enabled { try loginItem.unregister() }
        } catch {
            guard enable else { showError(error, window: window); return }
            guard loginItem.status == .requiresApproval else { showLoginProblem(loginItem, window: window); return }
        }
        if enable && loginItem.status == .requiresApproval { loginItem.showLoginItems() }
    }

    @objc private func toggleDock() {
        UserDefaults.standard.set(dock.state == .off, forKey: "alwaysShowInDock")
        menuBarApp?.updateDock()
    }

    @objc private func toggleUpdates() { menuBarApp?.updater.automatic = updates.state == .on }

    private func refresh() {
        enabled.state = hotkeys.disabled ? .off : .on
        pinShortcuts.isEnabled = !hotkeys.disabled
        pinShortcuts.state = hotkeys.pinShortcutsEnabled ? .on : .off
        for (a, button) in fields {
            button.title = recording == a ? String(localized: "Press keys…", bundle: .sketto) : (hotkeys.label(a) ?? String(localized: "None", bundle: .sketto))
            button.isEnabled = hotkeys.isEnabled(a)
            button.contentTintColor = recording == nil && hotkeys.conflict(a) ? .systemRed : nil
            clear[a]?.isHidden = !button.isEnabled || hotkeys.shortcut(a) == nil
        }
        let conflicts = fields.keys.contains(where: hotkeys.conflict)
        hint.textColor = conflicts && recording == nil ? .systemRed : .secondaryLabelColor
        if recording != nil { hint.stringValue = String(localized: "Press ⌘, ⌃ or ⌥ with a letter or number. Press Esc to cancel.", bundle: .sketto) }
        else if conflicts { hint.stringValue = String(localized: "Shortcuts in red are in use. Choose another key combination.", bundle: .sketto) }
        else if pinShortcuts.superview != nil && !hotkeys.isEnabled(.pinArea) {
            hint.stringValue = String(localized: "You can still pin images from the Capture menu.", bundle: .sketto)
        }
        else { hint.stringValue = String(localized: "Click a shortcut to change it. Keep Sketto open to use shortcuts.", bundle: .sketto) }
    }

    @objc private func toggle() { stopRecording(); hotkeys.disabled = enabled.state != .on; refresh() }
    @objc private func togglePinShortcuts() {
        stopRecording()
        hotkeys.pinShortcutsEnabled = pinShortcuts.state == .on
        refresh()
    }
    @objc private func setTimer() { UserDefaults.standard.set([3, 5, 10][seconds.indexOfSelectedItem], forKey: "timerSeconds") }
    @objc private func toggleCursor() { UserDefaults.standard.set(cursor.state == .on, forKey: "showPointer") }

    private func record(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        hotkeys.suspend()
        refresh()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true else { return event }
            if event.keyCode == 53 { self.stopRecording(); return nil }
            let flags = event.modifierFlags
            guard !flags.intersection([.command, .option, .control]).isEmpty,
                  let text = event.characters(byApplyingModifiers: [])?.uppercased(), text.count == 1,
                  text.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains)
            else { NSSound.beep(); return nil }
            let key = Shortcut(Int(event.keyCode), text, flags, physical: action == .pinArea)
            self.stopRecording()
            self.hotkeys.set(action, to: key)
            self.refresh()
            return nil
        }
    }
    private func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        recording = nil
        hotkeys.register()
        refresh()
    }
    func windowDidBecomeKey(_ notification: Notification) { refreshStartup() }
    func windowDidResignKey(_ notification: Notification) { stopRecording() }
    func windowWillClose(_ notification: Notification) { stopRecording() }
}
