import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Sketto

// Tell the whole story in one animation: capture, float, mark up, hand over.
// The editor, pin toolbar and marks come from the app. The desktop, quote and chat are made up,
// so nothing is captured from the real screen.
@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_EXPORT_PREVIEW"] == "1"))
@MainActor func buildStory() throws {
    _ = NSApplication.shared
    let directory = URL(fileURLWithPath: ".claude/tmp/preview", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let japanese = ProcessInfo.processInfo.environment["SKETTO_PREVIEW_LANGUAGE"] == "ja"
    let story = try Story(japanese ? .japanese : .english)
    defer { story.window.close() }
    try story.play()
    try story.write(to: directory.appendingPathComponent("Story.gif"))
}

private struct Script {
    let quote: String, items: [(String, String)], total: (String, String)
    let name: String, question: String, answer: String, field: String
    let labels: [String]

    static let english = Script(quote: "Quote", items: [("Design", "$1,200"), ("Photos", "$450"), ("Printing", "$380")],
        total: ("Total", "$2,030"), name: "Mori", question: "What changed in the quote?", answer: "These two!",
        field: "Message", labels: ["Added", "Updated"])
    static let japanese = Script(quote: "見積もり", items: [("デザイン", "120,000円"), ("撮影", "45,000円"), ("印刷", "38,000円")],
        total: ("合計", "203,000円"), name: "森さん", question: "どこが変わった？", answer: "この2か所です！",
        field: "メッセージ", labels: ["追加", "変更"])
}

@MainActor
private final class Story {
    enum Pointer { case arrow, crosshair, openHand, closedHand }
    private let size = CGSize(width: 968, height: 680)
    private let quoteFrame = CGRect(x: 32, y: 44, width: 440, height: 390)
    private let chatFrame = CGRect(x: 688, y: 40, width: 262, height: 600)
    private let editorFrame = CGRect(x: 12, y: 74, width: 665, height: 553)
    private let titleBar: CGFloat = 28
    private let region = CGRect(x: 46, y: 146, width: 412, height: 272)

    private let script: Script
    private let workspace: Workspace
    let window: NSWindow
    private let shot: CGImage
    private let controls: CGImage
    private var frames = [(image: CGImage, seconds: Double)]()

    // What the current frame shows.
    private var pointer = Pointer.arrow
    private var cursor = CGPoint(x: 560, y: 560)
    private var selection: CGRect?
    private var pin: CGRect?
    private var pinAlpha: CGFloat = 1
    private var lift: CGFloat?
    private var showsControls = false
    private var editor: CGImage?
    private var editorAlpha: CGFloat = 1
    private var carriesFile = false
    private var targeted = false
    private var answer: CGImage?
    private var typed = ""
    private var sent = false

    init(_ script: Script) throws {
        self.script = script
        let quoteFrame = quoteFrame, region = region
        shot = try Drawing.bitmap(CGSize(width: region.width * 2, height: region.height * 2)) { g in
            g.scaleBy(x: 2, y: 2)
            g.translateBy(x: -region.minX, y: -region.minY)
            g.useAppKit { Self.drawQuote(script, quoteFrame, g) }
        }
        let panel = PinPanel(image: shot, title: "", placement: PinPlacement(frame: region)) { _ in }
        defer { panel.close() }
        let bar = try #require(NSApp.windows.first { $0.frame.size == PinPanel.controlsSize }?.contentView)
        bar.appearance = NSAppearance(named: .aqua)
        controls = try snapshot(of: bar)

        let defaults = try #require(UserDefaults(suiteName: "io.github.hiroki23.Sketto.tests.story"))
        workspace = Workspace(editor: Editor(Document(Sheet(paper: Paper(shot))), defaults: defaults), isNew: false)
        let frame = CGRect(x: 0, y: 0, width: editorFrame.width, height: editorFrame.height - titleBar)
        window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = workspace
        workspace.editor.onChange = { [weak workspace] in workspace?.refresh() }
        workspace.editor.select(.arrow)
        workspace.layoutSubtreeIfNeeded()
        workspace.canvas.adjustSize(.fit)
    }

    // MARK: Story

    func play() throws {
        try hold(0.8)

        // Drag out an area with the macOS crosshair.
        pointer = .crosshair
        try move(to: region.origin, 0.4)
        let corner = CGPoint(x: region.maxX, y: region.maxY)
        try tween(0.6) { t in
            cursor = region.origin + (corner - region.origin) * t
            selection = CGRect(between: region.origin, and: cursor)
        }
        try hold(0.15)

        // The pin lifts exactly where it was cut, then moves aside.
        selection = nil
        pointer = .arrow
        pin = region
        for step in 0...8 {
            lift = CGFloat(step) / 8
            try hold(step == 8 ? 0.45 : 0.03)
        }
        lift = nil
        try move(to: CGPoint(x: 350, y: 350), 0.2)
        let from = region.origin, grip = cursor - from
        pinAlpha = 0.7
        try tween(0.5) { t in
            pin?.origin = from + CGPoint(x: 172, y: 170) * t
            cursor = pin!.origin + grip
        }
        pinAlpha = 1
        showsControls = true
        try hold(0.25)
        try move(to: CGPoint(x: controlsFrame.minX + 129, y: controlsFrame.midY + 2), 0.3)
        try hold(0.35)

        // Edit it with the real tools.
        pin = nil
        showsControls = false
        try refreshEditor()
        try tween(0.15) { editorAlpha = $0 }
        try hold(0.3)
        let rows: [(CGFloat, String, String)] = [
            (rowY(2), script.labels[0], script.items[2].1), (rowY(3), script.labels[1], script.total.1)
        ]
        for (index, row) in rows.enumerated() {
            let y = (row.0 - region.minY) * 2
            var paint = Paint()
            paint.stamp = .step
            paint.width = 9
            var step = Mark(.stamp, paint, at: CGPoint(x: 292, y: y))
            step.stepNumber = index + 1
            workspace.editor.selectSteps()
            try refreshEditor()
            try move(to: onScreen(step.start), 0.25)
            let blank = step
            workspace.editor.edit("") { $0.page.marks.append(blank) }
            try refreshEditor()
            try hold(0.2)
            step.text = row.1
            let labeled = step
            workspace.editor.edit("") { $0.page.marks[$0.page.marks.count - 1] = labeled }
            try refreshEditor()
            try hold(0.2)

            paint.width = 8
            let amount = (row.2 as NSString).size(withAttributes: Self.text(22, .bold)).width * 2
            let start = CGPoint(x: step.labelRect.maxX + 14, y: y)
            let end = CGPoint(x: (quoteFrame.maxX - 30 - region.minX) * 2 - amount - 14, y: y)
            workspace.editor.select(.arrow)
            try refreshEditor()
            try move(to: onScreen(start), 0.15)
            pointer = .crosshair
            var arrow = Mark(.arrow, paint, at: start, to: end)
            try tween(0.4) { t in
                arrow.end = start + (end - start) * t
                workspace.canvas.draft = arrow
                cursor = onScreen(arrow.end)
                try refreshEditor()
            }
            workspace.canvas.draft = nil
            arrow.end = end
            workspace.editor.edit("") { $0.page.marks.append(arrow) }
            try refreshEditor()
            pointer = .arrow
            try hold(0.15)
        }

        // Pick up the file and drop it into the chat.
        let tab = workspace.footer.drag
        let grab = tab.convert(tab.bounds.center, to: workspace) + editorFrame.origin + CGPoint(x: 0, y: titleBar)
        try move(to: grab, 0.35)
        pointer = .openHand
        let hover = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        tab.mouseEntered(with: hover)
        try refreshEditor()
        try hold(0.25)
        pointer = .closedHand
        carriesFile = true
        let drop = CGPoint(x: chatFrame.midX, y: chatFrame.maxY - 40)
        try tween(0.65) { t in
            cursor = grab + (drop - grab) * t - CGPoint(x: 0, y: 70 * sin(.pi * t))
            targeted = chatFrame.contains(cursor)
        }
        try hold(0.15)
        carriesFile = false
        tab.mouseExited(with: hover)
        try refreshEditor()
        targeted = false
        pointer = .arrow
        // The chat attaches the file. The person still writes the message and sends it.
        answer = try workspace.editor.page.rendered()
        try hold(0.4)
        for count in 1...script.answer.count {
            typed = String(script.answer.prefix(count))
            try hold(0.06)
        }
        try move(to: sendButton.center, 0.25)
        try hold(0.15)
        typed = ""
        sent = true
        try hold(0.3)
        try move(to: CGPoint(x: 800, y: 500), 0.3)
        try hold(1.8)
    }

    private func rowY(_ index: Int) -> CGFloat { Self.rowY(index, quoteFrame) }

    private func onScreen(_ pixel: CGPoint) -> CGPoint {
        let canvas = workspace.canvas
        return canvas.convert(canvas.point(pixel), to: workspace) + editorFrame.origin + CGPoint(x: 0, y: titleBar)
    }

    private func refreshEditor() throws {
        workspace.refresh()
        editor = try snapshot(of: workspace)
    }

    private func move(to point: CGPoint, _ seconds: Double) throws {
        let start = cursor
        try tween(seconds) { cursor = start + (point - start) * $0 }
    }

    private func tween(_ seconds: Double, _ change: (CGFloat) throws -> Void) throws {
        let count = max(1, Int((seconds / 0.05).rounded()))
        for index in 1...count {
            let t = CGFloat(index) / CGFloat(count)
            try change(t * t * (3 - 2 * t))
            try hold(0.05)
        }
    }

    private func hold(_ seconds: Double) throws { frames.append((try Drawing.bitmap(size) { g in g.useAppKit { draw(g) } }, seconds)) }

    // MARK: Drawing

    private static func text(_ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: UInt32 = 0x3B2A31)
        -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: Ink(color).color]
    }

    private static func rowY(_ index: Int, _ frame: CGRect) -> CGFloat { frame.minY + 134 + 64 * CGFloat(index) + (index == 3 ? 10 : 0) }

    private static func drawWindow(_ frame: CGRect, title: String, _ g: CGContext) {
        let shape = CGPath(roundedRect: frame, cornerWidth: 12, cornerHeight: 12, transform: nil)
        g.withState {
            g.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: Ink(0x5A1030).color.withAlphaComponent(0.28).cgColor)
            g.setFillColor(.white)
            g.addPath(shape)
            g.fillPath()
        }
        g.withState {
            g.addPath(shape)
            g.clip()
            g.setFillColor(Ink(0xF4ECEF).color.cgColor)
            g.fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 28))
        }
        for (index, color) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            g.setFillColor(Ink(UInt32(color)).color.cgColor)
            g.fillEllipse(in: CGRect(x: frame.minX + 11 + 18 * CGFloat(index), y: frame.minY + 8.5, width: 11, height: 11))
        }
        put(title, at: CGPoint(x: frame.midX, y: frame.minY + 14), text(13, .semibold, 0x7A656D), align: 0.5)
    }

    /// Centers the text on `point.y`. `align` is 0 for left, 0.5 for center and 1 for right.
    private static func put(_ string: String, at point: CGPoint, _ style: [NSAttributedString.Key: Any], align: CGFloat = 0) {
        let size = (string as NSString).size(withAttributes: style)
        (string as NSString).draw(at: CGPoint(x: point.x - size.width * align, y: point.y - size.height / 2), withAttributes: style)
    }

    private static func drawQuote(_ script: Script, _ frame: CGRect, _ g: CGContext) {
        drawWindow(frame, title: "", g)
        put(script.quote, at: CGPoint(x: frame.minX + 30, y: frame.minY + 66), text(28, .bold, 0x2B1A21))
        for (index, item) in (script.items + [script.total]).enumerated() {
            let y = rowY(index, frame), last = index == script.items.count
            put(item.0, at: CGPoint(x: frame.minX + 30, y: y), text(22, last ? .bold : .regular))
            put(item.1, at: CGPoint(x: frame.maxX - 30, y: y), text(22, last ? .bold : .regular), align: 1)
            guard !last else { continue }
            g.setFillColor(Ink(0xECDFE4).color.cgColor)
            g.fill(CGRect(x: frame.minX + 30, y: y + 32, width: frame.width - 60, height: 1))
        }
    }

    private func bubble(_ string: String, y: CGFloat, mine: Bool, _ g: CGContext) {
        let style = Self.text(16, .regular, mine ? 0xFFFFFF : 0x2B1A21)
        let box = (string as NSString).boundingRect(with: CGSize(width: 188, height: 200),
            options: .usesLineFragmentOrigin, attributes: style).size
        let width = ceil(box.width) + 26, height = ceil(box.height) + 18
        let frame = CGRect(x: mine ? chatFrame.maxX - 14 - width : chatFrame.minX + 14, y: y, width: width, height: height)
        g.setFillColor(Ink(mine ? 0xEF2365 : 0xF4ECEF).color.cgColor)
        g.addPath(CGPath(roundedRect: frame, cornerWidth: 16, cornerHeight: 16, transform: nil))
        g.fillPath()
        (string as NSString).draw(with: frame.insetBy(dx: 13, dy: 9), options: .usesLineFragmentOrigin, attributes: style)
    }

    private func drawChat(_ g: CGContext) {
        Self.drawWindow(chatFrame, title: script.name, g)
        bubble(script.question, y: chatFrame.minY + 46, mine: false, g)
        let width = chatFrame.width - 28, attached = answer != nil && !sent
        let thumbnail = CGSize(width: 150, height: 99)
        let height = attached ? 40 + thumbnail.height + 12 : 40
        let field = CGRect(x: chatFrame.minX + 14, y: chatFrame.maxY - 14 - height, width: width, height: height)
        let outline = CGPath(roundedRect: field, cornerWidth: 20, cornerHeight: 20, transform: nil)
        g.setFillColor(Ink(targeted ? 0xFFE3EC : 0xFFFFFF).color.cgColor)
        g.addPath(outline)
        g.fillPath()
        g.setStrokeColor(Ink(targeted ? 0xEF2365 : 0xDCCBD2).color.cgColor)
        g.setLineWidth(targeted ? 2 : 1)
        g.addPath(outline)
        g.strokePath()
        Self.put(typed.isEmpty ? script.field : typed, at: CGPoint(x: field.minX + 16, y: field.maxY - 20),
                 Self.text(15, .regular, typed.isEmpty ? 0xA08D95 : 0x2B1A21))
        g.setFillColor(Ink(attached ? 0xEF2365 : 0xDCCBD2).color.cgColor)
        g.fillEllipse(in: sendButton)
        Self.put("↑", at: sendButton.center, Self.text(16, .bold, 0xFFFFFF), align: 0.5)
        guard let answer else { return }
        let frame = attached
            ? CGRect(origin: CGPoint(x: field.minX + 12, y: field.minY + 12), size: thumbnail)
            : CGRect(x: chatFrame.minX + 14, y: chatFrame.minY + 126, width: width,
                     height: (width * CGFloat(answer.height) / CGFloat(answer.width)).rounded())
        let shape = CGPath(roundedRect: frame, cornerWidth: 12, cornerHeight: 12, transform: nil)
        g.withState {
            g.addPath(shape)
            g.clip()
            g.interpolationQuality = .high
            g.paint(answer, in: frame)
        }
        g.setStrokeColor(Ink(0xDCCBD2).color.cgColor)
        g.setLineWidth(1)
        g.addPath(shape)
        g.strokePath()
        if sent { bubble(script.answer, y: frame.maxY + 10, mine: true, g) }
    }

    private var sendButton: CGRect { CGRect(x: chatFrame.maxX - 48, y: chatFrame.maxY - 48, width: 28, height: 28) }

    private var controlsFrame: CGRect {
        guard let pin else { return .zero }
        return CGRect(origin: CGPoint(x: pin.midX - PinPanel.controlsSize.width / 2, y: pin.maxY + 4), size: PinPanel.controlsSize)
    }

    private func draw(_ g: CGContext) {
        g.setFillColor(Ink(0xF6B7C9).color.cgColor)
        g.fill(size.rect)
        for (color, y) in [(UInt32(0xF08FAB), CGFloat(440)), (0xE56A8F, 580)] {
            g.setFillColor(Ink(color).color.cgColor)
            g.move(to: CGPoint(x: 0, y: y))
            g.addQuadCurve(to: CGPoint(x: 500, y: y), control: CGPoint(x: 240, y: y - 100))
            g.addQuadCurve(to: CGPoint(x: 968, y: y - 50), control: CGPoint(x: 760, y: y + 90))
            g.addLine(to: CGPoint(x: 968, y: 680))
            g.addLine(to: CGPoint(x: 0, y: 680))
            g.fillPath()
        }
        Self.drawQuote(script, quoteFrame, g)
        drawChat(g)
        if let selection {
            g.setFillColor(Ink(0x6E6E6E).color.withAlphaComponent(0.25).cgColor)
            g.fill(selection)
            g.setStrokeColor(.white)
            g.setLineWidth(1.5)
            g.stroke(selection)
        }
        if let pin { drawPin(pin, g) }
        if let editor { drawEditor(editor, g) }
        drawPointer(g)
    }

    private func drawPin(_ frame: CGRect, _ g: CGContext) {
        g.withState {
            g.setAlpha(pinAlpha)
            g.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { g.endTransparencyLayer() }
            // The same shape and curve as PinLift: up by 45%, then back down.
            let height = lift.map { $0 < 0.45 ? $0 / 0.45 : (1 - $0) / 0.55 } ?? 0
            let grown = frame.insetBy(dx: -3 * height, dy: -3 * height * frame.height / frame.width)
            for (alpha, blur, drop) in [(0.3, 12.0, -4.0), (0.5 * height, 32, -6)] {
                g.withState {
                    g.setShadow(offset: CGSize(width: 0, height: drop), blur: blur, color: CGColor(gray: 0, alpha: alpha))
                    g.setFillColor(.white)
                    g.fill(grown)
                }
            }
            g.interpolationQuality = .high
            g.paint(shot, in: grown)
            g.setStrokeColor(CGColor(gray: 0, alpha: 0.18))
            g.setLineWidth(0.5)
            g.stroke(grown)
        }
        guard showsControls else { return }
        g.withState {
            g.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: CGColor(gray: 0, alpha: 0.3))
            g.beginTransparencyLayer(auxiliaryInfo: nil)
            g.paint(controls, in: controlsFrame)
            g.endTransparencyLayer()
        }
    }

    private func drawEditor(_ image: CGImage, _ g: CGContext) {
        g.withState {
            g.setAlpha(editorAlpha)
            g.beginTransparencyLayer(auxiliaryInfo: nil)
            Self.drawWindow(editorFrame, title: "", g)
            g.addPath(CGPath(roundedRect: editorFrame, cornerWidth: 12, cornerHeight: 12, transform: nil))
            g.clip()
            g.interpolationQuality = .high
            g.paint(image, in: CGRect(x: editorFrame.minX, y: editorFrame.minY + titleBar, width: editorFrame.width,
                                      height: editorFrame.height - titleBar))
            g.endTransparencyLayer()
        }
    }

    private func drawPointer(_ g: CGContext) {
        if carriesFile {
            NSWorkspace.shared.icon(for: .png).draw(in: CGRect(origin: cursor, size: .zero).outset(32), from: .zero,
                operation: .sourceOver, fraction: 0.9, respectFlipped: true, hints: nil)
        }
        let shape: NSCursor = switch pointer {
        case .arrow: .arrow
        case .crosshair: .crosshair
        case .openHand: .openHand
        case .closedHand: .closedHand
        }
        let scale: CGFloat = 1.3, image = shape.image
        image.draw(in: CGRect(x: cursor.x - shape.hotSpot.x * scale, y: cursor.y - shape.hotSpot.y * scale,
                              width: image.size.width * scale, height: image.size.height * scale),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: File

    func write(to url: URL) throws {
        let gif = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil))
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            CGImageDestinationAddImage(gif, frame.image,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frame.seconds]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(gif))
        let result = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(result) == frames.count)
    }
}
