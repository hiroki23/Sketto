import AppKit

// Window geometry is in screen points. No display operation resamples the source.
struct PinPlacement {
    private(set) var original: CGRect
    var frame: CGRect
    var opacity: CGFloat = 1
    var locked = false
    var allSpaces = true

    init(frame: CGRect) {
        original = frame
        self.frame = frame
    }

    static func capture(_ bounds: CGRect, primaryTop: CGFloat) -> PinPlacement {
        PinPlacement(frame: CGRect(x: bounds.minX, y: primaryTop - bounds.maxY,
                                   width: bounds.width, height: bounds.height))
    }

    static func centered(_ pixels: CGSize, in screen: CGRect, scale: CGFloat) -> PinPlacement {
        let factor = min(1 / max(1, scale), screen.width * 0.7 / pixels.width, screen.height * 0.7 / pixels.height)
        return PinPlacement(frame: centeredSize(pixels, factor, at: screen.center))
    }

    private static func centeredSize(_ size: CGSize, _ scale: CGFloat, at point: CGPoint) -> CGRect {
        let w = max(1, size.width * scale), h = max(1, size.height * scale)
        return CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
    }

    // After a crop, rotation or page change, retain the old footprint without stretching.
    mutating func fitImage(_ size: CGSize) {
        func fit(_ rect: CGRect) -> CGRect {
            let factor = min(rect.width / size.width, rect.height / size.height)
            return Self.centeredSize(size, factor, at: rect.center)
        }
        frame = fit(frame)
        original = fit(original)
    }

    mutating func zoom(by factor: CGFloat, in screen: CGRect) {
        guard !locked else { return }
        let minimum = min(1, 40 / max(original.width, original.height))
        let scale = max(minimum, frame.width / original.width * factor)
        frame = Self.centeredSize(original.size, scale, at: frame.center)
        constrain(to: screen)
    }

    mutating func constrain(to screen: CGRect) {
        let scale = min(1, screen.width / frame.width, screen.height / frame.height)
        if scale < 1 { frame = Self.centeredSize(frame.size, scale, at: frame.center) }
        frame.origin.x = max(screen.minX, min(screen.maxX - frame.width, frame.minX))
        frame.origin.y = max(screen.minY, min(screen.maxY - frame.height, frame.minY))
    }

    mutating func reset(in screen: CGRect) {
        frame = original
        opacity = 1
        locked = false
        constrain(to: screen)
    }
}
