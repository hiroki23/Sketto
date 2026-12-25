import AppKit

@MainActor
final class Updater {
    enum State: Equatable { case idle, checking, available, downloading, ready }

    private let app: URL
    private let info: [String: Any]
    private let isPreview: Bool
    private let requirement: SecRequirement?
    private(set) var state = State.idle
    private(set) var release: Release?
    private var package: UpdatePackage?
    private var packageDate = Date.distantPast
    private let defaults: UserDefaults
    private var timer: Timer?
    private var window: UpdateWindow?
    /// Quits after the usual prompts for unsaved work. Returns only if the user cancels.
    var quit: () -> Void = { NSApp.terminate(nil) }
    private var installsOnQuit = false
    private var reopensOnQuit = false

    private var version: String { info["CFBundleShortVersionString"] as? String ?? "0" }
    private var build: Int { Int(info["CFBundleVersion"] as? String ?? "") ?? 0 }
    /// A local archive lets Preview exercise the real update without a published release.
    private var trial: URL? {
        guard isPreview, let path = info["SkettoPreviewUpdate"] as? String else { return nil }
        return URL(fileURLWithPath: path)
    }
    var installation: Installation { Installation.detect(app, stable: requirement != nil) }
    /// Whether this copy looks for versions by itself. A preview only does so with a local archive.
    private var checksItself: Bool { !isPreview || trial != nil }

    // Kept between launches, so a version found yesterday is still announced today.
    var automatic: Bool {
        get { defaults.bool(forKey: "checkForUpdates") }
        set {
            defaults.set(newValue, forKey: "checkForUpdates")
            onChange?()
            checkIfDue()
        }
    }
    /// Setup asks once. Whoever has already chosen, there or in Settings, isn't asked again.
    var needsChoice: Bool { checksItself && defaults.object(forKey: "checkForUpdates") == nil }
    private var found: String? {
        guard checksItself, let next = release?.version ?? defaults.string(forKey: "availableUpdate"),
              Release.isNewer(next, than: version) else { return nil }
        return next
    }
    /// The version to announce, until the person has looked at it.
    var notice: String? {
        guard automatic, let found, found != defaults.string(forKey: "seenUpdate") else { return nil }
        return found
    }
    var title: String {
        guard let found else { return String(localized: "Check for Updates…", bundle: .sketto) }
        return String(localized: "Update to Sketto \(found)…", bundle: .sketto)
    }
    var onChange: (() -> Void)?

    init(app: URL = Bundle.main.bundleURL, info: [String: Any] = Bundle.main.infoDictionary ?? [:], isPreview: Bool,
         defaults: UserDefaults = .standard) {
        self.app = app.resolvingSymlinksInPath()
        self.info = info
        self.isPreview = isPreview
        self.defaults = defaults
        requirement = CodeIdentity.stable(of: self.app)
    }

    // MARK: Checking

    /// Waits a moment so checking never competes with opening the first window.
    func start() {
        guard checksItself else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }
    private func checkIfDue() {
        // Never change the release behind an open window.
        guard checksItself, automatic, state == .idle || state == .available, window?.window?.isVisible != true, isDue else { return }
        Task { await check() }
    }
    private var isDue: Bool {
        if trial != nil { return release == nil }
        return Date().timeIntervalSince(defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast) > Self.day
    }
    /// Being offline or refused is not worth interrupting anyone for.
    func check() async { try? await refresh() }
    private static let day: TimeInterval = 86_400

    /// The menu command. It always answers, even when there is nothing new.
    func open() {
        guard state != .checking else { return }
        if state == .downloading || state == .ready { present(); return }
        Task {
            do {
                try await refresh()
                if state == .available { present() }
                else {
                    window?.close()
                    tell(String(localized: "Sketto is up to date", bundle: .sketto), String(localized: "You have version \(version).", bundle: .sketto))
                }
            } catch {
                if state == .available { present(); return }
                tell(String(localized: "Couldn’t check for updates", bundle: .sketto), error.localizedDescription)
            }
        }
    }

