import AppKit
import ImageIO
import Testing
@testable import Sketto

// Rebuild the editable tutorial and README preview from the app's own controls.
// No screen capture, clipboard access, or real user documents are involved.
@MainActor
private func snapshot(of view: NSView, scale: Int = 2) throws -> CGImage {
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale,
        pixelsHigh: Int(bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = bounds.size
    view.cacheDisplay(in: bounds, to: rep)
    return try #require(rep.cgImage)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_EXPORT_PREVIEW"] == "1"))
@MainActor func buildTutorial() throws {
    _ = NSApplication.shared
    let directory = URL(fileURLWithPath: ".claude/tmp/preview", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let settings = SettingsWindow(hotkeys: Hotkeys())
    let w = try #require(settings.window)
    w.appearance = NSAppearance(named: .aqua)
    defer { w.close() }
    let controls = try snapshot(of: #require(w.contentView))
    let size = CGSize(width: 1680, height: CGFloat(controls.height) + 116)
    let screen = try Drawing.bitmap(size) { g in
        g.setFillColor(Ink(0xEFF3FA).color.cgColor)
        g.fill(size.rect)
        let box = CGRect(origin: CGPoint(x: 630, y: 58), size: controls.pixelSize)
        let border = CGPath(roundedRect: box, cornerWidth: 28, cornerHeight: 28, transform: nil)
        g.withState {
            g.setShadow(offset: CGSize(width: 0, height: -7), blur: 32, color: Ink(0x19304A).color.withAlphaComponent(0.18).cgColor)
            g.setFillColor(Ink(0xFAFAFB).color.cgColor)
            g.addPath(border)
            g.fillPath()
        }
        g.withState {
            g.addPath(border)
            g.clip()
            g.paint(controls, in: box)
        }
    }
    var marks = [Mark]()
    func text(_ s: String, x: CGFloat = 72, y: CGFloat, width: CGFloat = 7, color: UInt32 = 0x263758) {
        var paint = Paint()
        paint.width = width
        paint.outline = false
        paint.ink = Ink(color)
        var m = Mark(.text, paint, at: CGPoint(x: x, y: y))
        m.text = s
        marks.append(m)
    }
    func step(_ n: Int, _ label: String, y: CGFloat, target: CGPoint? = nil) {
        var paint = Paint()
        paint.stamp = .step
        paint.width = 10
        var m = Mark(.stamp, paint, at: CGPoint(x: 108, y: y))
        m.stepNumber = n
        m.text = label
        marks.append(m)
        if let target {
            paint.width = 9
            marks.append(Mark(.arrow, paint, at: CGPoint(x: m.labelRect.maxX + 18, y: y), to: target))
        }
    }
    text(String(localized: "Set up shortcuts", bundle: .sketto), y: 58, width: 8.6)
    step(1, String(localized: "Enable shortcuts", bundle: .sketto), y: 215, target: CGPoint(x: 674, y: 173))
    step(2, String(localized: "Pick an action", bundle: .sketto), y: 352, target: CGPoint(x: 657, y: 320))
    var pink = Paint()
    pink.width = 6
    marks.append(Mark(.rounded, pink, at: CGPoint(x: 674, y: 283), to: CGPoint(x: 1502, y: 350)))
    step(3, String(localized: "Press new keys", bundle: .sketto), y: 489)
    text(String(localized: "Quick capture", bundle: .sketto), y: 630, width: 7.5)
    text(String(localized: "⌃⌥S    Select an area", bundle: .sketto), y: 716, width: 5.5)
    text(String(localized: "⌃⌥W   Capture a window", bundle: .sketto), y: 783, width: 5.5)
    text(String(localized: "⌃⌥V    Edit from clipboard", bundle: .sketto), y: 850, width: 5.5)
    text(String(localized: "Optional pin shortcuts", bundle: .sketto), y: 950, width: 5.8)
    text(String(localized: "⌃⌥F    Capture and pin", bundle: .sketto), y: 1022, width: 5.5)
    text(String(localized: "⌃⌥P    Pin from clipboard", bundle: .sketto), y: 1089, width: 5.5)
    let document = Document(Sheet(paper: Paper(screen), marks: marks))
    let sample = directory.appendingPathComponent("Shortcuts.skt")
    try Files.export(document, format: .skt).write(to: sample, options: .atomic)
    let read = try Files.open(sample)
    #expect(read.page.marks == document.page.marks)
    let domain = "io.github.hiroki23.Sketto.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let editor = Editor(read, defaults: defaults)
    let workspace = Workspace(editor: editor, isNew: false)
    let window = NSWindow(contentRect: workspace.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    defer { window.close() }
    window.contentView = workspace
    editor.onChange = { [weak workspace] in workspace?.refresh() }
    workspace.refresh()
    window.contentView?.layoutSubtreeIfNeeded()
    workspace.canvas.adjustSize(.fit)
    let image = try snapshot(of: workspace)
    try Files.encode(image).write(to: directory.appendingPathComponent("Editor.png"), options: .atomic)
    try exportDemo(workspace, to: directory.appendingPathComponent("Demo.gif"))
    let box = try #require(editor.marks.first { $0.tool.isBox })
    editor.selection = [box.id]
    editor.update()
    let more = workspace.canvas.selectionButton
    #expect(!more.isHidden)
    try Files.encode(snapshot(of: workspace, scale: 1)).write(to: directory.appendingPathComponent("Selection.png"))
    more.performClick(nil)
    #expect((workspace.subviews.last as? ToolPalette)?.scope == .mark(box.id))
    try Files.encode(snapshot(of: workspace, scale: 1)).write(to: directory.appendingPathComponent("SelectionMenu.png"))
    workspace.tools.hide()
    let location = workspace.canvas.convert(workspace.canvas.point(box.bounds.center), to: nil)
    let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
        timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    workspace.canvas.rightMouseDown(with: click)
    let menu = try #require(workspace.subviews.last as? ToolPalette)
    #expect(menu.scope == .mark(box.id))
    try Files.encode(snapshot(of: workspace, scale: 1)).write(to: directory.appendingPathComponent("Context.png"))
    workspace.tools.showSizes()
    try Files.encode(snapshot(of: workspace, scale: 1)).write(to: directory.appendingPathComponent("Sizes.png"))
    for tool in [Tool.arrow, .text, .rectangle, .pen, .stamp, .mosaic] {
        workspace.tools.choose(tool)
        let palette = try #require(workspace.subviews.last as? ToolPalette)
        workspace.layoutSubtreeIfNeeded()
        let shot = try snapshot(of: workspace)
        let name = tool.rawValue + ".png"
        try Files.encode(shot).write(to: directory.appendingPathComponent(name), options: .atomic)
        let swatch = try snapshot(of: palette)
        try Files.encode(swatch).write(to: directory.appendingPathComponent("palette-" + name))
    }

    for tool in [Tool.arrow, .rectangle, .pen, .text] {
        workspace.tools.choose(tool)
        let styles = try #require(workspace.subviews.last as? ToolPalette)
        let area = CGRect(x: 0, y: styles.frame.minY - 10, width: styles.frame.maxX + 12, height: styles.frame.height + 20)
        for (name, color, appearance) in [
            ("Blue", Ink.palette[6], NSAppearance.Name.aqua),
            ("White", Ink.palette[10], .aqua),
            ("Yellow", Ink.palette[3], .aqua),
            ("Green", Ink.palette[4], .aqua),
            ("Gray", Ink.palette[9], .darkAqua),
            ("Black", Ink.palette[8], .darkAqua)
        ] {
            window.appearance = NSAppearance(named: appearance)
            editor.setStyle { $0.ink = color }
            let crop = try #require(snapshot(of: workspace).cropping(to: area.applying(CGAffineTransform(scaleX: 2, y: 2))))
            try Files.encode(crop).write(to: directory.appendingPathComponent("\(tool.rawValue)-\(name).png"))
        }
    }
    window.appearance = NSAppearance(named: .aqua)
    workspace.tools.hide()
    let heading = try #require(editor.marks.first { $0.tool == .text })
    editor.selection = [heading.id]
    editor.update()
    workspace.canvas.selectionButton.performClick(nil)
    let textMenu = try #require(workspace.subviews.last as? ToolPalette)
    #expect(textMenu.scope == .mark(heading.id))
    try Files.encode(snapshot(of: textMenu)).write(to: directory.appendingPathComponent("TextPlain.png"))
    textMenu.variants[0].performClick(nil)
    try Files.encode(snapshot(of: workspace, scale: 1)).write(to: directory.appendingPathComponent("TextContext.png"))
    let light = try snapshot(of: textMenu)
    try Files.encode(light).write(to: directory.appendingPathComponent("TextOutline.png"))
    window.appearance = NSAppearance(named: .darkAqua)
    let dark = try snapshot(of: textMenu)
    try Files.encode(dark).write(to: directory.appendingPathComponent("TextDark.png"))
    // The margin behind the size samples must follow an appearance change while the menu stays open.
    #expect(try colorAt(light, 6, light.height / 2).color.brightnessComponent > 0.5)
    #expect(try colorAt(dark, 6, dark.height / 2).color.brightnessComponent < 0.5)
}

// Replay the sample in the real editor. The canvas draws each in-progress
// shape just as it would during a drag, without recording the desktop.
@MainActor
private func exportDemo(_ workspace: Workspace, to url: URL) throws {
    let editor = workspace.editor
    let originals = editor.marks
    let tool = editor.tool
    defer {
        workspace.canvas.draft = nil
        editor.marks = originals
        editor.select(tool)
        workspace.refresh()
    }

    let steps = originals.filter { $0.tool != .text }
    let framesPerDrag = 13
    let frameCount = 2 + steps.reduce(0) { $0 + ($1.tool == .stamp ? 1 : framesPerDrag) }
    let gif = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frameCount, nil))
    CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)

    func frame(_ seconds: Double) throws {
        workspace.refresh()
        let image = try snapshot(of: workspace, scale: 1)
        let options = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: seconds]]
        CGImageDestinationAddImage(gif, image, options as CFDictionary)
    }

    editor.marks = originals.filter { $0.tool == .text }
    try frame(0.55)
    for mark in steps {
        editor.select(mark.tool)
        if mark.tool != .stamp {
            for index in 1..<framesPerDrag {
                let t = CGFloat(index) / CGFloat(framesPerDrag)
                var draft = mark
                draft.end = mark.start + (mark.end - mark.start) * (t * t * (3 - 2 * t))
                workspace.canvas.draft = draft
                try frame(0.05)
            }
            workspace.canvas.draft = nil
        }
        editor.marks.append(mark)
        try frame(mark.tool == .stamp ? 0.65 : 0.45)
    }
    editor.select(.arrow)
    try frame(2.0)
    try #require(CGImageDestinationFinalize(gif))
    let result = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(CGImageSourceGetCount(result) == frameCount)
}
