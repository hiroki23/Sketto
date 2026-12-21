import AppKit

/// Let macOS own the crosshair, the Dock and Space-to-select-window interaction.
/// No display enumeration or screen-sized bitmap is needed before the first drag.
@MainActor
final class PinCapture {
    private let process = Process()
    private weak var pins: PinController?

    init(pins: PinController) { self.pins = pins }

    func cancel() {
        if process.isRunning { process.terminate() }
    }

    func select() async throws -> (image: CGImage, bounds: CGRect, region: CaptureRegion?) {
        try Task.checkCancellation()
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let output = directory.appendingPathComponent("Selection.png")
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-o", "-t", "png", output.path]
        let restore = pins?.hideForCapture()
        defer { restore?() }
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { child in
                continuation.resume(returning: child.terminationStatus)
            }
            do { try process.run() }
            catch { continuation.resume(throwing: error) }
        }
        try Task.checkCancellation()
        // Escape and Control (copy to clipboard) can both finish without a file.
        guard files.fileExists(atPath: output.path) else { throw SkettoError.cancelled }
        guard status == 0 else { throw SkettoError.unreadable }
        let mouse = CaptureSource.cursor
        let scale = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.backingScaleFactor ?? 1
        let image = try await Self.decode(output)
        if let bounds = Self.screenBounds(output, pixels: image.pixelSize) {
            let region = NSScreen.screens.compactMap { screen -> CaptureRegion? in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                else { return nil }
                let display = CGDisplayBounds(id)
                guard display.contains(bounds) else { return nil }
                return CaptureRegion(display: id, rect: bounds.offsetBy(dx: -display.minX, dy: -display.minY))
            }.first
            return (image, bounds, region)
        }
        return (image, Self.centered(at: mouse, pixels: image.pixelSize, scale: scale), nil)
    }

    nonisolated private static func decode(_ url: URL) async throws -> CGImage {
        try Files.image(Data(contentsOf: url))
    }

    // The system may omit the rectangle (e.g. for window captures). Do not
    // depend on parsing OS debug logs or monitor the user's global mouse events.
    nonisolated static func screenBounds(_ url: URL, pixels: CGSize) -> CGRect? {
        var buffer = Data(count: 1024)
        let length = buffer.withUnsafeMutableBytes {
            getxattr(url.path, "com.apple.metadata:kMDItemScreenCaptureGlobalRect", $0.baseAddress, $0.count, 0, 0)
        }
        guard length > 0, let numbers = try? PropertyListSerialization.propertyList(
            from: buffer.prefix(length), format: nil) as? [Double], numbers.count == 4,
            numbers.allSatisfy(\.isFinite), numbers[2] > 0, numbers[3] > 0 else { return nil }
        let rect = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        let scale = pixels.width / rect.width
        guard scale >= 1, scale <= 4, abs(rect.height * scale - pixels.height) <= 2 else { return nil }
        return rect
    }

    nonisolated static func centered(at point: CGPoint, pixels: CGSize, scale: CGFloat) -> CGRect {
        let size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        return CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                      width: size.width, height: size.height)
    }
}
