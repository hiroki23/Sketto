import AppKit
import AVFoundation
import ServiceManagement
import Testing
@testable import Sketto

@MainActor private final class TestAccess: PrivacyAccess {
    var screen = false
    var camera = AVAuthorizationStatus.notDetermined
    var requests = 0
    func requestCamera() async { requests += 1; camera = .authorized }
    func openCameraSettings() {}
}
@MainActor private final class TestLogin: LoginItemService {
    var status = SMAppService.Status.notRegistered
    func register() { status = .enabled }
    func unregister() { status = .notRegistered }
    func showLoginItems() {}
}
private func scratchDefaults() throws -> (UserDefaults, () -> Void) {
    let name = "SkettoTests." + UUID().uuidString
    return (try #require(UserDefaults(suiteName: name)), { UserDefaults.standard.removePersistentDomain(forName: name) })
}

@Test @MainActor func setupFollowsPermissionsAndOffersCaptureWhenReady() throws {
    _ = NSApplication.shared
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let access = TestAccess(), login = TestLogin(), progress = SetupProgress(defaults: defaults)
    let setup = SetupWindow(access: access, login: login, progress: progress)
    var captured = 0
    setup.onCapture = { captured += 1 }
    #expect(setup.actions.map(\.isHidden) == [false, false, false])
    setup.actions[2].performClick(nil)
    #expect(login.status == .enabled && setup.actions[2].isHidden)
    access.screen = true
    access.camera = .denied
    setup.refresh()
    #expect(setup.actions.map(\.isHidden) == [true, false, true])
    #expect(progress.hadScreen)
    progress.awaitingRestart = true
    let title = String(localized: "Take Your First Shot", bundle: .sketto)
    let button = try #require(setup.window?.contentView?.subviews.compactMap { $0 as? NSButton }.first { $0.title == title })
    button.performClick(nil)
    #expect(captured == 1 && !progress.awaitingRestart && !progress.dismissed)
}

@Test @MainActor func restoringAccessIsRememberedAcrossARestart() throws {
    _ = NSApplication.shared
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let access = TestAccess(), progress = SetupProgress(defaults: defaults)
    func buttons(_ setup: SetupWindow) -> [String] {
        setup.window?.contentView?.subviews.compactMap { ($0 as? NSButton)?.title } ?? []
    }
    let capture = String(localized: "Capture", bundle: .sketto), first = String(localized: "Take Your First Shot", bundle: .sketto)
    #expect(buttons(SetupWindow(access: access, login: TestLogin(), progress: progress)).contains(first))
    progress.recordAccess()
    _ = SetupWindow(access: access, login: TestLogin(), progress: progress)
    access.screen = true
    let reopened = SetupWindow(access: access, login: TestLogin(), progress: progress)
    #expect(buttons(reopened).contains(capture))
    reopened.window?.performClose(nil)
    #expect(buttons(SetupWindow(access: access, login: TestLogin(), progress: progress)).contains(first))
}

@Test @MainActor func setupContinuesAfterARestartUntilItIsClosed() throws {
    _ = NSApplication.shared
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let access = TestAccess(), progress = SetupProgress(defaults: defaults)
    let setup = SetupWindow(access: access, login: TestLogin(), progress: progress)
    setup.present()
    // macOS offers to reopen the app after the permission was already noticed.
    access.screen = true
    setup.present()
    #expect(progress.takeRestart() == (true, false))
    setup.present()
    setup.window?.close()    // as when quitting
    #expect(progress.takeRestart().resumes)
    setup.present()
    setup.window?.performClose(nil)
    #expect(!progress.takeRestart().resumes && setup.window?.isVisible == false)
}

@Test @MainActor func iconArrowPointsAtTheButtonAndReturns() {
    let icon = CGRect(x: 28, y: 42, width: 92, height: 92), tip = CGPoint(x: 504, y: 194)
    let arrow = IconArrow(icon: icon, tip: tip, preview: false)
    #expect(arrow.pose == nil)
    let home = arrow.leaving(at: 0)
    #expect(home.center == icon.center && home.angle == 0 && home.color == 0 && home.scale == 92.0 / 1024)
    arrow.place(out: true)
    let out = arrow.along(1), reach = CGPoint(x: 180, y: -183)
        .applying(CGAffineTransform(rotationAngle: out.angle).scaledBy(x: out.scale, y: out.scale))
    #expect(arrow.pose == out && out.color == 1)
    #expect(abs(out.center.x + reach.x - tip.x) < 0.01 && abs(out.center.y + reach.y - tip.y) < 0.01)
    arrow.place(out: false)
    #expect(arrow.pose == nil)
    #expect(SetupArt.stampSize(0) > 2 && SetupArt.stampSize(0.55) < 1 && abs(SetupArt.stampSize(1) - 1) < 0.001)
}

@Test func setupReopensOnlyWhenItHelps() throws {
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let p = SetupProgress(defaults: defaults)
    #expect(p.opensOnLaunch(allowed: false) && !p.opensOnLaunch(allowed: true))
    p.recordAccess()
    #expect(p.opensOnLaunch(allowed: false))    // an update lost the permission
    p.dismissed = true
    #expect(!p.opensOnLaunch(allowed: false))   // chose Later, even with earlier access
    p.recordAccess()
    #expect(p.opensOnLaunch(allowed: false))    // allowed since, then lost again
    #expect(!p.takeRestart().resumes)
    p.isOpen = true
    p.awaitingRestart = true
    #expect(p.takeRestart() == (true, true) && !p.takeRestart().resumes)
}

@Test @MainActor func guideFollowsHowThisMacAddsApps() {
    let add = String(localized: "Click + under the upper list and confirm it’s you.", bundle: .sketto)
    let drag = String(localized: "Drag this icon into the list.", bundle: .sketto)
    #expect(ScreenAccessGuide.instructions(retrying: false, listTakesDrops: false, name: "Example").steps.first == add)
    #expect(ScreenAccessGuide.instructions(retrying: false, listTakesDrops: true, name: "Example").steps.first == drag)
    // Several copies can be listed, so the steps name this one.
    #expect(ScreenAccessGuide.instructions(retrying: true, listTakesDrops: false, name: "Example").steps[0].contains("Example"))
    for retrying in [false, true] {
        for drops in [false, true] { #expect(ScreenAccessGuide.instructions(retrying: retrying, listTakesDrops: drops, name: "Example").steps.count == 3) }
    }
}

@Test func guideStaysBesideSettingsAndOnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875), size = CGSize(width: 264, height: 330)
    let middle = CGRect(x: 300, y: 200, width: 700, height: 600)
    #expect(ScreenAccessGuide.origin(for: size, beside: middle, in: screen).x == 1012)
    let right = CGRect(x: 740, y: 200, width: 700, height: 600)
    #expect(ScreenAccessGuide.origin(for: size, beside: right, in: screen).x == 464)
    for settings in [middle, right, CGRect(x: 0, y: -300, width: 1440, height: 500), CGRect(x: 0, y: 700, width: 1440, height: 600)] {
        let frame = CGRect(origin: ScreenAccessGuide.origin(for: size, beside: settings, in: screen), size: size)
        #expect(screen.contains(frame))
    }
    func row(_ pid: pid_t, _ layer: Int, _ rect: CGRect) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowBounds as String: rect.dictionaryRepresentation]
    }
    let rows = [row(1, 0, middle), row(7, 25, middle), row(7, 0, CGRect(x: 0, y: 0, width: 90, height: 20)), row(7, 0, right)]
    #expect(ScreenAccessGuide.settingsFrame(in: rows, owners: [7]) == right)
    #expect(ScreenAccessGuide.settingsFrame(in: rows, owners: []) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func reopeningTheAppKeepsSetupInFrontOfTheEditor() throws {
    let application = NSApplication.shared
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let app = AppDelegate(), setup = SetupWindow(access: TestAccess(), login: TestLogin(), progress: SetupProgress(defaults: defaults))
    app.setup = setup
    let others = application.windows
    app.openExample()
    let editor = try #require(application.windows.first { $0.windowController is EditorWindow && !others.contains($0) })
    let window = try #require(setup.window)
    defer { window.close(); editor.close() }
    func front() -> NSWindow? { application.orderedWindows.first { $0 === editor || $0 === window } }
    setup.present()
    editor.makeKeyAndOrderFront(nil)
    #expect(front() === editor)
    _ = app.applicationShouldHandleReopen(application, hasVisibleWindows: true)
    #expect(front() === window)
    // The steps beside System Settings also count as open setup.
    setup.guide.openSettings = {}
    setup.actions[0].performClick(nil)
    #expect(setup.guide.isOpen && !window.isVisible)
    _ = app.applicationShouldHandleReopen(application, hasVisibleWindows: true)
    #expect(!setup.guide.isOpen && front() === window)
    window.performClose(nil)
    _ = app.applicationShouldHandleReopen(application, hasVisibleWindows: true)
    #expect(front() === editor && !window.isVisible)
}

