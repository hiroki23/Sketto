import AppKit

/// The public annotation format for the command line. It is deliberately separate
/// from the .skt encoding, so internal model changes don't break scripts.
/// Coordinates are pixels from the upper-left corner of the page.
enum MarksJSON {
    static let version = 1

    struct Invalid: LocalizedError {
        let path: String, reason: String
        var errorDescription: String? { "\(path): \(reason)" }
    }

    private static let names: [(name: String, tool: Tool)] = [
        ("arrow", .arrow), ("line", .line), ("rectangle", .rectangle), ("rounded-rectangle", .rounded),
        ("ellipse", .ellipse), ("text", .text), ("pen", .pen), ("highlighter", .highlighter),
        ("stamp", .stamp), ("step", .stamp), ("pixelate", .mosaic), ("blackout", .redact)]
    static let levels = ["smallest", "small", "medium", "large", "largest"]

    // MARK: Reading

    static func decode(_ data: Data, on page: CGSize, after existing: [Mark] = []) throws -> [Mark] {
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw Invalid(path: "marks file", reason: "not valid JSON") }
        guard let object = root as? [String: Any] else { throw Invalid(path: "marks file", reason: "expected an object with version and marks") }
        let top = Fields(object, "marks file")
        try top.allow(["version", "marks"])
        guard try top.integer("version") == version else { throw Invalid(path: "version", reason: "expected \(version)") }
        guard let rows = object["marks"] as? [Any] else { throw Invalid(path: "marks", reason: "expected an array") }
        guard rows.count + existing.count <= 50_000 else { throw Invalid(path: "marks", reason: "too many annotations") }
        var step = existing.filter(\.isStep).compactMap(\.stepNumber).max() ?? 0
        return try rows.enumerated().map { index, row in
            guard let row = row as? [String: Any] else { throw Invalid(path: "marks[\(index)]", reason: "expected an object") }
            let mark = try decode(Fields(row, "marks[\(index)]"), step: &step)
            guard mark.valid else { throw Invalid(path: "marks[\(index)]", reason: "a value is out of range") }
            // A mask that misses its target would look like success while leaving the content visible.
            if mark.tool.isMask, !page.rect.contains(mark.bounds) {
                throw Invalid(path: "marks[\(index)].rect", reason: "extends past the \(Int(page.width)) x \(Int(page.height)) page")
            }
            guard mark.outerBounds.intersects(page.rect) else {
                throw Invalid(path: "marks[\(index)]", reason: "is outside the \(Int(page.width)) x \(Int(page.height)) page")
            }
            return mark
        }
    }

    private static func decode(_ f: Fields, step: inout Int) throws -> Mark {
        let type = try f.string("type")
        guard let tool = names.first(where: { $0.name == type })?.tool else {
            throw Invalid(path: f.path + ".type", reason: "unknown type \"\(type)\". Use " + names.map(\.name).joined(separator: ", "))
        }
        var allowed: Set<String> = ["type"]
        if tool != .redact { allowed.insert("size") }
        if !tool.isMask { allowed.insert("color") }
        var style = Paint()
        style.width = tool.sizes?.width(at: 2) ?? style.width
        let mark: Mark
        switch tool {
        case .arrow, .line:
            allowed.formUnion(["from", "to", "outline"])
            if tool == .arrow { allowed.insert("doubleHeaded") }
            mark = Mark(tool, style, at: try f.point("from"), to: try f.point("to"))
        case .rectangle, .rounded, .ellipse, .mosaic, .redact:
            allowed.insert("rect")
            if tool.isBox { allowed.formUnion(["outline", "fill", "rotation"]) }
            let rect = try f.rect("rect")
            mark = Mark(tool, style, at: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .text:
            allowed.formUnion(["at", "text", "outline", "font", "rotation"])
            var m = Mark(tool, style, at: try f.point("at"))
            m.text = try f.string("text")
            guard !m.text.isEmpty else { throw Invalid(path: f.path + ".text", reason: "must not be empty") }
            mark = m
        case .pen, .highlighter:
            allowed.insert("points")
            if tool == .pen { allowed.insert("outline") }
            let points = try f.points("points")
            var m = Mark(tool, style, at: points[0], to: points.last)
            m.points = points
            mark = m
        case .stamp:
            allowed.formUnion(["at", "pointTo", "text", type == "step" ? "number" : "stamp"])
            let at = try f.point("at")
            var m = Mark(tool, style, at: at, to: try f.has("pointTo") ? f.point("pointTo") : at)
            m.text = try f.has("text") ? f.string("text") : ""
            if type == "step" {
                m.style.stamp = .step
                m.stepNumber = try f.has("number") ? f.integer("number") : step + 1
                step = max(step, m.stepNumber ?? 0)
            } else {
                let name = try f.string("stamp")
                guard let stamp = Stamp(rawValue: name), stamp != .step else {
                    let all = Stamp.allCases.filter { $0 != .step }.map(\.rawValue).joined(separator: ", ")
                    throw Invalid(path: f.path + ".stamp", reason: "unknown stamp \"\(name)\". Use " + all)
                }
                m.style.stamp = stamp
            }
            mark = m
        case .crop, .select: throw Invalid(path: f.path + ".type", reason: "unsupported")
        }
        try f.allow(allowed)
        var result = mark
        if f.has("size"), let sizes = tool.sizes { result.style.width = try f.size("size", sizes) }
        if f.has("color") {
            let ink = try f.color("color")
            if tool == .stamp { result.style.stampInk = ink } else { result.style.ink = ink }
        }
        if f.has("outline") { result.style.outline = try f.bool("outline") }
        if f.has("fill") { result.style.fill = try f.bool("fill") }
        if f.has("doubleHeaded") { result.style.doubleHeaded = try f.bool("doubleHeaded") }
        if f.has("rotation") { result.rotation = try f.number("rotation") * .pi / 180 }
        if f.has("font") {
            let font = try f.string("font")
            guard NSFont(name: font, size: 12) != nil else { throw Invalid(path: f.path + ".font", reason: "font \"\(font)\" is not installed") }
            result.style.fontName = font
        }
        return result
    }

    // MARK: Writing

    /// Produces objects that `decode` accepts, so output from inspect can be edited and rendered.
    /// Marks that no longer touch the page, such as after a crop, have no visible effect and return nil.
    static func object(for m: Mark, on page: CGSize) -> [String: Any]? {
        let covered = m.bounds.integral.intersection(page.rect)
        guard m.outerBounds.intersects(page.rect), !m.tool.isMask || !covered.isEmpty else { return nil }
        let type = m.isStep ? "step" : names.first { $0.tool == m.tool && $0.name != "step" }?.name ?? m.tool.rawValue
        var o: [String: Any] = ["type": type]
        if let sizes = m.tool.sizes { o["size"] = round(sizes.size(for: m.style.width)) }
        if !m.tool.isMask { o["color"] = hex(m.tool == .stamp ? m.style.stampColor : m.style.ink) }
        switch m.tool {
        case .arrow, .line:
            o["from"] = pair(m.start)
            o["to"] = pair(m.end)
            o["outline"] = m.style.outline
            if m.tool == .arrow { o["doubleHeaded"] = m.style.doubleHeaded == true }
        case .rectangle, .rounded, .ellipse, .mosaic, .redact:
            // Masks cover whole pixels when drawn, so report exactly what they cover.
            let b = m.tool.isMask ? covered : m.bounds
            o["rect"] = [b.minX, b.minY, b.width, b.height].map(round)
            if m.tool.isBox { o["outline"] = m.style.outline; o["fill"] = m.style.fill }
        case .text:
            o["at"] = pair(m.start)
            o["text"] = m.text
            o["outline"] = m.style.outline
            if !m.style.fontName.isEmpty { o["font"] = m.style.fontName }
        case .pen, .highlighter:
            o["points"] = m.points.map(pair)
            if m.tool == .pen { o["outline"] = m.style.outline }
        case .stamp:
            o["at"] = pair(m.start)
            if m.end != m.start { o["pointTo"] = pair(m.end) }
            if !m.text.isEmpty { o["text"] = m.text }
            if m.isStep { o["number"] = m.stepNumber ?? 1 } else { o["stamp"] = m.style.stamp.rawValue }
        case .crop, .select: break
        }
        if m.rotation != 0, m.tool.isBox || m.tool == .text { o["rotation"] = round(m.rotation * 180 / .pi) }
        return o
    }

    private static func round(_ v: CGFloat) -> Double { (Double(v) * 10_000).rounded() / 10_000 }
    private static func pair(_ p: CGPoint) -> [Double] { [round(p.x), round(p.y)] }
    private static func hex(_ ink: Ink) -> String { String(format: "#%06X", ink.rgb) }
}

