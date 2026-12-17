import AppKit
import ImageIO
import UniformTypeIdentifiers

enum Format: String, CaseIterable {
    case png, jpg, tiff, gif, bmp, heic, pdf, summary, skt
    var title: String {
        switch self {
        case .summary: return String(localized: "PDF with Summary", bundle: .sketto)
        case .skt: return String(localized: "Sketto Document (Editable)", bundle: .sketto)
        default: return rawValue.uppercased()
        }
    }
    var fileExtension: String { self == .summary ? "pdf" : rawValue }
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        case .heic: return .heic
        case .pdf, .summary: return .pdf
        case .skt: return UTType(exportedAs: "io.github.hiroki23.Sketto.document", conformingTo: .data)
        }
    }
    var isPDF: Bool { self == .pdf || self == .summary }
    var hasQuality: Bool { self == .jpg || self == .heic }
    static var forSharing: [Format] {
        let types = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return allCases.filter { $0.isPDF || ($0 != .skt && types.contains($0.type.identifier)) }
    }
}

enum Files {
    static func open(_ url: URL) throws -> Document {
        guard url.isFileURL else { throw SkettoError.unreadable }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if url.pathExtension.lowercased() == "skt" { return try Archive.decode(data) }
        if data.starts(with: "%PDF".utf8) || url.pathExtension.lowercased() == "pdf" { return try Document(pdf: data) }
        return Document(Sheet(paper: Paper(try image(data))))
    }

    static func image(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { throw SkettoError.unreadable }
        guard CGSize(width: w, height: h).isUsable else { throw SkettoError.imageSize }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
        else { throw SkettoError.unreadable }
        return image
    }

    static func encode(_ image: CGImage, as format: Format = .png, quality: Double = 0.92) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil)
        else { throw SkettoError.encoding }
        var properties = [CFString: Any]()
        if format.hasQuality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(writer, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(writer), data.length > 0 else { throw SkettoError.encoding }
        return data as Data
    }

    static func export(_ document: Document, format: Format, quality: Double = 0.92,
                       annotatedOnly: Bool = false) throws -> Data {
        switch format {
        case .skt: return try Archive.encode(document)
        case .pdf, .summary:
            let pages = document.pages.enumerated().filter { !annotatedOnly || !$0.element.marks.isEmpty }
            guard !pages.isEmpty else { throw SkettoError.message(String(localized: "There are no annotated pages to export.", bundle: .sketto)) }
            return try PDFWriter.data(for: pages, summary: format == .summary)
        default:
            let opaque = format == .jpg || format == .bmp || format == .heic
            return try encode(document.page.rendered(white: opaque), as: format, quality: quality)
        }
    }

    static func filename(_ title: String, format: Format) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\u{0}").union(.newlines))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        var length = 0
        let prefix = cleaned.prefix { c in
            length += c.utf8.count
            return length < 180
        }
        return (prefix.isEmpty ? "Sketto" : String(prefix)) + "." + format.fileExtension
    }

    static func snapshotName(_ prefix: String = String(localized: "Screenshot", bundle: .sketto)) -> String {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return prefix + " " + d.string(from: Date())
    }
}

private struct Archive: Codable {
    struct Page: Codable {
        var png: Data?
        var pdfPage: Int?
        var printSize: CGSize
        var marks: [Mark]
    }
    var version = 1
    var pdf: Data?
    var pages: [Page] = []
    var current: Int

