import AppKit
import Testing
@testable import Sketto

func sampleSheet() throws -> Sheet {
    let image = try Drawing.bitmap(CGSize(width: 120, height: 72)) { g in
        g.setFillColor(NSColor.white.cgColor)
        g.fill(CGRect(x: 0, y: 0, width: 120, height: 72))
        g.setFillColor(NSColor.red.cgColor)
        g.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        g.setFillColor(NSColor.blue.cgColor)
        g.fill(CGRect(x: 80, y: 48, width: 40, height: 24))
    }
    return Sheet(paper: Paper(image))
}

func colorAt(_ image: CGImage, _ x: Int, _ y: Int) throws -> Ink {
    let cropped = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    let pixel = try Drawing.bitmap(CGSize(width: 1, height: 1)) { $0.paint(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
    let data = try #require(pixel.dataProvider?.data)
    let bytes = try #require(CFDataGetBytePtr(data))
    return Ink(UInt32(bytes[0]) << 16 | UInt32(bytes[1]) << 8 | UInt32(bytes[2]))
}

@Test func topLeftAndRotation() throws {
    var page = try sampleSheet()
    let arrow = Mark(.arrow, Paint(), at: CGPoint(x: 20, y: 8), to: CGPoint(x: 60, y: 25))
    page.marks = [arrow]
    #expect(try colorAt(page.paper.raster(), 1, 1) == Ink(0xff0000))
    try page.rotate(clockwise: true)
    #expect(page.size == CGSize(width: 72, height: 120))
    #expect(page.marks[0].start == CGPoint(x: 64, y: 20))
    #expect(try colorAt(page.paper.raster(), 68, 10) == Ink(0xff0000))
    try page.rotate(clockwise: false)
    #expect(page.marks.first == arrow)
    try page.flip(vertical: false)
    #expect(try colorAt(page.paper.raster(), 110, 10) == Ink(0xff0000))
    #expect(page.marks[0].start == CGPoint(x: 100, y: 8))
    try page.flip(vertical: true)
    #expect(try colorAt(page.paper.raster(), 110, 60) == Ink(0xff0000))
}

@Test func cropExpandResize() throws {
    var sheet = try sampleSheet()
    sheet.marks = [Mark(.rectangle, Paint(), at: CGPoint(x: 30, y: 20), to: CGPoint(x: 70, y: 50))]
    try sheet.crop(CGRect(x: 10, y: 5, width: 80, height: 40))
    #expect(sheet.size == CGSize(width: 80, height: 40))
    #expect(sheet.marks.first?.start == CGPoint(x: 20, y: 15))
    #expect(try colorAt(sheet.paper.raster(), 20, 10) == Ink(0xff0000))
    try sheet.resize(to: CGSize(width: 160, height: 80))
    #expect(sheet.marks.first?.end == CGPoint(x: 120, y: 90))
    #expect(sheet.marks.first?.style.width == 14)
    try sheet.expand(CGRect(x: -20, y: -20, width: 180, height: 100))
    #expect(sheet.marks.first?.start == CGPoint(x: 60, y: 50))
    #expect(try colorAt(sheet.paper.raster(), 0, 0) == Ink(0xffffff))
    #expect(try colorAt(sheet.paper.raster(), 25, 25) == Ink(0xff0000))
    #expect(throws: SkettoError.self) { try sheet.resize(to: CGSize(width: 100_000, height: 5000)) }
}

@Test func roundedCornersFollowTheShortSideInsteadOfStrokeWidth() {
    var box = Mark(.rounded, Paint(), at: .zero, to: CGPoint(x: 200, y: 70))
    for width in [1, 2, 4, 7, 12] {
        box.style.width = CGFloat(width)
        #expect(box.effectiveCornerRadius == 18)
    }
    box.style.width = 4
    #expect(box.hit(CGPoint(x: 5, y: 5), tolerance: 0))
    #expect(!box.hit(CGPoint(x: 2, y: 2), tolerance: 0))
    box.end = CGPoint(x: 200, y: 35)
    #expect(box.effectiveCornerRadius == 14)
    box.end = CGPoint(x: -20, y: -90)
    #expect(box.effectiveCornerRadius == 8)
}

@Test func olderRoundedRectanglesKeepTheirOriginalGeometry() throws {
    var box = Mark(.rounded, Paint(), at: .zero, to: CGPoint(x: 120, y: 70))
    box.style.width = 2
    let data = try JSONEncoder().encode(box)
    var original = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    original.removeValue(forKey: "cornerRadius")
    let legacy = try JSONDecoder().decode(Mark.self, from: JSONSerialization.data(withJSONObject: original))
    #expect(legacy.effectiveCornerRadius == 8)
    #expect(legacy.hit(CGPoint(x: 2, y: 2), tolerance: 0))
    #expect(try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(legacy)) == legacy)
}

@Test func pickingAndRotatedHandles() {
    var shape = Mark(.rectangle, Paint(), at: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 80))
    #expect(shape.hit(CGPoint(x: 10, y: 40), tolerance: 1))
    #expect(!shape.hit(shape.bounds.center, tolerance: 1))
    shape.style.fill = true
    #expect(shape.hit(shape.bounds.center, tolerance: 1))
    shape.rotation = .pi / 3
    let opposite = shape.handles(at: 0.5)[2]
    shape.adjust(handle: 0, to: .zero, constrained: false)
    #expect((shape.handles(at: 0.5)[2] - opposite).length < 0.001)
    let snapped = CGPoint(x: 22, y: 3).snapped(from: .zero, square: false)
    #expect(snapped.y == 0)
}

@Test func undoKeepsSavedRevisionAndPage() throws {
    var stack = try Timeline(Document(pages: [sampleSheet(), sampleSheet()], current: 1))
    var before = stack.document
    stack.document.deletePage()
    stack.commit(before, name: "Delete")
    #expect(stack.dirty)
    stack.markSaved()
    stack.undo()
    #expect(stack.document.current == 1)
    #expect(stack.document.pages.count == 2)
    #expect(stack.dirty)
    stack.redo()
    #expect(!stack.dirty)
    stack.undo()
    before = stack.document
    stack.document.page.marks.append(Mark(.stamp, Paint(), at: .zero))
    stack.commit(before, name: "Stamp")
    #expect(stack.redoName == nil)
    #expect(stack.dirty)
}

@Test(arguments: ToolSizes.stamp.pixels.indices)
func rejectedStampCentersBothDiagonals(index: Int) throws {
    var page = try Sheet.blank(size: CGSize(width: 144, height: 144))
    var paint = Paint()
    paint.stamp = .rejected
    paint.width = ToolSizes.stamp.width(at: index)
    let stamp = Mark(.stamp, paint, at: page.size.rect.center)
    page.marks = [stamp]
    let image = try page.rendered()
    let white = Ink(0xFFFFFF)
    let arm = Int(stamp.stampRadius * 0.35)
    for x in [71 - arm, 72 + arm] {
        for y in [71 - arm, 72 + arm] {
            #expect(try colorAt(image, x, y) == white)
        }
        #expect(try colorAt(image, x, 72) == Stamp.rejected.color)
        #expect(try colorAt(image, 72, x) == Stamp.rejected.color)
    }
    #expect(try colorAt(image, 72, 72) == white)
}

@Test func stampJoinsAreSolid() throws {
    var page = try Sheet.blank(size: CGSize(width: 240, height: 144))
    var stamp = Mark(.stamp, Paint(), at: CGPoint(x: 88, y: 72), to: CGPoint(x: 88, y: 4))
    stamp.text = "Review"
    page.marks = [stamp]
    let image = try page.rendered()
    let green = Stamp.approved.color
    #expect(try colorAt(image, 88, 29) == green)
    #expect(try colorAt(image, 88, 53) == green)
    #expect(try colorAt(image, 108, 72) == green)
    #expect(try colorAt(image, 92, 92) == green)
}

@Test func mosaicIsFlattened() throws {
    var sheet = try sampleSheet()
    var paint = Paint()
    paint.width = 20
    let bounds = CGRect(x: 20, y: 0, width: 40, height: 24)
    sheet.marks = [Mark(.mosaic, paint, at: bounds.origin, to: bounds.corners[2])]
    let data = try Files.export(Document(sheet), format: .png)
    let flattened = try Files.image(data)
    #expect(try colorAt(flattened, 22, 12) == colorAt(flattened, 58, 12))
    #expect(try colorAt(flattened, 22, 12) != Ink(0xff0000))
    #expect(try colorAt(flattened, 18, 12) == Ink(0xff0000))
    #expect(try colorAt(flattened, 61, 12) == Ink(0xffffff))
    #expect(try colorAt(flattened, 100, 60) == Ink(0x0000ff))
}

@Test func blackCoverIsOpaqueAndRoundsOutwardOnExport() throws {
    var sheet = try Sheet.blank(size: CGSize(width: 160, height: 90), clear: true)
    var hidden = Mark(.text, Paint(), at: CGPoint(x: 25, y: 20))
    hidden.text = "123"
    var cover = Mark(.redact, Paint(), at: CGPoint(x: 15.8, y: 9.9), to: CGPoint(x: 130.1, y: 74.1))
    cover.style.ink = Ink(0xffffff)
    sheet.marks = [hidden, cover]
    let png = try Files.export(Document(sheet), format: .png)
    let overWhite = try Drawing.render(Files.image(png), [], white: true)
    #expect(try colorAt(overWhite, 14, 10) == Ink(0xffffff))
    #expect(try colorAt(overWhite, 15, 9) == Ink(0))
    #expect(try colorAt(overWhite, 35, 40) == Ink(0))
    #expect(try colorAt(overWhite, 130, 74) == Ink(0))
    #expect(try colorAt(overWhite, 131, 74) == Ink(0xffffff))
    let pdf = try Document(pdf: Files.export(Document(sheet), format: .pdf))
    #expect(try colorAt(pdf.page.paper.raster(), 70, 80) == Ink(0))
    #expect(try colorAt(pdf.page.paper.raster(), 10, 10) == Ink(0xffffff))
    #expect(cover.hit(CGPoint(x: 70, y: 40), tolerance: 1))
    #expect(cover.handles(at: 0.5).count == 8)
}

@Test func nativeRoundTripAndInvalidInput() throws {
    var sheet = try sampleSheet()
    sheet.marks = Tool.allCases.filter { ![.select, .crop].contains($0) }.map {
        Mark($0, Paint(), at: CGPoint(x: 3, y: 4), to: CGPoint(x: 50, y: 22))
    }
    sheet.marks[1].text = "Hello\nSketto 👋"
    let document = try Document(pages: [sampleSheet(), sheet], current: 1)
    let dir = URL(fileURLWithPath: ".claude/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("Sample ✓.skt")
    try Files.export(document, format: .skt).write(to: url)
    let restored = try Files.open(url)
    #expect(restored.page.marks == sheet.marks)
    #expect(restored.current == 1)
    #expect(try colorAt(restored.page.paper.raster(), 100, 60) == Ink(0x0000ff))
    try Data([1, 2, 3]).write(to: url)
    #expect(throws: (any Error).self) { _ = try Files.open(url) }
    #expect(Files.filename("../../hi:x", format: .png).contains("/") == false)
}

@Test func pdfAndImageFormats() throws {
    var page = try sampleSheet()
    page.marks = [Mark(.arrow, Paint(), at: CGPoint(x: 10, y: 33), to: CGPoint(x: 110, y: 33))]
    let original = try Document(pages: [page, sampleSheet()])
    for format in Format.forSharing where !format.isPDF {
        let encoded = try Files.export(original, format: format)
        let image = try Files.image(encoded)
        #expect(image.pixelSize == page.size, "Failed to roundtrip \(format)")
    }
    let data = try Files.export(original, format: .pdf)
    let pdf = try Document(pdf: data)
    #expect(pdf.pages.count == 2)
    #expect(pdf.pages[0].paper.printSize == page.size)
    let bitmap = try pdf.page.paper.raster()
    let upper = try colorAt(bitmap, 12, 12)
    let lower = try colorAt(bitmap, 219, 122)
    #expect(bitmap.pixelSize == CGSize(width: 240, height: 144))
    #expect(upper == Ink(0xff0000))
    #expect(lower == Ink(0x0000ff))
    let summary = try Document(pdf: Files.export(original, format: .summary))
    #expect(summary.pages.count == 3)
    let filtered = try Document(pdf: Files.export(original, format: .pdf, annotatedOnly: true))
    #expect(filtered.pages.count == 1)
}
