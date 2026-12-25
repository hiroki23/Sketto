import Foundation
import Security

/// Unpacks and checks a downloaded app, then puts it in place of the current one.
struct UpdatePackage {
    enum Problem: LocalizedError {
        case unpack, signature, contents, system, changed, replace, stranded
        var errorDescription: String? {
            switch self {
            case .unpack: return String(localized: "The update couldn’t be opened. Try again later.", bundle: .sketto)
            case .signature: return String(localized: "The update isn’t signed by the same developer as this copy of Sketto. Nothing was changed.", bundle: .sketto)
            case .contents: return String(localized: "The update doesn’t match the expected version. Nothing was changed.", bundle: .sketto)
            case .system: return String(localized: "This update needs a newer version of macOS.", bundle: .sketto)
            case .changed: return String(localized: "Sketto was replaced while it was running. Quit and open it again before updating.", bundle: .sketto)
            case .stranded: return String(localized: "The update couldn’t be completed. Download Sketto again and replace the app in Applications.", bundle: .sketto)
            case .replace: return String(localized: "macOS didn’t let Sketto replace itself. Download the new version and replace the app in Applications.", bundle: .sketto)
            }
        }
    }

    let app: URL
    let folder: URL
    private let requirement: SecRequirement
    private let identifier: String, version: String, build: Int
    /// Swapping keeps this, so it tells the new version from anything placed there later.
    private let unpacked: [UInt64]?

    /// `folder` must be private to this update and on the same volume as the installed app.
    init(archive: URL, folder: URL, requirement: SecRequirement, identifier: String, version: String, currentBuild: Int) throws {
        try Self.checkEntries(of: archive)
        let contents = folder.appendingPathComponent("contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, contents.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        // Listed sizes can lie, so also watch what is actually written.
        while ditto.isRunning {
            if Self.size(of: contents) > Self.unpackedLimit { ditto.terminate() }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard Self.size(of: contents) <= Self.unpackedLimit else { throw Problem.unpack }
        let items = try FileManager.default.contentsOfDirectory(at: contents, includingPropertiesForKeys: [.isSymbolicLinkKey])
        guard ditto.terminationStatus == 0, items.count == 1, items[0].pathExtension == "app",
              try items[0].resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw Problem.unpack }
        app = items[0]
        self.folder = folder
        self.requirement = requirement
        self.identifier = identifier
        self.version = version
        build = currentBuild
        unpacked = UpdateRecovery.file(app)
        try verify()
    }

    static let downloadLimit = 60_000_000
    private static let unpackedLimit = 250_000_000

    /// Published archives hold one app without links, so nothing can be written outside the folder.
    private static func checkEntries(of archive: URL) throws {
        let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? .max
        guard size <= downloadLimit else { throw Problem.unpack }
        func list(_ option: String) throws -> [Substring] {
            let tool = Process(), pipe = Pipe()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
            tool.arguments = [option, archive.path]
            tool.standardOutput = pipe
            tool.standardError = FileHandle.nullDevice
            try tool.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0 else { throw Problem.unpack }
            return String(decoding: data, as: UTF8.self).split(separator: "\n")
        }
        let names = try list("-1")
        guard let root = names.first?.split(separator: "/").first, root.hasSuffix(".app"), names.count <= 5_000,
              names.allSatisfy({ $0.hasPrefix(root + "/") && !$0.split(separator: "/").contains("..") }),
              try !list("-s").contains(where: { $0.hasPrefix("l") }) else { throw Problem.unpack }
    }
    private static func size(of folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return files?.reduce(0) { $0 + ((($1 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }) ?? 0) } ?? 0
    }

    /// The signature is checked before anything inside the bundle is trusted.
    func verify() throws {
        guard CodeIdentity.satisfies(requirement, app) else { throw Problem.signature }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == identifier,
              info["CFBundleShortVersionString"] as? String == version,
              let next = Int(info["CFBundleVersion"] as? String ?? ""), next > build else { throw Problem.contents }
        let needed = (info["LSMinimumSystemVersion"] as? String).flatMap(Release.components) ?? []
        let system = OperatingSystemVersion(majorVersion: needed.first ?? 0, minorVersion: needed.dropFirst().first ?? 0,
                                            patchVersion: needed.dropFirst(2).first ?? 0)
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(system) else { throw Problem.system }
    }

    /// Checks both apps again because time may have passed, then swaps them in one step.
    /// Returns where the previous version is kept until the new one has started.
    func install(over current: URL) throws -> URL {
        try verify()
        guard CodeIdentity.satisfies(requirement, current),
              let info = NSDictionary(contentsOf: current.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == identifier,
              Int(info["CFBundleVersion"] as? String ?? "") == build else { throw Problem.changed }
        guard Self.swap(app, current) else { throw Problem.replace }
        guard CodeIdentity.satisfies(requirement, current) else {
            throw Self.swap(app, current) ? Problem.signature : Problem.stranded
        }
        return app
    }
    /// Puts the previous version back after a swap that nothing can watch, and always reports why.
    /// Returns normally only if the previous version was altered meanwhile and the new one is still sound.
    func undo(over current: URL) throws {
        guard let unpacked, UpdateRecovery.file(current) == unpacked else {
            throw CodeIdentity.satisfies(requirement, current) ? Problem.changed : Problem.stranded
        }
        if CodeIdentity.satisfies(requirement, app) { throw Self.swap(app, current) ? Problem.replace : Problem.stranded }
        guard CodeIdentity.satisfies(requirement, current) else { throw Problem.stranded }
    }
    static func swap(_ a: URL, _ b: URL) -> Bool { renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 }
    func discard() { UpdateRecovery.remove(folder) }
}

enum CodeIdentity {
    /// The requirement macOS uses to recognize this app. Ad hoc builds have none that a later version could meet.
    static func stable(of app: URL) -> SecRequirement? {
        var code: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess,
              let text = text as String?, text.contains("certificate"), satisfies(requirement, app) else { return nil }
        return requirement
    }
    static func satisfies(_ requirement: SecRequirement, _ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

/// How this copy can move to a newer version.
enum Installation: Equatable {
    case direct, manual

    static func detect(_ app: URL, stable: Bool, writable: (String) -> Bool = FileManager.default.isWritableFile) -> Installation {
        let path = app.resolvingSymlinksInPath().path
        // macOS runs an app opened straight from a disk image or Downloads from a read-only copy.
        let fixed = path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/")
        return stable && !fixed && writable(path) && writable((path as NSString).deletingLastPathComponent) ? .direct : .manual
    }
}
