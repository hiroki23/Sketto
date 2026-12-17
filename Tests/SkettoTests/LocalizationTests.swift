import Foundation
import Testing
@testable import Sketto

private func strings(_ file: URL) throws -> [String: String] {
    let data = try Data(contentsOf: file)
    let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
    return try #require(plist as? [String: String])
}

// Translators may reorder substitutions with positional specifiers such as %2$@.
private func arguments(in value: String) -> [String] {
    let format = value.replacingOccurrences(of: "%%", with: "")
    return format.matches(of: #/%(?:([0-9]+)\$)?(lld|@|.)/#).enumerated().map { index, match in
        let position = match.1.map(String.init) ?? String(index + 1)
        return "\(position):\(match.2)"
    }.sorted()
}

@Test func translationTablesMatchEnglish() throws {
    let directory = try #require(Bundle.module.resourceURL)
    let locales = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "lproj" }
    let english = directory.appendingPathComponent("en.lproj")
    #expect(Set(locales.map(\.lastPathComponent)).isSuperset(of: ["en.lproj", "ja.lproj"]))
    for file in ["Localizable.strings", "InfoPlist.strings", "ServicesMenu.strings"] {
        let reference = try strings(english.appendingPathComponent(file))
        #expect(!reference.isEmpty)
        for locale in locales {
            let url = locale.appendingPathComponent(file)
            let table = try strings(url)
            #expect(Set(table.keys) == Set(reference.keys), "\(url.path)")
            for (key, value) in table {
                #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(url.path) / \(key)")
                #expect(arguments(in: value) == arguments(in: reference[key] ?? ""), "\(url.path) / \(key)")
            }
        }
    }
}

@Test @MainActor func localizedSamplesAreEditable() throws {
    for language in ["en", "ja"] {
        let url = try #require(Bundle.module.url(forResource: "Shortcuts", withExtension: "skt",
                                                 subdirectory: nil, localization: language))
        #expect(url.deletingLastPathComponent().lastPathComponent == language + ".lproj")
        let sample = try Files.open(url)
        let title = try #require(sample.page.marks.first { $0.tool == .text })
        let table = try strings(url.deletingLastPathComponent().appendingPathComponent("Localizable.strings"))
        #expect(title.text == table["Set up shortcuts"])
        #expect(sample.page.marks.contains { $0.isStep })
    }
}