@Test @MainActor func setupAsksOnceWhetherToAnnounceNewVersions() throws {
    _ = NSApplication.shared
    let (defaults, clean) = try scratchDefaults()
    defer { clean() }
    let access = TestAccess()
    func setup(asks: Bool) -> (SetupWindow, () -> [Bool]) {
        let window = SetupWindow(access: access, login: TestLogin(), progress: SetupProgress(defaults: defaults), asksAboutUpdates: asks)
        let box = Choices()
        window.onUpdatesChoice = { box.values.append($0) }
        return (window, { box.values })
    }
    // Leaving before capture is allowed decides nothing.
    let (early, none) = setup(asks: true)
    #expect(early.updates.isHidden)
    early.window?.performClose(nil)
    #expect(none().isEmpty)

    access.screen = true
    let (ready, accepted) = setup(asks: true)
    #expect(!ready.updates.isHidden && ready.updates.state == .on && accepted().isEmpty)
    ready.window?.performClose(nil)
    #expect(accepted() == [true])
    let (declining, declined) = setup(asks: true)
    declining.updates.performClick(nil)
    #expect(declined().isEmpty)
    declining.window?.performClose(nil)
    #expect(declined() == [false])
    let (later, unasked) = setup(asks: false)
    later.window?.performClose(nil)
    #expect(later.updates.isHidden && unasked().isEmpty)
}
@MainActor private final class Choices { var values: [Bool] = [] }
