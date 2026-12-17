import AppKit
import Carbon.HIToolbox

enum ShortcutAction: UInt32, CaseIterable {
    case region = 1, pointer, clipboard, repeatRegion, display
    case pinArea, pinClipboard, togglePins
    static let pinActions: [ShortcutAction] = [.pinArea, .pinClipboard, .togglePins]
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
        case .pinArea: return Shortcut(kVK_ANSI_F, "F")
        case .pinClipboard: return Shortcut(kVK_ANSI_P, "P")
        default: return nil
        }
    }
}

struct Shortcut: Codable, Equatable {
    let key: UInt32
    let name: String
    let modifiers: UInt32

    init(_ key: Int, _ name: String, _ flags: NSEvent.ModifierFlags = [.control, .option]) {
        self.key = UInt32(key)
        self.name = name
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        modifiers = value
    }
    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + name
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key && lhs.modifiers == rhs.modifiers }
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
        codes[shortcut.name.uppercased()] ?? shortcut.key
    }

    @MainActor static func current() -> KeyboardLayout {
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
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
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

@MainActor
final class Hotkeys {
    let actions: [ShortcutAction]
    var perform: ((ShortcutAction) -> Void)?
    private var refs = [ShortcutAction: EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private var layoutObserver: NSObjectProtocol?
    private var layout = KeyboardLayout(characters: [:])
    private var suspended = false
    var onLayoutChange: (() -> Void)?
    private var keys = [ShortcutAction: Shortcut]()
    var disabled: Bool {
        get { UserDefaults.standard.bool(forKey: "disableShortcuts") }
        set { UserDefaults.standard.set(newValue, forKey: "disableShortcuts"); register() }
    }

    init(actions: [ShortcutAction] = ShortcutAction.allCases) {
        self.actions = actions
        for action in actions {
            if let data = UserDefaults.standard.data(forKey: "shortcut.\(action.rawValue)") {
                keys[action] = try? JSONDecoder().decode(Shortcut.self, from: data)
            } else { keys[action] = action.standard }
        }
    }

    func shortcut(_ action: ShortcutAction) -> Shortcut? { keys[action] }
    func hint(_ action: ShortcutAction) -> String { refs[action] == nil ? "" : keys[action]?.label ?? "" }
    func conflict(_ action: ShortcutAction) -> Bool { handler != nil && !disabled && keys[action] != nil && refs[action] == nil }

    func set(_ action: ShortcutAction, to key: Shortcut?) {
        guard actions.contains(action) else { return }
        keys[action] = key
        UserDefaults.standard.set((try? JSONEncoder().encode(key)) ?? Data(), forKey: "shortcut.\(action.rawValue)")
        register()
    }
    func reset() {
        for action in actions {
            UserDefaults.standard.removeObject(forKey: "shortcut.\(action.rawValue)")
            keys[action] = action.standard
        }
        register()
    }

    func start() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == hotkeySignature, let action = ShortcutAction(rawValue: id.id)
            else { return OSStatus(eventNotHandledErr) }
            let registry = Unmanaged<Hotkeys>.fromOpaque(pointer).takeUnretainedValue()
            DispatchQueue.main.async { registry.perform?(action) }
            return noErr
        }, 1, &spec, context, &handler)
        layout = KeyboardLayout.current()
        layoutObserver = NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let next = KeyboardLayout.current()
                guard next != self.layout else { return }
                self.layout = next
                if !self.suspended { self.register() }
                self.onLayoutChange?()
            }
        }
        register()
    }
    func suspend() {
        suspended = true
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }
    func register() {
        suspend()
        suspended = false
        guard !disabled, handler != nil else { return }
        for a in actions {
            guard let s = keys[a] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: hotkeySignature, id: a.rawValue)
            let status = RegisterEventHotKey(layout.code(for: s), s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr { refs[a] = ref }
        }
    }
    func stop() {
        if let layoutObserver { NotificationCenter.default.removeObserver(layoutObserver) }
        layoutObserver = nil
        suspend()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