/// Reports the exact field that needs fixing, and rejects unknown names instead of ignoring typos.
private struct Fields {
    let values: [String: Any], path: String
    init(_ values: [String: Any], _ path: String) { self.values = values; self.path = path }

    func has(_ key: String) -> Bool { values[key] != nil }
    func allow(_ keys: Set<String>) throws {
        if let extra = values.keys.filter({ !keys.contains($0) }).sorted().first {
            throw fail(extra, "unknown field. Use " + keys.sorted().joined(separator: ", "))
        }
    }
    func string(_ key: String) throws -> String {
        guard let v = values[key] as? String else { throw fail(key, "expected text") }
        return v
    }
    func bool(_ key: String) throws -> Bool {
        guard let n = values[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw fail(key, "expected true or false") }
        return n.boolValue
    }
    func number(_ key: String) throws -> CGFloat {
        guard let v = Self.number(values[key]) else { throw fail(key, "expected a number") }
        return v
    }
    func integer(_ key: String) throws -> Int {
        guard let v = Self.number(values[key]), v == v.rounded(), abs(v) <= 1_000_000 else { throw fail(key, "expected a whole number") }
        return Int(v)
    }
    func point(_ key: String) throws -> CGPoint {
        guard let p = Self.point(values[key]) else { throw fail(key, "expected [x, y]") }
        return p
    }
    func points(_ key: String) throws -> [CGPoint] {
        guard let rows = values[key] as? [Any], !rows.isEmpty else { throw fail(key, "expected [[x, y], ...]") }
        return try rows.map { row in
            guard let p = Self.point(row) else { throw fail(key, "expected [[x, y], ...]") }
            return p
        }
    }
    func rect(_ key: String) throws -> CGRect {
        guard let n = (values[key] as? [Any])?.map(Self.number), n.count == 4,
              let x = n[0], let y = n[1], let w = n[2], let h = n[3], w > 0, h > 0
        else { throw fail(key, "expected [x, y, width, height] with a positive size") }
        return CGRect(x: x, y: y, width: w, height: h)
    }
    func color(_ key: String) throws -> Ink {
        guard let text = values[key] as? String, text.hasPrefix("#"), text.count == 7,
              text.dropFirst().allSatisfy(\.isHexDigit), let rgb = UInt32(text.dropFirst(), radix: 16)
        else { throw fail(key, "expected a color such as #EF2365") }
        return Ink(rgb)
    }
    func size(_ key: String, _ sizes: ToolSizes) throws -> CGFloat {
        if let name = values[key] as? String {
            guard let level = MarksJSON.levels.firstIndex(of: name) else {
                throw fail(key, "expected pixels or " + MarksJSON.levels.joined(separator: ", "))
            }
            return sizes.width(at: level)
        }
        let pixels = try number(key)
        let width = (pixels - sizes.offset) / sizes.scale
        guard (0.01...1000).contains(width) else { throw fail(key, "out of range for this type") }
        return width
    }
    private func fail(_ key: String, _ reason: String) -> MarksJSON.Invalid { .init(path: path + "." + key, reason: reason) }
    private static func number(_ value: Any?) -> CGFloat? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return CGFloat(n.doubleValue)
    }
    private static func point(_ value: Any?) -> CGPoint? {
        guard let n = (value as? [Any])?.map(number), n.count == 2, let x = n[0], let y = n[1] else { return nil }
        return CGPoint(x: x, y: y)
    }
}
