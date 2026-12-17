import AppKit

@MainActor
final class Editor {
    var timeline: Timeline
    var document: Document {
        get { timeline.document }
        set { timeline.document = newValue }
    }
    var page: Sheet {
        get { timeline.document.page }
        set { timeline.document.page = newValue }
    }
    var marks: [Mark] {
        get { page.marks }
        set { page.marks = newValue }
    }

    private(set) var tool = Tool.arrow
    private(set) var shape = Tool.rectangle
    private(set) var sketch = Tool.pen
    private(set) var mask = Tool.mosaic
    private var previous = Tool.arrow
    private var paint: Paint
    var style: Paint { selected.first?.style ?? styleForNewMark(tool) }
    var crop: CGRect?
    var selection: Set<UUID> = []
    var selected: [Mark] { marks.filter { selection.contains($0.id) } }
    var single: Mark? { selection.count == 1 ? selected.first : nil }
    var onChange: (() -> Void)?
    var onError: ((Error) -> Void)?
    private let defaults: UserDefaults

    init(_ document: Document, defaults: UserDefaults = .standard) {
        timeline = Timeline(document)
        self.defaults = defaults
        if let data = defaults.data(forKey: "paint"), let stored = try? JSONDecoder().decode(Paint.self, from: data) {
            paint = stored
        } else { paint = Paint() }
    }

    func update() { onChange?() }

    func select(_ tool: Tool) {
        if self.tool != .crop { previous = self.tool }
        self.tool = tool
        if tool.group == .rectangle { shape = tool }
        if tool.isSketch { sketch = tool }
        if tool.isMask { mask = tool }
        crop = tool == .crop ? page.size.rect : nil
        selection.removeAll()
        update()
    }

    var nextStep: Int { (marks.lazy.filter(\.isStep).compactMap(\.stepNumber).max() ?? 0) + 1 }

    func selectSteps() {
        select(.stamp)
        setStyle { $0.stamp = .step }
    }

    func styleForNewMark(_ tool: Tool) -> Paint {
        var result = paint
        if let sizes = tool.sizes {
            let px = defaults.integer(forKey: "size.\(tool.rawValue)")
            result.width = sizes.width(at: sizes.pixels.firstIndex(of: px) ?? sizes.defaultIndex)
        }
        if tool == .text { result.outline = defaults.object(forKey: "textOutline") as? Bool ?? paint.outline }
        return result
    }

    func displayStyle(for tool: Tool) -> Paint {
        if let mark = single, mark.tool == tool { return mark.style }
        return styleForNewMark(tool)
    }

    func setTextOutline(_ enabled: Bool) {
        defaults.set(enabled, forKey: "textOutline")
        let before = document
        for i in marks.indices where selection.contains(marks[i].id) && marks[i].tool == .text {
            marks[i].style.outline = enabled
        }
        finish(before, String(localized: "Change Style", bundle: .sketto))
    }

    var canSetSize: Bool {
        selection.isEmpty ? tool.sizes != nil : selected.contains { $0.tool.sizes != nil }
    }

    func setSize(_ index: Int, for target: Tool? = nil) {
        let before = document
        if selection.isEmpty || target != nil {
            let chosen = target ?? tool
            guard let scale = chosen.sizes, scale.pixels.indices.contains(index) else { return }
            defaults.set(scale.pixels[index], forKey: "size.\(chosen.rawValue)")
        }
        if !selection.isEmpty {
            var updated = marks
            for i in updated.indices where selection.contains(updated[i].id) {
                let chosen = updated[i].tool
                guard target == nil || target == chosen, let scale = chosen.sizes,
                      scale.pixels.indices.contains(index) else { continue }
                updated[i].style.width = scale.width(at: index)
                if target == nil { defaults.set(scale.pixels[index], forKey: "size.\(chosen.rawValue)") }
            }
            marks = updated
        }
        finish(before, String(localized: "Change Size", bundle: .sketto))
    }

    func setStyle(_ body: (inout Paint) -> Void) {
        body(&paint)
        if let data = try? JSONEncoder().encode(paint) { defaults.set(data, forKey: "paint") }
        let before = document
        if !selection.isEmpty {
            var number = nextStep
            var updated = marks
            for i in updated.indices where selection.contains(updated[i].id) {
                body(&updated[i].style)
                if updated[i].isStep {
                    if updated[i].stepNumber == nil {
                        updated[i].stepNumber = number
                        number += 1
                    }
                } else { updated[i].stepNumber = nil }
            }
            marks = updated
        }
        finish(before, String(localized: "Change Style", bundle: .sketto))
    }

    func finish(_ before: Document, _ name: String) {
        timeline.commit(before, name: name)
        selection.formIntersection(Set(marks.map(\.id)))
        update()
    }

