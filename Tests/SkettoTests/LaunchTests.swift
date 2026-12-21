import AppKit
import ServiceManagement
import Testing
@testable import Sketto

// Exercise the same launch events AppKit supplies, without changing the Mac's
// login items or requiring the developer to log out of a running session.
@Test @MainActor func appLaunchDistinguishesLoginFromOpeningTheEditor() {
    func opens(_ id: AEEventID, reason: AEKeyword? = nil) -> Bool {
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: id,
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        if let reason {
            event.setParam(NSAppleEventDescriptor(enumCode: reason), forKeyword: keyAEPropData)
        }
        return AppDelegate.opensEditorOnLaunch(event: event, isDefault: true)
    }

    #expect(opens(kAEOpenApplication))
    #expect(!opens(kAEOpenApplication, reason: keyAELaunchedAsLogInItem))
    #expect(!opens(kAEOpenApplication, reason: keyAELaunchedAsServiceItem))
    #expect(!opens(kAEOpenDocuments))
    #expect(!opens(kAEPrintDocuments))
    #expect(AppDelegate.opensEditorOnLaunch(event: nil, isDefault: true))
    #expect(!AppDelegate.opensEditorOnLaunch(event: nil, isDefault: false))
}

@MainActor
private final class TestLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var needsApproval = false
    var calls: [String] = []

    func register() throws {
        calls.append("register")
        if needsApproval {
            status = .requiresApproval
            throw CocoaError(.userCancelled)
        }
        status = .enabled
    }
    func unregister() {
        calls.append("unregister")
        status = .notRegistered
    }
    func showLoginItems() { calls.append("settings") }
}

@Test @MainActor func loginCheckboxOnlyRegistersOnRequestAndReflectsSystemApproval() throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    let service = TestLoginItem()
    let settings = SettingsWindow(hotkeys: Hotkeys(actions: ShortcutAction.pinActions),
                                  menuBarApp: app, loginItem: service)
    let window = try #require(settings.window)
    defer { window.close() }
    let title = String(localized: "Open in the menu bar at login", bundle: .sketto)
    let buttons = try #require(window.contentView?.subviews.compactMap { $0 as? NSButton })
    let login = try #require(buttons.first { $0.title == title })
    #expect(login.isEnabled && login.state == .off)
    #expect(service.calls.isEmpty)
    login.performClick(nil)
    #expect(login.state == .on && service.calls == ["register"])
    login.performClick(nil)
    #expect(login.state == .off && service.calls == ["register", "unregister"])

    service.needsApproval = true
    login.performClick(nil)
    #expect(login.state == .off)
    #expect(service.calls.suffix(2) == ["register", "settings"])
    login.performClick(nil)
    #expect(service.calls.suffix(2) == ["settings", "settings"])
    service.status = .enabled
    settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    #expect(login.state == .on)
    service.status = .notRegistered
    settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    #expect(login.state == .off)
    #expect(service.calls.count == 5)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowReopeningKeepsEditsZoomAndPins() async throws {
    _ = NSApplication.shared
    let app = AppDelegate()
    let document = Document(try sampleSheet())
    let first = app.present(document, title: "Test")
    let window = try #require(first.window)
    defer {
        app.pins.removeAll()
        window.close()
    }
    first.canvas.adjustSize(.manual(1.75))
    let arrow = Mark(.arrow, Paint(), at: CGPoint(x: 18, y: 34), to: CGPoint(x: 110, y: 34))
    first.editor.edit("Arrow") { $0.page.marks.append(arrow) }
    let revision = first.editor.timeline.revision
    window.miniaturize(nil)
    // The Dock completes the minimize and restore animations asynchronously.
    for _ in 0..<40 where !window.isMiniaturized { try await Task.sleep(for: .milliseconds(50)) }
    try #require(window.isMiniaturized)
    #expect(app.hasOpenEditor)
    #expect(!app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true))
    for _ in 0..<40 where window.isMiniaturized || !window.isVisible { try await Task.sleep(for: .milliseconds(50)) }
    #expect(window.isVisible && !window.isMiniaturized)
    #expect(first.editor.timeline.revision == revision)
    #expect(first.editor.timeline.dirty)
    #expect(first.canvas.zoom == 1.75)
    #expect(!app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true))
    app.pins.pin(first)
    #expect(!app.hasOpenEditor)
    let pin = try #require(app.pins.panels.first)
    #expect(pin.isVisible)

    // A pin is visible, but the editor behind it must remain pinned.
    #expect(!app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true))
    let blank = try #require(NSApp.windows.compactMap { $0.windowController as? EditorWindow }
        .first { $0 !== first && $0.app === app })
    #expect(blank.isUnused && app.hasOpenEditor)
    #expect(pin.isVisible && app.pins.isPinned(first))
    blank.window?.close()
    #expect(!app.hasOpenEditor)
    app.pins.edit(pin)
    #expect(app.hasOpenEditor && window.isVisible)
    #expect(first.editor.timeline.revision == revision)
    first.history(undo: true)
    #expect(!first.editor.timeline.dirty)
}