    private func refresh() async throws {
        state = .checking
        // A release found earlier may have been replaced or withdrawn, so always ask again.
        defer { if state == .checking { state = release == nil ? .idle : .available } }
        let found: Release
        if let trial {
            let next = trial.deletingPathExtension().lastPathComponent
            found = Release(version: next, page: URL(string: Release.repository + "/releases")!,
                            notes: String(localized: "This is a local build for trying out updates.", bundle: .sketto), archive: trial)
        } else {
            var request = URLRequest(url: Release.latest, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Sketto", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            found = try Release(github: data)
        }
        defaults.set(Date(), forKey: "lastUpdateCheck")
        release = Release.isNewer(found.version, than: version) ? found : nil
        defaults.set(release?.version, forKey: "availableUpdate")
        onChange?()
    }

    // MARK: Installing

    private func present() {
        guard let release else { return }
        let window = window ?? UpdateWindow()
        self.window = window
        window.onAction = { [weak self] in self?.advance() }
        window.onNotes = { NSWorkspace.shared.open(release.page) }
        window.onDismiss = { [weak self] in self?.dismiss(release.version) }
        window.show(release, current: version, state: state, installs: installation == .direct && release.archive != nil)
    }

    /// Having seen a version is enough. The menu still offers it, and the next one is announced again.
    func dismiss(_ version: String) {
        defaults.set(version, forKey: "seenUpdate")
        onChange?()
    }

    /// Sketto can stay open for weeks, and the version waiting may have been withdrawn or replaced by then.
    private func confirmAndRestart(_ waiting: String) {
        Task {
            do {
                try await refresh()
                if release?.version == waiting {
                    packageDate = Date()
                    state = .ready
                    restart(installing: true)
                    return
                }
                package?.discard()
                package = nil
                if state == .available { present(); return }
                window?.close()
                tell(String(localized: "Sketto is up to date", bundle: .sketto), String(localized: "You have version \(version).", bundle: .sketto))
            } catch {
                state = .ready
                showError(error, window: window?.window)
            }
        }
    }

    private func advance() {
        guard let release else { return }
        if state == .ready {
            if Date().timeIntervalSince(packageDate) > Self.day { confirmAndRestart(release.version) } else { restart(installing: true) }
            return
        }
        guard state == .available else { return }
        guard installation == .direct, let archive = release.archive, let requirement else {
            NSWorkspace.shared.open(release.page)
            return
        }
        state = .downloading
        present()
        Task {
            var folder: URL?
            do {
                let work = try UpdateRecovery.makeFolder(for: app)
                folder = work
                let file = work.appendingPathComponent("update.zip")
                try await LimitedDownload.save(archive, to: file, limit: UpdatePackage.downloadLimit)
                let identifier = info["CFBundleIdentifier"] as? String ?? "", current = build
                package = try await Task.detached {
                    try UpdatePackage(archive: file, folder: work, requirement: requirement, identifier: identifier,
                                      version: release.version, currentBuild: current)
                }.value
                packageDate = Date()
                state = .ready
                present()
            } catch {
                if let folder { UpdateRecovery.remove(folder) }
                state = .available
                present()
                showError(error, window: window?.window)
            }
        }
    }

    /// Unsaved work can still cancel quitting, in which case nothing is installed or reopened.
    func restart(installing: Bool = false) {
        installsOnQuit = installing
        reopensOnQuit = true
        quit()
        installsOnQuit = false
        reopensOnQuit = false
    }

    /// Called once the app is certain to quit.
    func finishQuitting() {
        timer?.invalidate()
        let pid = ProcessInfo.processInfo.processIdentifier
        if installsOnQuit, let package {
            do {
                let previous = try package.install(over: app)
                UpdateRecovery.remember(package.folder, for: app)
                do {
                    try UpdateRecovery.watch(app, previous: previous, folder: package.folder, after: pid)
                    return
                } catch {
                    // Without the watcher a broken update couldn't be undone, so stay on this version.
                    UpdateRecovery.forget()
                    try package.undo(over: app)
                }
            } catch {
                NSApp.activate(ignoringOtherApps: true)
                showError(error)
                // The folder now holds the only copy that passed its checks, so keep it and don't open the other.
                if case UpdatePackage.Problem.stranded = error { return }
            }
        }
        package?.discard()
        guard reopensOnQuit else { return }
        do { try Self.reopen(app, after: pid) } catch { showError(error) }
    }

    private static func reopen(_ app: URL, after pid: pid_t) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$2\"", "sh", String(pid), app.path]
        try helper.run()
    }

    private func tell(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "OK", bundle: .sketto))
        alert.runModal()
    }
}

