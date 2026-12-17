import AppKit

final class PDFSource {
    let data: Data
    let document: CGPDFDocument
    init(data: Data) throws {
        guard let provider = CGDataProvider(data: data as CFData),
              let pdf = CGPDFDocument(provider) else { throw SkettoError.unreadable }
        if !pdf.isUnlocked { throw SkettoError.message(String(localized: "Sketto can’t open password-protected PDFs.", bundle: .sketto)) }
        guard (1...10_000).contains(pdf.numberOfPages) else { throw SkettoError.unreadable }
        self.data = data
        document = pdf
    }
}

// Undo shares immutable backgrounds. PDF rasters are cached only while memory permits.
final class Paper {
    let size: CGSize
    let image: CGImage?
    let pdf: PDFSource?
    let pageNumber: Int
    let printSize: CGSize
    private let cacheKey = NSUUID()
    private static let cache: NSCache<NSUUID, CGImage> = {
        let c = NSCache<NSUUID, CGImage>()
        c.totalCostLimit = 128 * 1024 * 1024
        return c
    }()

    init(_ image: CGImage, printSize: CGSize? = nil) {
        size = image.pixelSize
        self.image = image
        pdf = nil
        pageNumber = 0
        self.printSize = printSize ?? size
    }

    init(pdf: PDFSource, page number: Int) throws {
        guard let page = pdf.document.page(at: number) else { throw SkettoError.unreadable }
        let box = page.getBoxRect(.cropBox).standardized
        let rotated = abs(page.rotationAngle) % 180 == 90
        let points = rotated ? CGSize(width: box.height, height: box.width) : box.size
        guard points.isUsable else { throw SkettoError.imageSize }
        let scale = min(2, 6000 / max(points.width, points.height))
        let pixels = CGSize(width: ceil(points.width * scale), height: ceil(points.height * scale))
        guard pixels.isUsable else { throw SkettoError.imageSize }
        size = pixels
        printSize = points
        image = nil
        self.pdf = pdf
        pageNumber = number
    }

    func raster() throws -> CGImage {
        if let image { return image }
        if let cached = Self.cache.object(forKey: cacheKey) { return cached }
        guard let page = pdf?.document.page(at: pageNumber) else { throw SkettoError.unreadable }
        let output = try Drawing.bitmap(size) { g in
            g.setFillColor(NSColor.white.cgColor)
            g.fill(size.rect)
            g.translateBy(x: 0, y: size.height)
            g.scaleBy(x: size.width / printSize.width, y: -size.height / printSize.height)
            g.concatenate(page.getDrawingTransform(.cropBox, rect: printSize.rect, rotate: 0, preserveAspectRatio: true))
            g.drawPDFPage(page)
        }
        Self.cache.setObject(output, forKey: cacheKey, cost: output.bytesPerRow * output.height)
        return output
    }
}

struct Sheet: Equatable {
    var paper: Paper
    var marks: [Mark] = []
    var size: CGSize { paper.size }

    static func == (lhs: Sheet, rhs: Sheet) -> Bool {
        lhs.paper === rhs.paper && lhs.marks == rhs.marks
    }
    static func blank(size: CGSize = CGSize(width: 1000, height: 680), clear: Bool = false) throws -> Sheet {
        Sheet(paper: Paper(try Drawing.bitmap(size) { ctx in
            if !clear {
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(size.rect)
            }
        }))
    }
    func rendered(white: Bool = false) throws -> CGImage {
        try Drawing.render(paper.raster(), marks, white: white)
    }

    mutating func crop(_ input: CGRect) throws {
        let rect = input.standardized.integral.intersection(size.rect)
        guard rect.size.isUsable else { throw SkettoError.imageSize }
        guard rect != size.rect else { return }
        guard let cropped = try paper.raster().cropping(to: rect) else { throw SkettoError.unreadable }
        let ratio = paper.printSize.width / size.width
        paper = Paper(cropped, printSize: CGSize(width: rect.width * ratio, height: rect.height * ratio))
        marks.removeAll { !$0.outerBounds.intersects(rect) }
        for i in marks.indices { marks[i].move(by: .zero - rect.origin) }
    }

