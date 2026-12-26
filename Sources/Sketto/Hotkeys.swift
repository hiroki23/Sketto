import AppKit
import Carbon.HIToolbox

enum ShortcutAction: UInt32, CaseIterable {
    case region = 1, pointer, clipboard, repeatRegion, display
    case pinArea, pinClipboard, togglePins
    static let pinActions: [ShortcutAction] = [.pinArea, .pinClipboard, .togglePins]
    var isPin: Bool { Self.pinActions.contains(self) }
    var name: String {
        switch self {
        case .region: return String(localized: "Capture Area", bundle: .sketto)
        case .pointer: return String(localized: "Capture Window Under Pointer", bundle: .sketto)
        case .clipboard: return String(localized: "Edit from Clipboard", bundle: .sketto)
        case .repeatRegion: return String(localized: "Capture Last Area", bundle: .sketto)
        case .display: return String(localized: "Capture Entire Screen", bundle: .sketto)
        case .pinArea: return String(localized: "Capture and Pin", bundle: .sketto)
        case .pinClipboard: return String(localized: "Pin from Clipboard", bundle: .sketto)
        case .togglePins: return String(localized: "Show/Hide All Pins", bundle: .sketto)
        }
    }
    var standard: Shortcut? {
        switch self {
        case .region: return Shortcut(kVK_ANSI_S, "S")
        case .pointer: return Shortcut(kVK_ANSI_W, "W")
        case .clipboard: return Shortcut(kVK_ANSI_V, "V")
        case .pinArea: return Shortcut(kVK_ANSI_2, "2", [.command, .shift])
        case .pinClipboard: return Shortcut(kVK_ANSI_P, "P")
        default: return nil
        }
    }
}

struct Shortcut: Codable, Equatable {
    let key: UInt32
    let name: String
    let modifiers: UInt32
    // Absent on older preferences and letter-based defaults.
    let physical: Bool?

    init(_ key: Int, _ name: String, _ flags: NSEvent.ModifierFlags = [.control, .option], physical: Bool = false) {
        self.key = UInt32(key)
        self.name = name
        self.physical = physical ? true : nil
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        modifiers = value
    }
    var label: String { label(for: name) }
    func label(for letter: String) -> String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + letter
    }
}

// Carbon registers hardware positions. Resolve the displayed letter in the
// current keyboard layout so a key such as W matches the editor's menu keys.
struct KeyboardLayout: Equatable {
    private var codes: [String: UInt32] = [:]

    init(characters: [UInt32: String]) {
        for code in characters.keys.sorted() {
            guard let letter = characters[code]?.precomposedStringWithCompatibilityMapping.uppercased(),
                  letter.count == 1, letter.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains),
                  codes[letter] == nil else { continue }
            codes[letter] = code
        }
    }

    func code(for shortcut: Shortcut) -> UInt32 {
        if shortcut.physical == true { return shortcut.key }
        return codes[shortcut.name.uppercased()] ?? shortcut.key
    }

    func label(for shortcut: Shortcut) -> String {
        guard shortcut.physical == true,
              let letter = codes.first(where: { $0.value == shortcut.key })?.key else { return shortcut.label }
        return shortcut.label(for: letter)
    }

    // Some layouts use a different alphabet while Command is held.
    @MainActor static func closeKeyCode() -> UInt32? {
        current(modifiers: UInt32(cmdKey) >> 8).codes["W"]
    }

    @MainActor static func current(modifiers: UInt32 = 0) -> KeyboardLayout {
        let input = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let raw = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData) else {
            return KeyboardLayout(characters: [:])
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data), CFDataGetLength(data) >= MemoryLayout<UCKeyboardLayout>.size else {
            return KeyboardLayout(characters: [:])
        }
        var characters = [UInt32: String]()
        withExtendedLifetime((input, data)) {
            let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
            for code in UInt16(0)...50 {
                var state: UInt32 = 0
                var count = 0
                var output = [UniChar](repeating: 0, count: 8)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, output.count, &count, &output)
                if status == noErr && count > 0 {
                    characters[UInt32(code)] = String(utf16CodeUnits: output, count: count)
                }
            }
        }
        return KeyboardLayout(characters: characters)
    }
}

private let hotkeySignature: OSType = 0x534B5458
private let pinCloseSignature: OSType = 0x534B5457

@MainActor
final class Hotkeys {
    let actions: [ShortcutAction]
    private let defaults: UserDefaults
    var perform: ((ShortcutAction) -> Void)?
    private var refs = [ShortcutAction: EventHotKeyRef]()
    private var pinCloseRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var layoutObserver: NSObjectProtocol?
    private var layout = KeyboardLayout(characters: [:])
    private var suspended = false
    private var pressed = Set<ShortcutAction>()
    var onLayoutChange: (() -> Void)?
    private var keys = [ShortcutAction: Shortcut]()
    var disabled: Bool {
        get { defaults.bool(forKey: "disableShortcuts") }
        set { defaults.set(newValue, forKey: "disableShortcuts"); register() }
    }
    // Keep assignments separate from consent to reserve these keys system-wide.
    var pinShortcutsEnabled: Bool {
        get { defaults.bool(forKey: "pinShortcutsEnabled") }
        set {
            defaults.set(newValue, forKey: "pinShortcutsEnabled")
            // Leave running capture shortcuts and their key-down state alone.
            if !suspended { updateRegistrations(for: actions.filter(\.isPin)) }
        }
    }
    func isEnabled(_ action: ShortcutAction) -> Bool {
        actions.contains(action) && !disabled && (!action.isPin || pinShortcutsEnabled)
    }

