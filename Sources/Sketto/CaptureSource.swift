import AppKit
import ScreenCaptureKit

enum CaptureMode: String, CaseIterable {
    case region, pointer, window, display, repeatRegion, timer, menu, camera
    var title: String {
        switch self {
        case .region: return String(localized: "Select Area", bundle: .sketto)
        case .pointer: return String(localized: "Capture Window Under Pointer", bundle: .sketto)
        case .window: return String(localized: "Select Window", bundle: .sketto)
        case .display: return String(localized: "Capture Entire Screen", bundle: .sketto)
        case .repeatRegion: return String(localized: "Capture Last Area", bundle: .sketto)
        case .timer: return String(localized: "Timed Capture", bundle: .sketto)
        case .menu: return String(localized: "Capture Menu", bundle: .sketto)
        case .camera: return String(localized: "Take Photo", bundle: .sketto)
        }
    }
    var icon: String {
        switch self {
        case .region: return "viewfinder"
        case .pointer: return "cursorarrow.click.2"
        case .window: return "macwindow"
        case .display: return "display"
        case .repeatRegion: return "repeat"
        case .timer: return "timer"
        case .menu: return "menubar.rectangle"
        case .camera: return "camera"
        }
    }
    var shortcut: (String, NSEvent.ModifierFlags) {
        switch self {
        case .region: return ("5", [.command, .shift])
        case .display: return ("6", [.command, .shift])
        case .repeatRegion: return ("5", [.command, .option, .shift])
        case .window: return ("w", [.command, .shift])
        case .timer: return ("5", [.command, .control, .shift])
        case .camera: return ("t", [.command, .shift])
        default: return ("", [])
        }
    }
}

struct WindowCandidate: Equatable {
    let id: CGWindowID
    let owner: pid_t
    let frame: CGRect
    let layer: Int
    let alpha: CGFloat

    static func hit(_ point: CGPoint, in windows: [Self], excluding process: pid_t) -> Self? {
        windows.first {
            $0.owner != process && $0.alpha > 0.01 && $0.layer >= 0 && $0.layer < 1000 &&
            $0.frame.width >= 4 && $0.frame.height >= 4 && $0.frame.contains(point)
        }
    }
}

struct CaptureRegion: Codable, Equatable {
    let display: CGDirectDisplayID
    let rect: CGRect

    func pixels(points: CGSize, pixels: CGSize) throws -> CGRect {
        guard points.width > 0, points.height > 0, rect.width > 0, rect.height > 0,
              points.rect.contains(rect) else {
            throw SkettoError.message(String(localized: "The selected area is outside the screen. Select a different area.", bundle: .sketto))
        }
        let sx = pixels.width / points.width, sy = pixels.height / points.height
        let r = rect.applying(CGAffineTransform(scaleX: sx, y: sy)).integral.intersection(pixels.rect)
        guard r.size.isUsable else { throw SkettoError.imageSize }
        return r
    }
}

struct FrozenScreen {
    let id: CGDirectDisplayID
    let frame: CGRect
    let image: CGImage

    func image(in region: CaptureRegion) throws -> CGImage {
        guard region.display == id else { throw SkettoError.message(String(localized: "The display used for this capture is unavailable.", bundle: .sketto)) }
        let area = try region.pixels(points: frame.size, pixels: image.pixelSize)
        guard let output = image.cropping(to: area) else { throw SkettoError.unreadable }
        // Detach the crop from the full-screen backing store.
        return try Drawing.bitmap(output.pixelSize) { $0.paint(output, in: output.pixelSize.rect) }
    }
}

@MainActor
struct CaptureSource {
    let content: SCShareableContent
    let candidates: [WindowCandidate]

    static var cursor: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    }

    static func available() async throws -> CaptureSource {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // CGWindowList is ordered front to back. ScreenCaptureKit supplies the actual pixels.
        let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return CaptureSource(content: content, candidates: candidates(in: content, records: records))
    }

    static func candidates(in content: SCShareableContent, records: [[String: Any]]) -> [WindowCandidate] {
        let eligible = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        return records.compactMap { row in
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let w = eligible[id], let owner = w.owningApplication else { return nil }
            return WindowCandidate(id: id, owner: owner.processID, frame: w.frame, layer: w.windowLayer,
                                   alpha: row[kCGWindowAlpha as String] as? CGFloat ?? 1)
        }
    }

    func display(at point: CGPoint) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.frame.contains(point) }) ?? content.displays.first
        else { throw SkettoError.message(String(localized: "No display found.", bundle: .sketto)) }
        return display
    }

    func under(_ point: CGPoint) -> WindowCandidate? {
        WindowCandidate.hit(point, in: candidates, excluding: ProcessInfo.processInfo.processIdentifier)
    }

    static func screenshot(filter: SCContentFilter, size: CGSize, cursor: Bool = false) async throws -> CGImage {
        let scale = max(1, CGFloat(filter.pointPixelScale))
        let output = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        guard output.isUsable else { throw SkettoError.imageSize }
        let config = SCStreamConfiguration()
        config.width = Int(output.width)
        config.height = Int(output.height)
        config.showsCursor = cursor
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    func window(_ candidate: WindowCandidate?) async throws -> CGImage {
        guard let candidate, let window = content.windows.first(where: { $0.windowID == candidate.id })
        else { throw SkettoError.message(String(localized: "Move the pointer over the window you want to capture and try again.", bundle: .sketto)) }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try await Self.screenshot(filter: filter, size: window.frame.size)
    }

    func freeze(_ display: SCDisplay, cursor: Bool = false) async throws -> FrozenScreen {
        let own = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingWindows: own)
        let image = try await Self.screenshot(filter: filter, size: display.frame.size, cursor: cursor)
        return FrozenScreen(id: display.displayID, frame: display.frame, image: image)
    }
}
