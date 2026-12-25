import AppKit
import Testing
@testable import Sketto

private final class Scratch {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkettoCLI-" + UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }
    func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
    func image(_ name: String = "in.png", _ size: CGSize = CGSize(width: 400, height: 300)) throws -> String {
        try Files.encode(Sheet.blank(size: size).rendered()).write(to: URL(fileURLWithPath: path(name)))
        return path(name)
    }
    func marks(_ json: String) throws -> String {
        try Data(json.utf8).write(to: URL(fileURLWithPath: path("marks.json")))
        return path("marks.json")
    }
}

private func run(_ arguments: String..., input: String = "") -> (status: Int32, out: String, err: String) {
    var out = "", err = ""
    let status = CommandLineTool.run(arguments, input: { Data(input.utf8) }, output: { out += $0 }, warn: { err += $0 })
    return (status, out, err)
}

private let every = """
{"version": 1, "marks": [
 {"type": "arrow", "from": [10, 10], "to": [90, 60], "color": "#315BEC", "size": "large", "doubleHeaded": true},
 {"type": "line", "from": [10, 80], "to": [90, 80], "outline": false},
 {"type": "rectangle", "rect": [100, 10, 60, 40], "fill": true, "rotation": 15},
 {"type": "rounded-rectangle", "rect": [170, 10, 60, 40]},
 {"type": "ellipse", "rect": [240, 10, 60, 40], "size": 5},
 {"type": "text", "at": [10, 100], "text": "日本語 label", "size": 24},
 {"type": "pen", "points": [[10, 150], [40, 160], [80, 150]]},
 {"type": "highlighter", "points": [[10, 180], [80, 180]]},
 {"type": "stamp", "at": [150, 100], "stamp": "attention"},
 {"type": "step", "at": [200, 100], "text": "First"},
 {"type": "step", "at": [200, 150], "number": 7, "pointTo": [260, 190]},
 {"type": "step", "at": [200, 200]},
 {"type": "pixelate", "rect": [300, 100, 40, 40]},
 {"type": "blackout", "rect": [300, 200, 50, 30]}
]}
"""