@MainActor
final class UpdateWindow: NSWindowController, NSWindowDelegate {
    private let heading = label("", size: 17, weight: .semibold)
    private let detail = label("", size: 12.5, color: .secondaryLabelColor)
    private let notes = NSTextView()
    private let progress = NSProgressIndicator()
    private let action = ActionButton("")
    private let later = ActionButton(String(localized: "Later", bundle: .sketto))
    private let details = ActionButton(String(localized: "Release Notes", bundle: .sketto))
    var onAction: (() -> Void)?
    var onNotes: (() -> Void)?
    var onDismiss: (() -> Void)?

    init() {
        let frame = CGRect(x: 0, y: 0, width: 480, height: 330)
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.title = String(localized: "Software Update", bundle: .sketto)
        let root = FlippedView(frame: frame)
        w.contentView = root
        root.put(heading, 24, 18, 432, 26)
        detail.lineBreakMode = .byWordWrapping
        detail.maximumNumberOfLines = 2
        root.put(detail, 24, 48, 432, 36)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder
        root.put(scroll, 24, 92, 432, 168)
        notes.frame = CGRect(origin: .zero, size: scroll.contentSize)
        notes.isEditable = false
        notes.autoresizingMask = .width
        notes.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = notes
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        root.put(progress, 166, 287, 16, 16)
        w.delegate = self
        later.perform = { [weak self] in self?.window?.performClose(nil) }
        details.perform = { [weak self] in self?.onNotes?() }
        action.perform = { [weak self] in self?.onAction?() }
        action.keyEquivalent = "\r"
        root.put(details, 20, 280, 132, 31)
        root.put(later, 190, 280, 90, 31)
        root.put(action, 284, 280, 176, 31)
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        onDismiss?()
        return true
    }

    func show(_ release: Release, current: String, state: Updater.State, installs: Bool) {
        heading.stringValue = String(localized: "Sketto \(release.version) is available", bundle: .sketto)
        detail.stringValue = state == .ready ? String(localized: "The update is ready. Sketto will ask about unsaved work before it restarts.", bundle: .sketto)
            : installs ? String(localized: "You have \(current). Your settings stay as they are.", bundle: .sketto)
            : String(localized: "You have \(current). Download the new version and replace the app in Applications.", bundle: .sketto)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let plain = release.notes.replacingOccurrences(of: "(?m)^#+ ", with: "", options: .regularExpression)
        let text = (try? AttributedString(markdown: plain, options: options)).map { NSMutableAttributedString($0) } ?? NSMutableAttributedString(string: plain)
        let all = NSRange(location: 0, length: text.length)
        text.addAttributes([.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor], range: all)
        notes.textStorage?.setAttributedString(text)
        action.title = state == .ready ? String(localized: "Restart to Update", bundle: .sketto)
            : state == .downloading ? String(localized: "Downloading…", bundle: .sketto)
            : installs ? String(localized: "Update", bundle: .sketto) : String(localized: "Open Download Page", bundle: .sketto)
        action.setAccessibilityLabel(action.title)
        action.isEnabled = state != .downloading
        if state == .downloading { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