    init(actions: [ShortcutAction] = ShortcutAction.allCases, defaults: UserDefaults = .standard) {
        self.actions = actions
        self.defaults = defaults
        for action in actions {
            if let data = defaults.data(forKey: "shortcut.\(action.rawValue)") {
                keys[action] = try? JSONDecoder().decode(Shortcut.self, from: data)
            } else { keys[action] = action.standard }
        }
    }

    func shortcut(_ action: ShortcutAction) -> Shortcut? { keys[action] }
    func label(_ action: ShortcutAction) -> String? { keys[action].map { layout.label(for: $0) } }
    func hint(_ action: ShortcutAction) -> String { refs[action] == nil ? "" : label(action) ?? "" }
    func conflict(_ action: ShortcutAction) -> Bool {
        handler != nil && !suspended && isEnabled(action) && keys[action] != nil && refs[action] == nil
    }

    func set(_ action: ShortcutAction, to key: Shortcut?) {
        guard actions.contains(action) else { return }
        keys[action] = key
        defaults.set((try? JSONEncoder().encode(key)) ?? Data(), forKey: "shortcut.\(action.rawValue)")
        register()
    }
    func reset() {
        for action in actions {
            defaults.removeObject(forKey: "shortcut.\(action.rawValue)")
            keys[action] = action.standard
        }
        register()
    }

    func start() {
        guard handler == nil else { return }
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr else { return OSStatus(eventNotHandledErr) }
            let registry = Unmanaged<Hotkeys>.fromOpaque(pointer).takeUnretainedValue()
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            if id.signature == pinCloseSignature {
                let number = Int(id.id)
                if down { DispatchQueue.main.async { registry.closeHoveredPin(number) } }
                return noErr
            }
            guard id.signature == hotkeySignature, let action = ShortcutAction(rawValue: id.id)
            else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { registry.handle(action, down: down) }
            return noErr
        }, events.count, &events, context, &handler)
        layout = KeyboardLayout.current()
        layoutObserver = NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let next = KeyboardLayout.current()
                guard next != self.layout else {
                    // Two input sources can differ only while Command is held.
                    self.updatePinClose()
                    return
                }
                self.layout = next
                if !self.suspended { self.register() }
                self.onLayoutChange?()
            }
        }
        register()
    }
    func handle(_ action: ShortcutAction, down: Bool) {
        guard down else { pressed.remove(action); return }
        // An event may already be queued when a shortcut is turned off.
        guard !suspended, isEnabled(action), keys[action] != nil, pressed.insert(action).inserted else { return }
        perform?(action)
    }
    func suspend() {
        suspended = true
        pressed.removeAll()
        releasePinClose()
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }
    func register() {
        suspended = false
        updateRegistrations(for: actions)
    }
    private func updateRegistrations(for actions: [ShortcutAction]) {
        releasePinClose()
        for action in actions {
            pressed.remove(action)
            if let ref = refs.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
        }
        guard handler != nil else { return }
        for a in actions where isEnabled(a) {
            guard let s = keys[a] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: hotkeySignature, id: a.rawValue)
            // Two capture utilities handling the same press would both show a selector.
            let options = a == .pinArea ? OptionBits(kEventHotKeyExclusive) : 0
            let status = RegisterEventHotKey(layout.code(for: s), s.modifiers, id, GetApplicationEventTarget(), options, &ref)
            if status == noErr { refs[a] = ref }
        }
        updatePinClose()
    }

    // Reserve only ⌘W, and only while a pin is under the pointer. Other input
    // stays with the current app. Explicit shortcut assignments take priority.
    private func releasePinClose() {
        if let pinCloseRef { UnregisterEventHotKey(pinCloseRef) }
        pinCloseRef = nil
    }

    func updatePinClose(at point: CGPoint = NSEvent.mouseLocation) {
        releasePinClose()
        guard handler != nil, !suspended, isEnabled(.pinArea),
              let panel = PinPanel.at(point), let code = KeyboardLayout.closeKeyCode() else { return }
        let id = EventHotKeyID(signature: pinCloseSignature, id: UInt32(panel.windowNumber))
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, UInt32(cmdKey), id, GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &ref)
        if status == noErr { pinCloseRef = ref }
    }

    func closeHoveredPin(_ number: Int, at point: CGPoint = NSEvent.mouseLocation) {
        // The pointer or the frontmost window can change while the event is queued.
        guard pinCloseRef != nil, NSApp.modalWindow == nil else { return }
        guard let panel = PinPanel.at(point), panel.windowNumber == number else {
            updatePinClose(at: point)
            return
        }
        panel.performClose(nil)
    }

    func stop() {
        if let layoutObserver { NotificationCenter.default.removeObserver(layoutObserver) }
        layoutObserver = nil
        suspend()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