@Test func renderDrawsAnnotationsAndInspectRoundTripsThem() throws {
    let s = try Scratch(), source = try s.image(), marks = try s.marks(every)
    #expect(run("render", source, "--marks", marks, "-o", s.path("out.png")).status == 0)
    let image = try Files.image(Data(contentsOf: URL(fileURLWithPath: s.path("out.png"))))
    #expect(image.pixelSize == CGSize(width: 400, height: 300))
    let pixel = NSBitmapImageRep(cgImage: image).colorAt(x: 325, y: 215)?.usingColorSpace(.sRGB)
    #expect((pixel?.redComponent ?? 1) < 0.01)

    let refused = run("render", source, "--marks", marks, "-o", s.path("out.skt"))
    #expect(refused.status == 2 && refused.err.contains("--allow-recoverable"))
    #expect(!FileManager.default.fileExists(atPath: s.path("out.skt")))
    #expect(run("render", source, "--marks", marks, "-o", s.path("out.skt"), "--allow-recoverable").status == 0)
    let document = try Files.open(URL(fileURLWithPath: s.path("out.skt")))
    #expect(document.page.marks.filter(\.isStep).map(\.stepNumber) == [1, 7, 8])

    // Feeding inspect's marks back in reproduces the same picture.
    let report = run("inspect", s.path("out.skt"))
    #expect(report.status == 0)
    let object = try #require(JSONSerialization.jsonObject(with: Data(report.out.utf8)) as? [String: Any])
    let page = try #require((object["pages"] as? [[String: Any]])?.first)
    #expect(page["width"] as? Int == 400)
    let copy = try JSONSerialization.data(withJSONObject: ["version": 1, "marks": try #require(page["marks"])])
    #expect(run("render", source, "--marks", "-", "-o", s.path("again.png"), input: String(decoding: copy, as: UTF8.self)).status == 0)
    #expect(try Data(contentsOf: URL(fileURLWithPath: s.path("again.png"))) == Data(contentsOf: URL(fileURLWithPath: s.path("out.png"))))
}

@Test func renderNeverReplacesFilesUnlessAsked() throws {
    let s = try Scratch(), source = try s.image()
    let before = try Data(contentsOf: URL(fileURLWithPath: source))
    let refused = run("render", source, "-o", source)
    #expect(refused.status == 2 && refused.err.contains("--force"))
    #expect(try Data(contentsOf: URL(fileURLWithPath: source)) == before)
    #expect(run("render", source, "-o", source, "--force").status == 0)
}

@Test func invalidMarksNameTheFieldAndWriteNothing() throws {
    let s = try Scratch(), source = try s.image()
    let cases = [
        (#"{"version": 2, "marks": []}"#, "version"),
        (#"{"version": 1, "marks": [{"type": "circle"}]}"#, "marks[0].type"),
        (#"{"version": 1, "marks": [{"type": "arrow", "from": [1, 2]}]}"#, "marks[0].to"),
        (#"{"version": 1, "marks": [{"type": "arrow", "from": [1, 2], "to": [3, 4], "colour": "red"}]}"#, "marks[0].colour"),
        (#"{"version": 1, "marks": [{"type": "text", "at": [1, 2], "text": "a", "color": "red"}]}"#, "marks[0].color"),
        (#"{"version": 1, "marks": [{"type": "ellipse", "rect": [1, 2, 0, 4]}]}"#, "marks[0].rect"),
        (#"{"version": 1, "marks": [{"type": "line", "from": [1e9, 2], "to": [3, 4]}]}"#, "marks[0]"),
        (#"{"version": 1, "marks": [{"type": "blackout", "rect": [500, 100, 100, 30]}]}"#, "400 x 300"),
        (#"{"version": 1, "marks": [{"type": "pixelate", "rect": [350, 100, 51, 30]}]}"#, "marks[0].rect"),
        (#"{"version": 1, "marks": [{"type": "step", "at": [900, 900]}]}"#, "outside"),
        ("oops", "not valid JSON")]
    for (json, expected) in cases {
        let result = run("render", source, "--marks", "-", "-o", s.path("bad.png"), input: json)
        #expect(result.status == 2 && result.err.contains(expected), "\(json): \(result.err)")
    }
    #expect(!FileManager.default.fileExists(atPath: s.path("bad.png")))
    #expect(run("render", source, "-o", s.path("out.xyz")).status == 2)
    #expect(run("render", source, "-o", s.path("out.png"), "--page", "2").status == 2)
    #expect(run("inspect", s.path("missing.png")).status == 1)
    #expect(run("help").out.contains("sketto render"))
}

@Test func replacingMarksRestartsStepNumbers() throws {
    let s = try Scratch(), source = try s.image()
    let step = #"{"version": 1, "marks": [{"type": "step", "at": [50, 50]}]}"#
    #expect(run("render", source, "--marks", "-", "-o", s.path("a.skt"), input: step).status == 0)
    #expect(run("render", s.path("a.skt"), "--marks", "-", "-o", s.path("b.skt"), input: step).status == 0)
    #expect(run("render", s.path("b.skt"), "--marks", "-", "-o", s.path("c.skt"), "--replace-marks", input: step).status == 0)
    func steps(_ name: String) throws -> [Int?] {
        try Files.open(URL(fileURLWithPath: s.path(name))).page.marks.map(\.stepNumber)
    }
    #expect(try steps("b.skt") == [1, 2])
    #expect(try steps("c.skt") == [1])
}

@Test func fractionalMasksCoverTheSamePixelsAfterInspect() throws {
    let s = try Scratch(), source = try s.image()
    var document = try Files.open(URL(fileURLWithPath: source))
    document.page.marks = [Mark(.redact, Paint(), at: CGPoint(x: 10.999, y: 20.5), to: CGPoint(x: 60.001, y: 40.2))]
    let object = try #require(MarksJSON.object(for: document.page.marks[0], on: document.page.size))
    #expect(object["rect"] as? [Double] == [10, 20, 51, 21])
    let copy = try MarksJSON.decode(JSONSerialization.data(withJSONObject: ["version": 1, "marks": [object]]), on: document.page.size)
    #expect(copy[0].bounds.integral == document.page.marks[0].bounds.integral)

    // Cropping through a mask leaves part of it off the page.
    try document.page.crop(CGRect(x: 30, y: 0, width: 200, height: 200))
    let cropped = try #require(MarksJSON.object(for: document.page.marks[0], on: document.page.size))
    #expect(cropped["rect"] as? [Double] == [0, 20, 31, 21])
    #expect(MarksJSON.object(for: Mark(.redact, Paint(), at: CGPoint(x: 900, y: 900), to: CGPoint(x: 950, y: 950)), on: document.page.size) == nil)
}

@Test func severalPagesNeedAnExplicitChoice() throws {
    let s = try Scratch(), url = URL(fileURLWithPath: s.path("two.skt"))
    let mark = Mark(.arrow, Paint(), at: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 90))
    var page = try Sheet.blank(size: CGSize(width: 200, height: 200))
    page.marks = [mark]
    try Files.export(Document(pages: [page, page]), format: .skt).write(to: url)
    #expect(run("render", url.path, "-o", s.path("a.png")).status == 2)
    #expect(run("render", url.path, "--replace-marks", "-o", s.path("a.pdf")).status == 2)
    #expect(run("render", url.path, "-o", s.path("a.pdf")).status == 0)
    #expect(run("render", url.path, "--replace-marks", "--page", "2", "-o", s.path("b.skt")).status == 0)
    #expect(try Files.open(URL(fileURLWithPath: s.path("b.skt"))).pages.map(\.marks.count) == [1, 0])
}
