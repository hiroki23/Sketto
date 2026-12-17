import AppKit
import Testing
@testable import Sketto

@Test func promisedFileHasPrivateLifetime() throws {
    let temp = URL(fileURLWithPath: ".claude/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let data = try Files.export(Document(sampleSheet()), format: .png)
    let external = temp.appendingPathComponent("outside.png")
    try data.write(to: external)
    let folderURL: URL
    let document: Document
    do {
        let folder = try DropFolder(parent: temp)
        folderURL = folder.url
        let regular = folder.url.appendingPathComponent("Sample 📷.png")
        try data.write(to: regular)
        let link = folder.url.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)
        #expect(throws: SkettoError.self) { _ = try folder.read(link) }
        #expect(throws: SkettoError.self) { _ = try folder.read(external) }
        document = try folder.read(regular)
    }
    #expect(!FileManager.default.fileExists(atPath: folderURL.path))
    #expect(FileManager.default.fileExists(atPath: external.path))
    #expect(try colorAt(document.page.paper.raster(), 90, 54) == Ink(0x0000ff))
}

@Test @MainActor func imageServiceAndClipboardReadCommonTypes() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let page = try sampleSheet()
    for format in Format.forSharing where !format.isPDF {
        let pasteType = NSPasteboard.PasteboardType(format.type.identifier)
        #expect(Clipboard.types.contains(pasteType))
        let data = try Files.export(Document(page), format: format)
        board.clearContents()
        board.setData(data, forType: pasteType)
        let count = board.changeCount
        let received = try Clipboard.read(board)
        #expect(received.page.size == page.size)
        #expect(board.changeCount == count)
    }

    let data = try Files.export(Document(pages: [page, page]), format: .pdf)
    board.clearContents()
    board.setData(data, forType: .pdf)
    #expect(try Clipboard.read(board).pages.count == 2)
    let provider = AppDelegate()
    #expect(provider.responds(to: NSSelectorFromString("editImage:userData:error:")))
    board.clearContents()
    board.setString("Plain text", forType: .string)
    var failure: NSString?
    provider.editImage(board, userData: nil, error: &failure)
    #expect(failure != nil)
    #expect(board.string(forType: .string) == "Plain text")
}