    static func encode(_ doc: Document) throws -> Data {
        var archive = Archive(current: doc.current)
        for sheet in doc.pages {
            if let source = sheet.paper.pdf {
                archive.pdf = source.data
                archive.pages.append(Page(pdfPage: sheet.paper.pageNumber, printSize: sheet.paper.printSize, marks: sheet.marks))
            } else {
                let png = try Files.encode(sheet.paper.raster())
                archive.pages.append(Page(png: png, printSize: sheet.paper.printSize, marks: sheet.marks))
            }
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(archive)
    }

    static func decode(_ data: Data) throws -> Document {
        let archive = try PropertyListDecoder().decode(Self.self, from: data)
        guard archive.version == 1, (1...10_000).contains(archive.pages.count),
              archive.pages.indices.contains(archive.current) else { throw SkettoError.invalidDocument }
        let source = try archive.pdf.map { try PDFSource(data: $0) }
        var pages = [Sheet]()
        for p in archive.pages {
            guard p.marks.count <= 50_000, p.marks.allSatisfy(\.valid),
                  Set(p.marks.map(\.id)).count == p.marks.count,
                  p.printSize.width.isFinite, p.printSize.height.isFinite,
                  p.printSize.width > 0, p.printSize.height > 0,
                  max(p.printSize.width, p.printSize.height) <= 100_000 else { throw SkettoError.invalidDocument }
            let paper: Paper
            if let data = p.png {
                paper = Paper(try Files.image(data), printSize: p.printSize)
            } else if let number = p.pdfPage, let source, (1...source.document.numberOfPages).contains(number) {
                paper = try Paper(pdf: source, page: number)
            } else { throw SkettoError.invalidDocument }
            pages.append(Sheet(paper: paper, marks: p.marks))
        }
        return try Document(pages: pages, current: archive.current)
    }
}

enum PDFWriter {
    typealias IndexedPage = (offset: Int, element: Sheet)

    static func data(for pages: [IndexedPage], summary: Bool) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output), let g = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { throw SkettoError.encoding }
        if summary { drawSummary(pages, in: g) }
        for (_, sheet) in pages {
            try autoreleasepool {
                let size = sheet.paper.printSize
                var rect = size.rect
                g.beginPage(mediaBox: &rect)
                defer { g.endPage() }
                if let source = sheet.paper.pdf, sheet.marks.isEmpty,
                   let page = source.document.page(at: sheet.paper.pageNumber) {
                    g.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                    g.drawPDFPage(page)
                } else {
                    // Rasterize marked pages as a single image so mosaic areas cannot be peeled off.
                    g.draw(try sheet.rendered(white: true), in: rect)
                }
            }
        }
        g.closePDF()
        guard output.length > 0 else { throw SkettoError.encoding }
        return output as Data
    }

    private static func drawSummary(_ pages: [IndexedPage], in g: CGContext) {
        let entries = pages.filter { !$0.element.marks.isEmpty }
        let total = entries.reduce(0) { $0 + $1.element.marks.count }
        let count = max(1, (entries.count + 13) / 14)
        for section in 0..<count {
            var media = CGRect(x: 0, y: 0, width: 612, height: 792)
            g.beginPage(mediaBox: &media)
            g.translateBy(x: 0, y: media.height)
            g.scaleBy(x: 1, y: -1)
            g.useAppKit {
                func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ bold: Bool = false) {
                    let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
                    (text as NSString).draw(in: CGRect(x: x, y: y, width: 560 - x, height: 34),
                                            withAttributes: [.font: font, .foregroundColor: NSColor.black])
                }
                label(String(localized: "Annotation Summary", bundle: .sketto), 44, 43, 23, true)
                label(String(localized: "Pages: \(entries.count)  ·  Annotations: \(total)", bundle: .sketto), 44, 86, 13)
                for (i, page) in entries.dropFirst(section * 14).prefix(14).enumerated() {
                    let y = 130 + CGFloat(i) * 43
                    let marks = page.element.marks
                    let groups = Dictionary(grouping: marks) { $0.tool == .stamp ? $0.style.stamp.title : $0.tool.title }
                    let line = groups.keys.sorted().map { "\($0) \(groups[$0]!.count)" }.joined(separator: "  ·  ")
                    g.setFillColor(Ink.palette[0].color.cgColor)
                    g.fill(CGRect(x: 44, y: y, width: 3, height: 19))
                    label(String(localized: "P. \(page.offset + 1)", bundle: .sketto), 57, y, 14, true)
                    label(line, 136, y, 11)
                }
                label("Sketto      \(section + 1) / \(count)", 44, 749, 10)
            }
            g.endPage()
        }
    }
}
