import AppKit
@preconcurrency import AVFoundation
import ScreenCaptureKit

@MainActor
final class CaptureManager {
    var onImage: ((CGImage) -> Void)?
    var onCountdown: ((Int?) -> Void)?
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }
    private var overlay: CaptureOverlay?
    private var pinCapture: PinCapture?
    private var camera: Camera?
    var previous: CaptureRegion? {
        get {
            guard let d = UserDefaults.standard.data(forKey: "previousRegion") else { return nil }
            return try? JSONDecoder().decode(CaptureRegion.self, from: d)
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "previousRegion")
        }
    }

    func cancel() {
        task?.cancel()
        overlay?.finish(nil)
        pinCapture?.cancel()
        camera?.cancel()
    }

    // The destination belongs to this request, even if it is cancelled or another
    // shortcut is pressed while the selection overlay is up.
    func start(_ mode: CaptureMode, delayedPointer: Bool = false,
               picker: PinCapture? = nil,
               destination: ((CGImage, CGRect?) -> Void)? = nil) {
        guard task == nil else { NSSound.beep(); return }
        let point = CaptureSource.cursor
        let wasActive = NSApp.isActive
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.overlay = nil
                self.pinCapture = nil
                self.camera = nil
                self.task = nil
                self.onCountdown?(nil)
            }
            do {
                let image: CGImage
                var bounds: CGRect?
                if mode == .camera {
                    NSApp.activate(ignoringOtherApps: true)
                    let camera = Camera()
                    self.camera = camera
                    image = try await camera.takePhoto()
                } else if let picker {
                    self.pinCapture = picker
                    let selection = try await picker.select()
                    image = selection.image
                    bounds = selection.bounds
                    if let region = selection.region { previous = region }
                } else {
                    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                        self.permissionAlert()
                        return
                    }
                    if delayedPointer {
                        try await self.countdown(seconds: 2)
                        (image, bounds) = try await self.capture(.pointer, at: CaptureSource.cursor)
                    } else {
                        if mode == .menu && wasActive { NSApp.hide(nil) }
                        if mode != .pointer && destination == nil { try await Task.sleep(nanoseconds: 135_000_000) }
                        (image, bounds) = try await self.capture(mode, at: point)
                    }
                }
                try Task.checkCancellation()
                if let destination {
                    destination(image, bounds)
                } else {
                    NSApp.unhide(nil)
                    self.onImage?(image)
                }
            } catch {
                if wasActive { NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true) }
                if error is CancellationError { return }
                if case SkettoError.cancelled = error { return }
                if !CGPreflightScreenCaptureAccess() && mode != .camera { self.permissionAlert() }
                else { showError(error, window: NSApp.mainWindow) }
            }
        }
    }

    // Bounds use global screen points (top-left origin), independently of bitmap scale.
    private func capture(_ mode: CaptureMode, at point: CGPoint) async throws -> (CGImage, CGRect?) {
        if mode == .menu { try await countdown() }
        if mode == .repeatRegion {
            guard let previous else { throw SkettoError.message(String(localized: "Capture an area first.", bundle: .sketto)) }
            return (try await recapture(previous), nil)
        }
        let source = try await CaptureSource.available()
        let cursor = UserDefaults.standard.bool(forKey: "showPointer")
        try Task.checkCancellation()
        switch mode {
        case .pointer:
            let target = source.under(point)
            return (try await source.window(target), target?.frame)
        case .display:
            let screen = try await source.freeze(source.display(at: point), cursor: cursor)
            return (screen.image, screen.frame)
        default: break
        }
        var frozen = [FrozenScreen]()
        for display in source.content.displays {
            frozen.append(try await source.freeze(display, cursor: cursor))
        }
        try Task.checkCancellation()
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        let picker = CaptureOverlay(windows: source.candidates, windowMode: mode == .window)
        overlay = picker
        let choice = try await picker.select(frozen)
        overlay = nil
        try Task.checkCancellation()
        switch choice {
        case .region(let region):
            guard let frame = frozen.first(where: { $0.id == region.display }) else { throw SkettoError.unreadable }
            let result: CGImage
            if mode == .timer {
                frozen.removeAll()
                if NSApp.isActive { NSApp.hide(nil) }
                try await countdown()
                result = try await recapture(region)
            } else { result = try frame.image(in: region) }
            previous = region
            return (result, region.rect.offsetBy(dx: frame.frame.minX, dy: frame.frame.minY))
        case .window(let candidate):
            if mode == .timer {
                frozen.removeAll()
                if NSApp.isActive { NSApp.hide(nil) }
                try await countdown()
                let latest = try await CaptureSource.available()
                let target = latest.candidates.first { $0.id == candidate.id && $0.owner == candidate.owner }
                return (try await latest.window(target), target?.frame)
            }
            if mode == .menu, let screen = frozen.first(where: { $0.frame.contains(candidate.frame) }) {
                let local = candidate.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                return (try screen.image(in: CaptureRegion(display: screen.id, rect: local)), candidate.frame)
            }
            return (try await source.window(candidate), candidate.frame)
        }
    }

    private func recapture(_ region: CaptureRegion) async throws -> CGImage {
        let source = try await CaptureSource.available()
        guard let display = source.content.displays.first(where: { $0.displayID == region.display })
        else { throw SkettoError.message(String(localized: "The display you used last time is disconnected.", bundle: .sketto)) }
        let frame = try await source.freeze(display, cursor: UserDefaults.standard.bool(forKey: "showPointer"))
        return try frame.image(in: region)
    }
    private func countdown(seconds: Int? = nil) async throws {
        let preference = UserDefaults.standard.integer(forKey: "timerSeconds")
        let duration = seconds ?? ([3, 5, 10].contains(preference) ? preference : 5)
        for i in (1...duration).reversed() {
            onCountdown?(i)
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        onCountdown?(nil)
    }
    private func permissionAlert() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow Sketto to record your screen", bundle: .sketto)
        alert.informativeText = String(localized: "Open System Settings, choose Privacy & Security, and allow screen recording for Sketto. Restart Sketto if prompted. You can still paste images and edit files without this permission.", bundle: .sketto)
        alert.addButton(withTitle: String(localized: "Open System Settings", bundle: .sketto))
        alert.addButton(withTitle: String(localized: "Close", bundle: .sketto))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
final class Camera: NSObject, NSWindowDelegate, AVCapturePhotoCaptureDelegate {
    private var continuation: CheckedContinuation<CGImage, Error>?
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var window: NSWindow?
    private let queue = DispatchQueue(label: "io.github.hiroki23.Sketto.camera")

    func takePhoto() async throws -> CGImage {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw SkettoError.message(String(localized: "Allow camera access in System Settings.", bundle: .sketto))
        }
        try Task.checkCancellation()
        guard let device = AVCaptureDevice.default(for: .video) else {
            throw SkettoError.message(String(localized: "No camera is available.", bundle: .sketto))
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw SkettoError.message(String(localized: "Sketto couldn’t connect to the camera.", bundle: .sketto)) }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw SkettoError.message(String(localized: "This camera can’t take still photos.", bundle: .sketto)) }
        session.addOutput(output)
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 464),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = String(localized: "Take Photo", bundle: .sketto)
        w.delegate = self
        let root = FlippedView(frame: w.contentView!.bounds)
        w.contentView = root
        let preview = root.put(NSView(), 0, 0, 640, 404)
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        preview.layer = layer
        preview.wantsLayer = true
        let shutter = ActionButton(String(localized: "Capture", bundle: .sketto), icon: "camera.fill") { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
        shutter.keyEquivalent = "\r"
        root.put(shutter, 264, 416, 112, 34)
        let stop = ActionButton(String(localized: "Cancel", bundle: .sketto)) { [weak self] in self?.cancel() }
        stop.keyEquivalent = "\u{1b}"
        root.put(stop, 12, 416, 110, 34)
        window = w
        w.center()
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            w.makeKeyAndOrderFront(nil)
            queue.async { [session] in session.startRunning() }
        }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            if let error { self.finish(.failure(error)) }
            else if let data { self.finish(Result { try Files.image(data) }) }
            else { self.finish(.failure(SkettoError.unreadable)) }
        }
    }
    func windowWillClose(_ notification: Notification) { cancel() }
    func cancel() { finish(.failure(SkettoError.cancelled)) }
    private func finish(_ result: Result<CGImage, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        queue.async { [session] in session.stopRunning() }
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        continuation.resume(with: result)
    }
}
