import Foundation

struct Release: Equatable {
    let version: String
    let page: URL
    let notes: String
    /// Missing for releases published before in-app updates.
    let archive: URL?

    static let repository = "https://github.com/hiroki23/Sketto"
    static let latest = URL(string: "https://api.github.com/repos/hiroki23/Sketto/releases/latest")!

    init(version: String, page: URL, notes: String, archive: URL?) {
        self.version = version
        self.page = page
        self.notes = notes
        self.archive = archive
    }

    init(github data: Data) throws {
        struct Response: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String, html_url: URL, body: String?, assets: [Asset]
        }
        let r = try JSONDecoder().decode(Response.self, from: data)
        let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
        guard Self.components(version) != nil, r.html_url.absoluteString.hasPrefix(Self.repository + "/releases/") else { throw SkettoError.unreadable }
        self.version = version
        page = r.html_url
        notes = r.body ?? ""
        let expected = "\(Self.repository)/releases/download/\(r.tag_name)/Sketto-\(version)-arm64.zip"
        archive = r.assets.first { $0.browser_download_url.absoluteString == expected }?.browser_download_url
    }

    static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.isEmpty || parts.contains { $0 == nil || $0! < 0 } ? nil : parts.compactMap { $0 }
    }
    static func isNewer(_ a: String, than b: String) -> Bool {
        guard var x = components(a), var y = components(b) else { return false }
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }
}