    func edit(_ name: String, _ change: (inout Document) throws -> Void) {
        let before = document
        do {
            var target = before
            try change(&target)
            document = target
            finish(before, name)
        } catch { onError?(error) }
    }

    func restore(undo: Bool) {
        if undo { timeline.undo() } else { timeline.redo() }
        selection.removeAll()
        cancelCrop()
    }

    func cancelCrop() {
        if tool == .crop { tool = previous }
        crop = nil
        update()
    }

    func applyCrop() {
        guard let crop, crop.width >= 1, crop.height >= 1 else { return }
        cancelCrop()
        edit(String(localized: "Crop", bundle: .sketto)) { try $0.page.crop(crop) }
    }

    func jump(to index: Int) {
        guard document.pages.indices.contains(index) else { return }
        document.current = index
        selection.removeAll()
        cancelCrop()
    }

    func removeSelection() {
        guard !selection.isEmpty else { return }
        let ids = selection
        edit(String(localized: "Delete", bundle: .sketto)) { $0.page.marks.removeAll { ids.contains($0.id) } }
    }

    func nudge(_ delta: CGPoint) {
        let before = document
        for i in marks.indices where selection.contains(marks[i].id) { marks[i].move(by: delta) }
        finish(before, String(localized: "Move", bundle: .sketto))
    }

    func paste(_ input: [Mark]) {
        guard !input.isEmpty, input.allSatisfy(\.valid) else { return }
        let before = document
        let box = input.reduce(CGRect.null) { $0.union($1.outerBounds) }
        let delta = box.intersects(page.size.rect) ? CGPoint(x: 12, y: 12) : page.size.rect.center - box.center
        var number = nextStep
        let copies = input.map { mark -> Mark in
            var mark = mark
            mark.id = UUID()
            if mark.isStep {
                mark.stepNumber = number
                number += 1
            }
            mark.move(by: delta)
            return mark
        }
        marks += copies
        selection = Set(copies.map(\.id))
        finish(before, String(localized: "Paste", bundle: .sketto))
    }

    func arrange(front: Bool) {
        let before = document
        let others = marks.filter { !selection.contains($0.id) }
        marks = front ? others + selected : selected + others
        finish(before, front ? String(localized: "Bring to Front", bundle: .sketto) : String(localized: "Send to Back", bundle: .sketto))
    }

    func hit(_ pt: CGPoint, zoom: CGFloat) -> Mark? {
        marks.reversed().first { $0.hit(pt, tolerance: 4 / zoom) }
    }

    func start(_ point: CGPoint) -> Mark {
        var mark = Mark(tool, styleForNewMark(tool), at: point)
        if mark.isStep { mark.stepNumber = nextStep }
        return mark
    }
}

@MainActor
enum Clipboard {
    // Annotations can include covered text. Keep them in memory, never in the system pasteboard.
    private static var lastCopy: (name: NSPasteboard.Name, change: Int, marks: [Mark])?
    static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("public.heif"),
        .init("public.webp"), .init("com.compuserve.gif"), .init("com.microsoft.bmp")
    ]
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .pdf] + imageTypes +
        NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    static func copy(_ sheet: Sheet, selected: [Mark] = [], to board: NSPasteboard = .general) throws {
        let image = try sheet.rendered()
        let item = NSPasteboardItem()
        item.setData(try Files.encode(image), forType: .png)
        item.setData(try Files.encode(image, as: .tiff), forType: .tiff)
        lastCopy = nil
        board.clearContents()
        guard board.writeObjects([item]) else { throw SkettoError.message(String(localized: "Sketto couldn’t copy the image.", bundle: .sketto)) }
        if !selected.isEmpty { lastCopy = (board.name, board.changeCount, selected) }
    }

    static func marks(_ board: NSPasteboard = .general) -> [Mark]? {
        guard let saved = lastCopy, saved.name == board.name else { return nil }
        guard saved.change == board.changeCount else { lastCopy = nil; return nil }
        return saved.marks
    }

    static func urls(_ board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static func read(_ board: NSPasteboard = .general) throws -> Document {
        if let data = board.data(forType: .pdf) { return try Document(pdf: data) }
        for type in imageTypes {
            if let data = board.data(forType: type), let cg = try? Files.image(data) {
                return Document(Sheet(paper: Paper(cg)))
            }
        }
        if let url = urls(board).first { return try Files.open(url) }
        if let image = NSImage(pasteboard: board), let data = image.tiffRepresentation {
            return Document(Sheet(paper: Paper(try Files.image(data))))
        }
        throw SkettoError.message(String(localized: "Copy an image or PDF and try again.", bundle: .sketto))
    }
}
