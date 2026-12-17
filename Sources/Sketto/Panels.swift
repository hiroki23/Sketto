import AppKit
import UniformTypeIdentifiers

@MainActor
final class ExportPanel: NSObject {
    private let panel = NSSavePanel()
    private let formatMenu = NSPopUpButton()
    private let qualityLabel = label(String(localized: "Quality", bundle: .sketto))
    private let quality = NSSlider(value: 0.92, minValue: 0.2, maxValue: 1, target: nil, action: nil)
    private let filter = NSButton(checkboxWithTitle: String(localized: "Annotated pages only", bundle: .sketto), target: nil, action: nil)
    private let detail = label("", size: 11, color: .secondaryLabelColor)
    private let formats = Format.forSharing
    private let hasPages: Bool
    private var format: Format { formats[formatMenu.indexOfSelectedItem] }

    init(title: String, format: Format, hasPages: Bool) {
        self.hasPages = hasPages
        super.init()
        panel.title = String(localized: "Export", bundle: .sketto)
        panel.nameFieldStringValue = Files.filename(title, format: format)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        let controls = FlippedView(frame: CGRect(x: 0, y: 0, width: 398, height: 111))
        controls.put(label(String(localized: "Format", bundle: .sketto)), 10, 4, 90, 24)
        formatMenu.addItems(withTitles: formats.map(\.title))
        formatMenu.selectItem(at: formats.firstIndex(of: format) ?? 0)
        formatMenu.target = self
        formatMenu.action = #selector(changed)
        controls.put(formatMenu, 102, 0, 268, 30)
        controls.put(qualityLabel, 10, 42, 86, 23)
        quality.doubleValue = UserDefaults.standard.double(forKey: "quality")
        controls.put(quality, 106, 39, 259, 27)
        controls.put(filter, 105, 41, 257, 23)
        controls.put(detail, 10, 78, 385, 22)
        panel.accessoryView = controls
        changed()
    }

    @objc private func changed() {
        let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = Files.filename(name, format: format)
        let pages = format.isPDF && hasPages
        qualityLabel.isHidden = pages
        filter.isHidden = !pages
        quality.isHidden = pages
        quality.isEnabled = format.hasQuality
        detail.stringValue = hasPages && !format.isPDF ? String(localized: "Only the current page will be exported.", bundle: .sketto) : String(localized: "Export flattens annotations. Use Save to keep them editable.", bundle: .sketto)
    }

    func present(on window: NSWindow, completion: @escaping (URL, Format, Double, Bool) -> Void) {
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(quality.doubleValue, forKey: "quality")
            completion(url, format, quality.doubleValue, !filter.isHidden && filter.state == .on)
        }
    }
}

private extension NSTextField {
    // AppKit can display 1000 as "1,000" and read it back as 1 after focus.
    var pixelCount: Int {
        get {
            let input = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input
            if let count = Int(digits) { return count }
            // Accept pasted local grouping only if the entire value round-trips.
            guard let count = try? Int(digits, format: .number, lenient: false),
                  count.formatted() == digits else { return 0 }
            return count
        }
        set { stringValue = String(newValue) }
    }
}

@MainActor
final class SizePanel: NSObject {
    let alert = NSAlert()
    private let width = NSTextField()
    private let height = NSTextField()
    private let lockRatio = NSButton(checkboxWithTitle: String(localized: "Lock aspect ratio", bundle: .sketto), target: nil, action: nil)
    private let clear = NSButton(checkboxWithTitle: String(localized: "Transparent background", bundle: .sketto), target: nil, action: nil)
    private let slider = NSSlider(value: 100, minValue: 1, maxValue: 300, target: nil, action: nil)
    private let percent = label("100%", size: 12, color: .secondaryLabelColor, alignment: .right)
    private let original: CGSize
    private let newFile: Bool
    var targetSize: CGSize { CGSize(width: width.pixelCount, height: height.pixelCount) }

    init(size: CGSize, newFile: Bool = false) {
        original = size
        self.newFile = newFile
        super.init()
        alert.messageText = newFile ? String(localized: "New Canvas", bundle: .sketto) : String(localized: "Resize Image", bundle: .sketto)
        alert.informativeText = newFile ? String(localized: "Enter the canvas size in pixels.", bundle: .sketto) : String(localized: "Current size  \(size.label) px", bundle: .sketto)
        alert.addButton(withTitle: newFile ? String(localized: "Create", bundle: .sketto) : String(localized: "Apply", bundle: .sketto))
        alert.addButton(withTitle: String(localized: "Cancel", bundle: .sketto))
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 332, height: newFile ? 88 : 128))
        view.put(label(String(localized: "Width", bundle: .sketto)), 1, 5, 40, 24)
        view.put(width, 46, 2, 86, 26)
        view.put(label("×"), 141, 5, 17, 24)
        view.put(label(String(localized: "Height", bundle: .sketto)), 163, 5, 45, 24)
        view.put(height, 211, 2, 86, 26)
        view.put(label("px"), 302, 5, 25, 24)
        width.pixelCount = Int(size.width)
        width.setAccessibilityLabel(String(localized: "Width", bundle: .sketto))
        height.pixelCount = Int(size.height)
        height.setAccessibilityLabel(String(localized: "Height", bundle: .sketto))
        width.delegate = self
        height.delegate = self
        if newFile {
            view.put(clear, 0, 46, 205, 24)
        } else {
            lockRatio.state = .on
            view.put(lockRatio, 0, 44, 200, 24)
            slider.target = self
            slider.action = #selector(slide)
            view.put(slider, 0, 85, 257, 24)
            view.put(percent, 262, 90, 65, 20)
        }
        alert.accessoryView = view
        alert.window.initialFirstResponder = width
    }

    @objc private func slide() {
        let p = CGFloat(slider.integerValue) / 100
        width.pixelCount = Int(max(1, (original.width * p).rounded()))
        height.pixelCount = Int(max(1, (original.height * p).rounded()))
        validate()
    }

    private func validate() {
        let size = targetSize
        alert.buttons[0].isEnabled = size.isUsable
        guard !newFile, size.isUsable else { return }
        let ratio = size.width * 100 / original.width
        slider.doubleValue = ratio
        percent.stringValue = String(format: "%.0f%%", ratio)
    }

    func present(on window: NSWindow, action: @escaping (CGSize, Bool) -> Void) {
        alert.beginSheetModal(for: window) { [self] response in
            let size = targetSize
            if response == .alertFirstButtonReturn && size.isUsable { action(size, clear.state == .on) }
        }
    }
}
extension SizePanel: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        if !newFile, lockRatio.state == .on, let field = obj.object as? NSTextField {
            let value = field.pixelCount
            if (1...100_000).contains(value) {
                if field === width {
                    height.pixelCount = max(1, Int((CGFloat(value) * original.height / original.width).rounded()))
                } else {
                    width.pixelCount = max(1, Int((CGFloat(value) * original.width / original.height).rounded()))
                }
            }
        }
        validate()
    }
}