    mutating func expand(_ area: CGRect, clear: Bool = false) throws {
        let rect = size.rect.union(area).integral
        guard rect != size.rect else { return }
        let offset = CGPoint.zero - rect.origin
        let original = try paper.raster()
        let newBase = try Drawing.bitmap(rect.size) { g in
            if !clear {
                g.setFillColor(NSColor.white.cgColor)
                g.fill(rect.size.rect)
            }
            g.paint(original, in: CGRect(origin: offset, size: original.pixelSize))
        }
        paper = Paper(newBase)
        for i in marks.indices { marks[i].move(by: offset) }
    }

    mutating func resize(to next: CGSize) throws {
        let newSize = CGSize(width: next.width.rounded(), height: next.height.rounded())
        guard newSize.isUsable else { throw SkettoError.imageSize }
        guard newSize != size else { return }
        let sx = newSize.width / size.width, sy = newSize.height / size.height
        let transform = CGAffineTransform(scaleX: sx, y: sy)
        let source = try paper.raster()
        let scaled = try Drawing.bitmap(newSize) { $0.paint(source, in: newSize.rect) }
        paper = Paper(scaled)
        for i in marks.indices { marks[i].transform(transform, scale: sqrt(sx * sy)) }
    }

    mutating func rotate(clockwise: Bool) throws {
        let old = size
        let destination = CGSize(width: old.height, height: old.width)
        let printSize = CGSize(width: paper.printSize.height, height: paper.printSize.width)
        let t = clockwise
            ? CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: old.height, ty: 0)
            : CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: old.width)
        let source = try paper.raster()
        let rotated = try Drawing.bitmap(destination) { g in
            g.concatenate(t)
            g.paint(source, in: old.rect)
        }
        paper = Paper(rotated, printSize: printSize)
        for i in marks.indices { marks[i].transform(t, turn: clockwise ? .pi / 2 : -.pi / 2) }
    }

    mutating func flip(vertical: Bool) throws {
        let t = vertical
            ? CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
            : CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0)
        let source = try paper.raster()
        let flipped = try Drawing.bitmap(size) { g in
            g.concatenate(t)
            g.paint(source, in: source.pixelSize.rect)
        }
        paper = Paper(flipped, printSize: paper.printSize)
        for i in marks.indices { marks[i].transform(t, mirror: true) }
    }
}

struct Document: Equatable {
    var pages: [Sheet]
    var current = 0
    var page: Sheet {
        get { pages[current] }
        set { pages[current] = newValue }
    }

    init(_ sheet: Sheet) { pages = [sheet] }
    init(pages: [Sheet], current: Int = 0) throws {
        guard pages.indices.contains(current) else { throw SkettoError.invalidDocument }
        self.pages = pages
        self.current = current
    }
    init(pdf data: Data) throws {
        let source = try PDFSource(data: data)
        pages = try (1...source.document.numberOfPages).map { Sheet(paper: try Paper(pdf: source, page: $0)) }
    }
    mutating func deletePage() {
        guard pages.count > 1 else { return }
        pages.remove(at: current)
        current = min(current, pages.count - 1)
    }
}

struct Timeline {
    private struct Entry {
        let document: Document
        let revision: UUID
        let name: String
    }
    private var past: [Entry] = []
    private var future: [Entry] = []
    private(set) var revision = UUID()
    private var saved: UUID?
    var document: Document
    var dirty: Bool { saved != revision }
    var undoName: String? { past.last?.name }
    var redoName: String? { future.last?.name }

    init(_ document: Document) {
        self.document = document
        saved = revision
    }
    mutating func markSaved() { saved = revision }
    mutating func commit(_ before: Document, name: String) {
        guard before != document else { return }
        past.append(Entry(document: before, revision: revision, name: name))
        if past.count > 100 { past.removeFirst() }
        // A run of large crop/resize operations should not pin a hundred independent rasters.
        var seen = Set<ObjectIdentifier>()
        var cost = 0
        for i in past.indices.reversed() {
            for page in past[i].document.pages where seen.insert(ObjectIdentifier(page.paper)).inserted {
                if let img = page.paper.image { cost += img.bytesPerRow * img.height }
            }
            if cost > 384 * 1024 * 1024 && i < past.count - 1 {
                past.removeFirst(i + 1)
                break
            }
        }
        future.removeAll()
        revision = UUID()
    }
    mutating func undo() {
        guard let entry = past.popLast() else { return }
        future.append(Entry(document: document, revision: revision, name: entry.name))
        document = entry.document
        revision = entry.revision
    }
    mutating func redo() {
        guard let entry = future.popLast() else { return }
        past.append(Entry(document: document, revision: revision, name: entry.name))
        document = entry.document
        revision = entry.revision
    }
}
