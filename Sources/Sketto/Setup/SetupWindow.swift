import AppKit
import AVFoundation
import ServiceManagement

@MainActor
protocol PrivacyAccess {
    var screen: Bool { get }
    var camera: AVAuthorizationStatus { get }
    func requestCamera() async
    func openCameraSettings()
}

@MainActor
struct SystemPrivacy: PrivacyAccess {
    nonisolated init() {}
    var screen: Bool { CGPreflightScreenCaptureAccess() }
    var camera: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    func requestCamera() async { _ = await AVCaptureDevice.requestAccess(for: .video) }
    func openCameraSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(url) }
    }
}

/// Remembers what the next launch needs to know.
struct SetupProgress {
    var defaults = UserDefaults.standard
    /// The person closed setup without allowing capture, so launches stay quiet until they capture.
    var dismissed: Bool { get { defaults.bool(forKey: "setupDismissed") } nonmutating set { defaults.set(newValue, forKey: "setupDismissed") } }
    /// Setup hasn't been closed by the person, so it continues after macOS quits and reopens the app.
    /// That can happen before or after the app notices the new permission.
    var isOpen: Bool { get { defaults.bool(forKey: "setupOpen") } nonmutating set { defaults.set(newValue, forKey: "setupOpen") } }
    /// The person went to System Settings and hasn't got access yet.
    var awaitingRestart: Bool { get { defaults.bool(forKey: "setupAwaitingRestart") } nonmutating set { defaults.set(newValue, forKey: "setupAwaitingRestart") } }
    /// Setup was opened to restore access, which it still says after macOS reopens the app.
    var returning: Bool { get { defaults.bool(forKey: "setupReturning") } nonmutating set { defaults.set(newValue, forKey: "setupReturning") } }
    var hadScreen: Bool { get { defaults.bool(forKey: "hadScreenAccess") } nonmutating set { defaults.set(newValue, forKey: "hadScreenAccess") } }

    func recordAccess() {
        hadScreen = true
        dismissed = false
    }
    /// Whether to continue setup at launch, and whether allowing it was already tried. Each restart is followed up once.
    func takeRestart() -> (resumes: Bool, tried: Bool) {
        defer {
            isOpen = false
            awaitingRestart = false
        }
        return (isOpen || awaitingRestart, awaitingRestart)
    }
    func opensOnLaunch(allowed: Bool) -> Bool { !allowed && !dismissed }
}

@MainActor
final class SetupWindow: NSWindowController, NSWindowDelegate {
    private static let width: CGFloat = 580, hero: CGFloat = 160, firstHeight: CGFloat = 80, rowHeight: CGFloat = 58
    private let access: any PrivacyAccess
    private let login: any LoginItemService
    private let progress: SetupProgress
    let guide: ScreenAccessGuide
    private var retrying: Bool
    private var timer: Timer?
    private var returning = false
    private var completed: [Bool] = []
    /// Allowed since setup was last on screen, so the stamp is still to come.
    private var unstamped: Set<Int> = []
    private var icons: [NSImageView] = []
    private var states: [NSTextField] = []
    private(set) var actions: [ActionButton] = []
    private let done = SetupButton(.strong)
    private let later = SetupButton(.plain)
    /// Already checked, but nothing is looked up until the person closes setup with it in view.
    let updates = NSButton(checkboxWithTitle: String(localized: "Tell me about new versions", bundle: .sketto), target: nil, action: nil)
    private let updatesNote = label(String(localized: "Checks GitHub once a day.", bundle: .sketto), size: 11, color: .secondaryLabelColor)
    private var asksAboutUpdates = false
    var onUpdatesChoice: ((Bool) -> Void)?
    private let intro = label("", size: 13.5, color: .secondaryLabelColor)
    private let title = Headline(), stamps = MarkView(), pointer = MarkView()
    private let arrow: IconArrow
    var onCapture: (() -> Void)?
    var onRestart: (() -> Void)? { didSet { guide.onRestart = onRestart } }

