import AppKit

@MainActor
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let hotkeys: Hotkeys
    private var fields = [ShortcutAction: ActionButton]()
    private var clear = [ShortcutAction: GlyphButton]()
    private let enabled = NSButton(checkboxWithTitle: String(localized: "Enable shortcuts while using other apps", bundle: .sketto), target: nil, action: nil)
    private let cursor = NSButton(checkboxWithTitle: String(localized: "Include the pointer in screenshots", bundle: .sketto), target: nil, action: nil)
    private let seconds = NSPopUpButton()
    private let hint = label("", size: 11.5, color: .secondaryLabelColor)
    private var recording: ShortcutAction?
    private var monitor: Any?

    init(hotkeys: Hotkeys, menuBarApp: AppDelegate? = nil) {
        self.hotkeys = hotkeys
        let shortcutsBottom = 81 + CGFloat(hotkeys.actions.count * 36)
        let frame = CGRect(x: 0, y: 0, width: 496, height: shortcutsBottom + 191)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        hotkeys.onLayoutChange = { [weak self] in self?.refresh() }
        w.title = String(localized: "Sketto Settings", bundle: .sketto)
        let root = FlippedView(frame: frame)
        w.contentView = root
        root.put(label(String(localized: "Keyboard Shortcuts", bundle: .sketto), size: 14, weight: .semibold), 25, 15, 220, 24)
        enabled.state = hotkeys.disabled ? .off : .on
        enabled.target = self
        enabled.action = #selector(toggle)
        root.put(enabled, 25, 46, 451, 24)
        for (i, a) in hotkeys.actions.enumerated() {
            let y = 81 + CGFloat(i * 36)
            root.put(label(a.name, size: 13), 29, y + 5, 270, 24)
            let button = ActionButton("", help: String(localized: "Change shortcut for \(a.name)", bundle: .sketto)) { [weak self] in self?.record(a) }
            fields[a] = root.put(button, 280, y, 150, 31)
            let remove = GlyphButton("xmark.circle", help: String(localized: "Clear shortcut for \(a.name)", bundle: .sketto), size: 13) { [weak self] in
                self?.stopRecording()
                self?.hotkeys.set(a, to: nil)
                self?.refresh()
            }
            clear[a] = root.put(remove, 435, y, 30, 30)
        }
        root.put(hint, 28, shortcutsBottom + 5, 440, 22)
        let reset = ActionButton(String(localized: "Reset Defaults", bundle: .sketto)) { [weak self] in
            self?.stopRecording()
            self?.hotkeys.reset()
            self?.refresh()
        }
        root.put(reset, 320, shortcutsBottom + 32, 146, 31)
        if let menuBarApp {
            let behavior = ActionButton(String(localized: "Menu Bar and Pins…", bundle: .sketto)) { [weak self, weak menuBarApp] in
                guard let self, let window = self.window, let menuBarApp else { return }
                self.stopRecording()
                PinSettings.present(on: window, app: menuBarApp)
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

    private func refresh() {
        for (a, button) in fields {
            button.title = recording == a ? String(localized: "Press keys…", bundle: .sketto) : (hotkeys.label(a) ?? String(localized: "None", bundle: .sketto))
            button.isEnabled = !hotkeys.disabled
            button.contentTintColor = recording == nil && hotkeys.conflict(a) ? .systemRed : nil
            clear[a]?.isEnabled = !hotkeys.disabled && hotkeys.shortcut(a) != nil
        }
        let conflicts = fields.keys.contains(where: hotkeys.conflict)
        hint.textColor = conflicts && recording == nil ? .systemRed : .secondaryLabelColor
        if recording != nil { hint.stringValue = String(localized: "Press ⌘, ⌃ or ⌥ with a letter or number. Press Esc to cancel.", bundle: .sketto) }
        else if conflicts { hint.stringValue = String(localized: "Shortcuts in red are in use. Choose another key combination.", bundle: .sketto) }
        else { hint.stringValue = String(localized: "Click a shortcut to change it. Keep Sketto open to use shortcuts.", bundle: .sketto) }
    }

    @objc private func toggle() { stopRecording(); hotkeys.disabled = enabled.state != .on; refresh() }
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
    func windowDidResignKey(_ notification: Notification) { stopRecording() }
    func windowWillClose(_ notification: Notification) { stopRecording() }
}
