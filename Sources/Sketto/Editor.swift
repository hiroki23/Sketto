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
    private(set) var direction = Tool.arrow
    private(set) var shape = Tool.rectangle
    private(set) var sketch = Tool.pen
    private(set) var mask = Tool.mosaic
    private var previous = Tool.arrow
    private var paint: Paint {
        guard let data = defaults.data(forKey: "paint"),
              let value = try? JSONDecoder().decode(Paint.self, from: data) else { return Paint() }
        return value
    }
    var style: Paint { styleForNewMark(tool) }
    var sizeLevel: Int {
        guard let level = defaults.object(forKey: "sizeLevel") as? Int, (0..<5).contains(level) else { return 2 }
        return level
    }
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
    }

    func update() { onChange?() }

    func select(_ tool: Tool) {
        if self.tool != .crop { previous = self.tool }
        self.tool = tool
        if tool.hasEnds { direction = tool }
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
        if let sizes = tool.sizes { result.width = sizes.width(at: sizeLevel) }
        if tool == .text { result.outline = defaults.object(forKey: "textOutline") as? Bool ?? result.outline }
        return result
    }

    // Toolbar changes only affect future marks. Drawing automatically selects
    // the new mark, so selection alone cannot imply a request to restyle it.
    func setTextOutline(_ enabled: Bool) {
        defaults.set(enabled, forKey: "textOutline")
        update()
    }

    var canSetSize: Bool { tool.sizes != nil }

    func setSize(_ index: Int) {
        guard tool.sizes?.pixels.indices.contains(index) == true else { return }
        defaults.set(index, forKey: "sizeLevel")
        update()
    }

    func setStyle(_ body: (inout Paint) -> Void) {
        var paint = self.paint
        body(&paint)
        if let data = try? JSONEncoder().encode(paint) { defaults.set(data, forKey: "paint") }
        update()
    }

    func changeMark(_ id: UUID, name: String = String(localized: "Change Style", bundle: .sketto),
                    _ apply: (inout Mark) -> Void) {
        guard selection == [id], let index = marks.firstIndex(where: { $0.id == id }) else { return }
        var mark = marks[index]
        apply(&mark)
        if mark.isStep {
            if mark.stepNumber == nil { mark.stepNumber = nextStep }
        } else { mark.stepNumber = nil }
        guard mark.valid, mark != marks[index] else { return }
        let before = document
        marks[index] = mark
        finish(before, name)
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
