import Foundation

/// Draws and reads documents without starting the app. Neither command captures
/// the screen, so scripts and agents never borrow Sketto's screen recording access.
enum CommandLineTool {
    static let commands: Set<String> = ["render", "inspect", "help", "--help"]

    struct Usage: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let help = """
    Usage:
      sketto render <input> [--marks <file|->] -o <output> [--page <n>]
                    [--replace-marks] [--force] [--allow-recoverable]
      sketto inspect <input>

    render   Draw annotations on an image, PDF or .skt document and write a new file.
             The output extension picks the format: png, jpg, tiff, gif, bmp, heic, pdf or skt.
             Images contain one page, so choose it with --page. PDF and .skt contain every page.
    inspect  Print page sizes and annotations as JSON.

      --marks          JSON file with annotations, or - for standard input
      --page           Page to annotate, starting at 1. Required if there are several
      --replace-marks  Remove the page's existing annotations first
      --force          Replace the output file if it exists
      --allow-recoverable  Allow blackout or pixelate in a .skt file, which keeps the hidden pixels

    Marks file:
      {"version": 1, "marks": [
        {"type": "step", "at": [120, 80], "text": "Open Settings"},
        {"type": "arrow", "from": [300, 200], "to": [420, 260], "color": "#EF2365", "size": "medium"},
        {"type": "blackout", "rect": [40, 300, 220, 32]}
      ]}

    Coordinates are pixels from the upper-left corner. Use inspect to get the page size.
    blackout and pixelate must fit inside the page.
      arrow, line                              from, to
      rectangle, rounded-rectangle, ellipse    rect [x, y, width, height]
      pixelate, blackout                       rect
      text                                     at, text
      pen, highlighter                         points [[x, y], ...]
      step                                     at, optional number, text, pointTo
      stamp                                    at, stamp (approved, rejected, question, attention, perfect)
    Optional: color, size (pixels, or smallest to largest), outline, fill, doubleHeaded, rotation, font.

    Later marks cover earlier ones. Colors are sRGB. Defaults never depend on the app's settings.
    """

    /// Returns the exit status: 0 for success, 1 for a file problem, 2 for invalid arguments or marks.
    static func run(_ arguments: [String], input: () -> Data = { FileHandle.standardInput.readDataToEndOfFile() },
                    output: (String) -> Void = { print($0) },
                    warn: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }) -> Int32 {
        do {
            switch arguments.first {
            case "render": try render(Array(arguments.dropFirst()), input: input, output: output)
            case "inspect": try inspect(Array(arguments.dropFirst()), output: output)
            default: output(help)
            }
            return 0
        } catch {
            warn("sketto: " + error.localizedDescription)
            return error is Usage || error is MarksJSON.Invalid ? 2 : 1
        }
    }

    private static func render(_ arguments: [String], input: () -> Data, output: (String) -> Void) throws {
        var source: String?, marks: String?, destination: String?, page: Int?
        var force = false, replace = false, recoverable = false
        var rest = arguments[...]
        func value(_ option: String) throws -> String {
            guard let next = rest.popFirst() else { throw Usage("\(option) needs a value") }
            return next
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--marks": marks = try value(argument)
            case "-o", "--output": destination = try value(argument)
            case "--page":
                guard let n = Int(try value(argument)), n > 0 else { throw Usage("--page needs a number starting at 1") }
                page = n
            case "--force": force = true
            case "--replace-marks": replace = true
            case "--allow-recoverable": recoverable = true
            default:
                guard !argument.hasPrefix("-"), source == nil else { throw Usage("unexpected argument \(argument)") }
                source = argument
            }
        }
        guard let source, let destination else { throw Usage("render needs an input file and -o <output>") }
        let target = URL(fileURLWithPath: destination)
        let suffix = target.pathExtension.lowercased()
        let aliases = ["jpeg": "jpg", "tif": "tiff"]
        guard let format = Format(rawValue: aliases[suffix] ?? suffix), format != .summary,
              format == .skt || Format.forSharing.contains(format) else {
            throw Usage("unsupported output format \"\(suffix)\"")
        }
        var document = try Files.open(URL(fileURLWithPath: source))
        if let page {
            guard document.pages.indices.contains(page - 1) else { throw Usage("--page \(page) is past the last page (\(document.pages.count))") }
            document.current = page - 1
        }
        guard page != nil || document.pages.count == 1 || (format == .skt || format.isPDF) && marks == nil && !replace else {
            throw Usage("this document has \(document.pages.count) pages. Choose one with --page")
        }
        if replace { document.page.marks = [] }
        if let marks {
            let data = try marks == "-" ? input() : Data(contentsOf: URL(fileURLWithPath: marks))
            document.page.marks += try MarksJSON.decode(data, on: document.page.size, after: document.page.marks)
        }
        guard format != .skt || recoverable || !document.pages.contains(where: { $0.marks.contains { $0.tool.isMask } }) else {
            throw Usage("a .skt file keeps the pixels under blackout and pixelate. Export an image, or pass --allow-recoverable")
        }
        let result = try Files.export(document, format: format)
        do { try result.write(to: target, options: force ? .atomic : .withoutOverwriting) }
        catch CocoaError.fileWriteFileExists { throw Usage("\(destination) exists. Use --force to replace it") }
        output(target.path)
    }

    private static func inspect(_ arguments: [String], output: (String) -> Void) throws {
        let files = arguments.filter { $0 != "--json" }
        guard files.count == 1, !files[0].hasPrefix("-") else { throw Usage("inspect needs one input file") }
        let document = try Files.open(URL(fileURLWithPath: files[0]))
        let pages = document.pages.enumerated().map { index, sheet -> [String: Any] in
            ["page": index + 1, "width": Int(sheet.size.width), "height": Int(sheet.size.height),
             "marks": sheet.marks.compactMap { MarksJSON.object(for: $0, on: sheet.size) }]
        }
        let result: [String: Any] = ["version": MarksJSON.version, "currentPage": document.current + 1,
                                     "pageCount": pages.count, "pages": pages]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        output(String(decoding: data, as: UTF8.self))
    }
}