    init(access: any PrivacyAccess = SystemPrivacy(), login: any LoginItemService = SMAppService.mainApp,
         progress: SetupProgress = SetupProgress(), offersLogin: Bool = true, retrying: Bool = false,
         justAllowed: Bool = false, isPreview: Bool = false, asksAboutUpdates: Bool = false) {
        self.access = access
        self.login = login
        self.progress = progress
        self.retrying = retrying
        self.asksAboutUpdates = asksAboutUpdates
        returning = progress.returning
        guide = ScreenAccessGuide { access.screen }
        arrow = IconArrow(icon: CGRect(x: 28, y: 42, width: 92, height: 92), tip: CGPoint(x: 504, y: Self.rowTop(0) + 18), preview: isPreview)
        let rows = [
            (String(localized: "Let Sketto see your screen", bundle: .sketto), "",
             String(localized: "Allow Screen Recording in macOS.\nSketto only captures when you ask.", bundle: .sketto)),
            (String(localized: "Snap with the camera", bundle: .sketto), "camera",
             String(localized: "Draw on photos, too.", bundle: .sketto)),
            (String(localized: "Keep Sketto close by", bundle: .sketto), "menubar.arrow.up.rectangle",
             String(localized: "It waits in the menu bar after you log in.", bundle: .sketto))].prefix(offersLogin ? 3 : 2)
        let bottom = Self.rowTop(rows.count) + 8
        let frame = CGRect(x: 0, y: 0, width: Self.width, height: bottom + 70)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.title = String(localized: "Set Up Sketto", bundle: .sketto)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.delegate = self
        let root = FlippedView(frame: frame)
        w.contentView = root
        root.put(CanvasBackdrop(), 0, 0, Self.width, Self.hero)
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        root.put(icon, 28, 42, 92, 92)
        root.put(title, 134, 50, Self.width - 144, 34)
        intro.lineBreakMode = .byWordWrapping
        intro.maximumNumberOfLines = 2
        root.put(intro, 136, 92, 330, 40)
        root.put(label(String(localized: "You can add these anytime", bundle: .sketto), size: 12, weight: .medium, color: .secondaryLabelColor),
                 36, Self.rowTop(1) - 24, 400, 18)
        for (i, row) in rows.enumerated() {
            let y = Self.rowTop(i) - (i == 0 ? 0 : 10)
            let name = label(row.0, size: i == 0 ? 15 : 14, weight: i == 0 ? .semibold : .medium)
            name.sizeToFit()
            root.put(name, 84, y + 18, name.frame.width + 4, 21)
            if i > 0 {
                let icon = NSImageView()
                icon.image = symbol(row.1, 19)
                icon.contentTintColor = .secondaryLabelColor
                icon.setAccessibilityElement(false)
                icons.append(root.put(icon, 35, y + 22, 34, 34))
            }
            let detail = label(row.2, size: 12, color: .secondaryLabelColor)
            detail.lineBreakMode = .byWordWrapping
            detail.maximumNumberOfLines = 2
            root.put(detail, 84, y + 41, 326, 32)
            let state = label("", size: 13, weight: .semibold, color: Stamp.approved.color.color, alignment: .center)
            states.append(root.put(state, 424, y + 30, 120, 20))
            actions.append(root.put(SetupButton(i == 0 ? .strong : .soft) { [weak self] in self?.perform(i) }, 424, y + 23, 120, 34))
        }
        later.perform = { [weak self] in self?.window?.performClose(nil) }
        root.put(later, 28, bottom + 16, 90, 34)
        done.perform = { [weak self] in
            self?.window?.performClose(nil)
            self?.onCapture?()
        }
        root.put(done, 384, bottom + 16, 160, 34)
        updates.state = .on
        root.put(updates, 130, bottom + 14, 246, 20)
        root.put(updatesNote, 150, bottom + 34, 226, 16)
        root.put(stamps, 0, 0, Self.width, frame.height)
        root.put(pointer, 0, 0, Self.width, frame.height)
        root.put(arrow, 0, 0, Self.width, frame.height)
        stamps.curve = { $0 }
        guide.onAllowed = { [weak self] in
            self?.progress.awaitingRestart = false
            self?.present()
        }
        guide.onCancel = { [weak self] in
            self?.progress.awaitingRestart = false
            self?.present()
        }
        refresh()
        if justAllowed && access.screen { unstamped.insert(0) }
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    private static func rowTop(_ index: Int) -> CGFloat {
        index == 0 ? hero + 16 : hero + firstHeight + 60 + CGFloat(index - 1) * rowHeight
    }

    func present() {
        progress.isOpen = true
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        let wasVisible = window?.isVisible == true
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        play(opening: !wasVisible)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Bring open setup back in front of the editors, also from the steps beside System Settings.
    /// Returns false if setup isn't open.
    func returnToFront() -> Bool {
        if guide.isOpen {
            guide.cancel()
            return true
        }
        guard window?.isVisible == true else { return false }
        present()
        return true
    }

    func refresh() {
        let screen = access.screen
        if !screen {
            returning = progress.hadScreen
            if progress.returning != returning { progress.returning = returning }
        }
        if screen {
            progress.recordAccess()
            retrying = false
        }
        let camera = access.camera
        let settings = String(localized: "Open Settings…", bundle: .sketto), allow = String(localized: "Allow…", bundle: .sketto)
        var next = [screen, camera == .authorized]
        set(0, done: screen, action: allow)
        set(1, done: next[1], action: camera == .notDetermined ? allow : settings)
        if actions.count > 2 {
            next.append(login.status == .enabled)
            set(2, done: next[2], action: login.status == .requiresApproval ? settings : String(localized: "Turn On", bundle: .sketto))
        }
        done.isHidden = !screen
        updates.isHidden = !screen || !asksAboutUpdates
        updatesNote.isHidden = updates.isHidden
        done.keyEquivalent = screen ? "\r" : ""
        actions[0].keyEquivalent = screen ? "" : "\r"
        guard next != completed else { return }
        let first = completed.isEmpty, changed = next.indices.filter { !first && next[$0] && !completed[$0] }
        completed = next
        if screen {
            title.text = returning ? String(localized: "You can capture again!", bundle: .sketto) : String(localized: "You’re all set!", bundle: .sketto)
            intro.stringValue = String(localized: "Snap something and draw on it.\nYou can change the rest anytime.", bundle: .sketto)
        } else if returning {
            title.text = String(localized: "Let’s get you capturing again", bundle: .sketto)
            intro.stringValue = String(localized: "macOS turned off screen recording.\nPlease allow it once more.", bundle: .sketto)
        } else {
            title.text = String(localized: "Welcome to Sketto!", bundle: .sketto)
            intro.stringValue = String(localized: "Snap it, mark it up, pass it on.\nThere’s just one thing to set up.", bundle: .sketto)
        }
        done.title = returning ? String(localized: "Capture", bundle: .sketto) : String(localized: "Take Your First Shot", bundle: .sketto)
        done.setAccessibilityLabel(done.title)
        later.title = screen ? String(localized: "Close", bundle: .sketto) : String(localized: "Later", bundle: .sketto)
        later.setAccessibilityLabel(later.title)
        unstamped.formUnion(changed)
        draw(ready: screen)
        if window?.isVisible == true { play(opening: false) }
    }

    /// Animates what changed, once it can be seen.
    private func play(opening: Bool) {
        let ready = completed[0]
        if !unstamped.isEmpty {
            draw(ready: ready, stamping: unstamped)
            stamps.animate(duration: 0.5, delay: 0.3)
            if unstamped.contains(0) { arrow.comeHome(delay: 0.6) }
            unstamped = []
        } else if opening && !ready {
            pointer.alphaValue = 0
            arrow.leave { [weak self] in
                NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.2
                    self?.pointer.animator().alphaValue = 1
                }
            }
        }
    }

    private func draw(ready: Bool, stamping: Set<Int> = []) {
        let finished = completed
        for (i, icon) in icons.enumerated() { icon.isHidden = finished[i + 1] }
        stamps.marks = { t in
            finished.indices.filter { $0 == 0 || finished[$0] }.flatMap { i -> [Mark] in
                let at = CGPoint(x: 52, y: Self.rowTop(i) + (i == 0 ? 40 : 29)), number = SetupArt.stamp(1, done: false, at: at, diameter: 34)
                guard finished[i] else { return [number] }
                guard stamping.contains(i) else { return [SetupArt.stamp(1, done: true, at: at, diameter: 34)] }
                let stamp = t > 0 ? [SetupArt.stamp(1, done: true, at: at, diameter: 34 * SetupArt.stampSize(t))] : []
                return (i == 0 && t < 0.55 ? [number] : []) + stamp
            }
        }
        // Only the one thing left to do gets marked up.
        pointer.isHidden = ready
        pointer.alphaValue = 1
        arrow.place(out: !ready || stamping.contains(0))
        let note = String(localized: "Start here", bundle: .sketto)
        pointer.marks = { _ in
            let row = CGRect(x: 18, y: Self.rowTop(0) + 1, width: Self.width - 36, height: Self.firstHeight - 4)
            var text = SetupArt.text(note, at: .zero, size: 17)
            text.move(by: CGPoint(x: min(524 - text.bounds.width / 2, Self.width - text.bounds.width - 16), y: Self.hero - 34 - text.bounds.height))
            return [SetupArt.frame(row), text]
        }
    }

    private func set(_ row: Int, done: Bool, action: String) {
        states[row].stringValue = row == 2 ? String(localized: "On", bundle: .sketto) : String(localized: "Allowed", bundle: .sketto)
        states[row].isHidden = !done
        actions[row].isHidden = done
        actions[row].title = action
        actions[row].setAccessibilityLabel(action)
    }

    private func perform(_ row: Int) {
        switch row {
        case 0:
            progress.awaitingRestart = true
            window?.orderOut(nil)
            guide.show(retrying: retrying)
        case 1:
            if access.camera == .notDetermined {
                Task { [weak self] in
                    await self?.access.requestCamera()
                    self?.refresh()
                }
            } else { access.openCameraSettings() }
        default:
            do {
                if login.status == .requiresApproval { login.showLoginItems() } else { try login.register() }
            } catch {
                if login.status == .requiresApproval { login.showLoginItems() } else { showLoginProblem(login, window: window) }
            }
            refresh()
        }
    }

    /// Only the person closing setup ends it. Quitting closes the window too, but setup should then continue.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        progress.isOpen = false
        progress.awaitingRestart = false
        progress.returning = false
        returning = false
        progress.dismissed = !access.screen
        if !updates.isHidden {
            asksAboutUpdates = false
            onUpdatesChoice?(updates.state == .on)
        }
        return true
    }
    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        guide.close()
    }
}
